locals {
  raw_config       = yamldecode(file("${path.module}/${var.teams_file}"))
  custom_roles     = try(local.raw_config.custom_roles, {})
  root_teams       = try(local.raw_config.teams, {})
  predefined_roles = toset(["pull", "triage", "push", "maintain", "admin"])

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

  # Flatten team -> repository permission grants into a map keyed by "<team>:<repo>".
  team_repositories = merge(concat([{}], [
    for team_name, cfg in local.all_teams : {
      for repo_name, permission in try(cfg.repositories, {}) :
      "${team_name}:${repo_name}" => {
        team_name  = team_name
        repository = repo_name
        permission = permission
      }
    }
  ])...)
}

# Verify that every user referenced in teams.yaml belongs to the organization.
# Makes 0 API calls while no users are configured in teams.yaml.
data "github_membership" "users" {
  for_each = var.verify_org_membership ? local.all_team_users : toset([])

  organization = var.github_org
  username     = each.value
}

# 0. Custom organization repository roles (requires GitHub Enterprise Cloud)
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

# 3. Repository permission assignments across root teams and subteams
resource "github_team_repository" "repositories" {
  for_each = local.team_repositories

  team_id    = local.all_team_ids[each.value.team_name]
  repository = each.value.repository
  permission = contains(local.predefined_roles, each.value.permission) ? each.value.permission : (
    var.enable_custom_roles ? try(github_organization_repository_role.custom_roles[each.value.permission].name, each.value.permission) : each.value.permission
  )

  lifecycle {
    precondition {
      condition     = contains(local.predefined_roles, each.value.permission) || contains(keys(local.custom_roles), each.value.permission)
      error_message = "Permission '${each.value.permission}' on repository '${each.value.repository}' is neither a predefined GitHub role (pull, triage, push, maintain, admin) nor defined under 'custom_roles' in ${var.teams_file}."
    }

    precondition {
      condition     = contains(local.predefined_roles, each.value.permission) || var.enable_custom_roles
      error_message = "Custom role '${each.value.permission}' cannot be assigned to '${each.value.repository}' while enable_custom_roles is false (requires GitHub Enterprise Cloud)."
    }
  }
}
