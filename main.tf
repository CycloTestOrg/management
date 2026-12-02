locals {
  raw_config       = yamldecode(file("${path.module}/${var.teams_file}"))
  custom_roles     = try(local.raw_config.custom_roles, {})
  topics           = try(local.raw_config.topics, {})
  root_teams       = try(local.raw_config.teams, {})
  predefined_roles = toset(["pull", "triage", "push", "maintain", "admin"])

  # Role precedence (lowest -> highest) used when a repository has multiple topics
  # granting different roles to the same team.
  role_priority = try(local.raw_config.role_priority, [
    "pull",
    "triage",
    "push",
    "maintain",
    "admin",
  ])

  role_rank = {
    for idx, role in local.role_priority : role => idx
  }

  # Flatten nested subteams into a map keyed by subteam name, recording its parent root team.
  subteams = merge(concat([{}], [
    for parent_name, parent_cfg in local.root_teams : {
      for subteam_name, subteam_cfg in try(parent_cfg.subteams, {}) :
      subteam_name => merge(subteam_cfg, {
        parent_team = parent_name
      })
    }
  ])...)

  # Unified map of all teams (root teams + subteams) for memberships and repository grants.
  all_teams = merge(local.root_teams, local.subteams)

  # Unified map of team name -> created GitHub team ID.
  all_team_ids = merge(
    { for name, team in github_team.teams : name => team.id },
    { for name, team in github_team.subteams : name => team.id },
  )

  # Flatten team -> members and maintainers into a single map keyed by "<team>:<username>".
  # Maintainers are merged second so they take precedence if a username is listed twice.
  team_memberships = merge(concat([{}], [
    for team_name, cfg in local.all_teams : merge(
      {
        for username in try(cfg.members, []) :
        "${team_name}:${username}" => {
          team_name = team_name
          username  = username
          role      = "member"
        }
      },
      {
        for username in try(cfg.maintainers, []) :
        "${team_name}:${username}" => {
          team_name = team_name
          username  = username
          role      = "maintainer"
        }
      },
    )
  ])...)

  # Unique set of users referenced across all teams and subteams.
  all_team_users = toset([for m in local.team_memberships : m.username])

  # Repositories discovered per topic after applying global and per-topic exclusions.
  discovered_repositories_by_topic = {
    for topic_name, topic_cfg in local.topics :
    topic_name => sort([
      for repo_name in try(data.github_repositories.by_topic[topic_name].names, []) :
      repo_name
      if !contains(toset(concat(var.excluded_repositories, try(topic_cfg.exclude, []))), repo_name)
    ])
  }

  # Expand (topic -> discovered repositories -> topic.teams) into candidate grants.
  topic_grant_candidates = flatten([
    for topic_name, topic_cfg in local.topics : [
      for repo_name in local.discovered_repositories_by_topic[topic_name] : [
        for team_name, permission in try(topic_cfg.teams, {}) : {
          key        = "${team_name}:${repo_name}"
          team_name  = team_name
          repository = repo_name
          permission = permission
          topic      = topic_name
        }
      ]
    ]
  ])

  # Group candidate grants by "<team>:<repo>" so multi-topic collisions can be resolved cleanly.
  topic_grants_by_key = {
    for grant in local.topic_grant_candidates :
    grant.key => grant...
  }

  topic_grant_summary = {
    for key, grants in local.topic_grants_by_key :
    key => {
      team_name             = grants[0].team_name
      repository            = grants[0].repository
      matched_topics        = sort(distinct([for g in grants : g.topic]))
      candidate_permissions = sort(distinct([for g in grants : g.permission]))
      all_ranked            = alltrue([for p in distinct([for g in grants : g.permission]) : contains(keys(local.role_rank), p)])
    }
  }

  # Resolve each "<team>:<repo>" group into a single permission using `role_priority`.
  # If multiple topics assign different roles and any of them is missing from `role_priority`,
  # flag `unranked_conflict = true` so Terraform fails fast unless explicitly overridden.
  topic_team_repositories = {
    for key, summary in local.topic_grant_summary :
    key => {
      team_name             = summary.team_name
      repository            = summary.repository
      permission            = length(summary.candidate_permissions) == 1 ? summary.candidate_permissions[0] : (summary.all_ranked ? local.role_priority[max([for p in summary.candidate_permissions : lookup(local.role_rank, p, 0)]...)] : summary.candidate_permissions[0])
      source                = "topic"
      matched_topics        = summary.matched_topics
      candidate_permissions = summary.candidate_permissions
      unranked_conflict     = length(summary.candidate_permissions) > 1 && !summary.all_ranked
    }
  }

  # Explicit per-repo grants / overrides from teams.<name>.repositories (root teams + subteams).
  explicit_team_repositories = merge(concat([{}], [
    for team_name, cfg in local.all_teams : {
      for repo_name, permission in try(cfg.repositories, {}) :
      "${team_name}:${repo_name}" => {
        team_name             = team_name
        repository            = repo_name
        permission            = permission
        source                = "explicit"
        matched_topics        = tolist([])
        candidate_permissions = [permission]
        unranked_conflict     = false
      }
    }
  ])...)

  # Explicit entries always take precedence over topic-derived grants.
  # Setting a repository permission to "none" explicitly suppresses a topic-inherited grant.
  team_repositories = {
    for key, grant in merge(local.topic_team_repositories, local.explicit_team_repositories) :
    key => grant
    if grant.permission != "none"
  }

  # Reference validation lists checked even when 0 repositories currently match a topic.
  all_valid_roles = setunion(local.predefined_roles, toset(keys(local.custom_roles)))

  invalid_topic_teams = flatten([
    for topic_name, topic_cfg in local.topics : [
      for team_name in keys(try(topic_cfg.teams, {})) :
      "${topic_name}:${team_name}"
      if !contains(keys(local.all_teams), team_name)
    ]
  ])

  invalid_topic_roles = flatten([
    for topic_name, topic_cfg in local.topics : [
      for team_name, permission in try(topic_cfg.teams, {}) :
      "${topic_name}.${team_name}=${permission}"
      if !contains(local.all_valid_roles, permission)
    ]
  ])
}

# Verify that every user referenced in teams.yaml belongs to the organization.
# Makes 0 API calls while no users are configured in teams.yaml.
data "github_membership" "users" {
  for_each = var.verify_org_membership ? local.all_team_users : toset([])

  organization = var.github_org
  username     = each.value
}

# Dynamically discover non-archived repositories tagged with any topic declared in teams.yaml.
# Makes 0 API calls when enable_topic_discovery = false or no topics are configured.
data "github_repositories" "by_topic" {
  for_each = var.enable_topic_discovery ? local.topics : {}

  query = "org:${var.github_org} topic:${each.key} archived:false"
}

check "topic_references_valid" {
  assert {
    condition     = length(local.invalid_topic_teams) == 0
    error_message = "Topics in ${var.teams_file} reference unknown team(s): ${join(", ", local.invalid_topic_teams)}."
  }

  assert {
    condition     = length(local.invalid_topic_roles) == 0
    error_message = "Topics in ${var.teams_file} reference unknown role(s): ${join(", ", local.invalid_topic_roles)}."
  }
}

# 0. Custom organization repository roles (requires GitHub Enterprise Cloud or GitHub Enterprise Server)
resource "github_organization_repository_role" "custom_roles" {
  for_each = var.enable_custom_roles ? local.custom_roles : {}

  name        = each.key
  description = try(each.value.description, "")
  base_role   = each.value.base_role
  permissions = toset(each.value.permissions)
}

# 1a. Root-level GitHub teams
resource "github_team" "teams" {
  for_each = local.root_teams

  name                 = each.key
  description          = try(each.value.description, "")
  privacy              = try(each.value.privacy, "closed")
  notification_setting = try(each.value.notification_setting, "notifications_enabled")
}

# 1b. Nested GitHub subteams
resource "github_team" "subteams" {
  for_each = local.subteams

  name                 = each.key
  description          = try(each.value.description, "")
  privacy              = try(each.value.privacy, "closed")
  notification_setting = try(each.value.notification_setting, "notifications_enabled")
  parent_team_id       = github_team.teams[each.value.parent_team].id
}

# 2. Team memberships (maintainers & members) across root teams and subteams
resource "github_team_membership" "memberships" {
  for_each = local.team_memberships

  team_id  = local.all_team_ids[each.value.team_name]
  username = each.value.username
  role     = each.value.role

  lifecycle {
    precondition {
      condition     = !var.verify_org_membership || try(data.github_membership.users[each.value.username].state, "") == "active"
      error_message = "User '${each.value.username}' must be an active member of '${var.github_org}' before being added to team '${each.value.team_name}'."
    }

    precondition {
      condition     = !var.verify_org_membership || each.value.role == "maintainer" || try(data.github_membership.users[each.value.username].role, "") != "admin"
      error_message = "User '${each.value.username}' is an organization owner in '${var.github_org}' and must be listed under 'maintainers', not 'members'."
    }
  }
}

# 3. Repository permission assignments (topic-discovered + explicit per-repo overrides)
resource "github_team_repository" "repositories" {
  for_each = local.team_repositories

  team_id    = try(local.all_team_ids[each.value.team_name], "")
  repository = each.value.repository
  permission = contains(local.predefined_roles, each.value.permission) ? each.value.permission : (
    var.enable_custom_roles ? try(github_organization_repository_role.custom_roles[each.value.permission].name, each.value.permission) : each.value.permission
  )

  lifecycle {
    precondition {
      condition     = contains(keys(local.all_teams), each.value.team_name)
      error_message = "Team '${each.value.team_name}' referenced for repository '${each.value.repository}' is not defined under 'teams' in ${var.teams_file}."
    }

    precondition {
      condition     = !each.value.unranked_conflict
      error_message = "Repository '${each.value.repository}' matches multiple topics (${join(", ", each.value.matched_topics)}) assigning different roles (${join(", ", each.value.candidate_permissions)}) to team '${each.value.team_name}', and at least one role is missing from 'role_priority'. Add it to 'role_priority' or set an explicit override under teams.${each.value.team_name}.repositories.${each.value.repository}."
    }

    precondition {
      condition     = contains(local.predefined_roles, each.value.permission) || contains(keys(local.custom_roles), each.value.permission)
      error_message = "Permission '${each.value.permission}' on repository '${each.value.repository}' is neither a predefined GitHub role (pull, triage, push, maintain, admin) nor defined under 'custom_roles' in ${var.teams_file}."
    }

    precondition {
      condition     = contains(local.predefined_roles, each.value.permission) || var.enable_custom_roles
      error_message = "Custom role '${each.value.permission}' cannot be assigned to '${each.value.repository}' while enable_custom_roles is false (requires GitHub Enterprise Cloud or GitHub Enterprise Server)."
    }
  }
}
