locals {
  teams_file_path  = startswith(var.teams_file, "/") ? var.teams_file : "${path.module}/${var.teams_file}"
  readme_file_path = var.readme_file == "" ? "" : (startswith(var.readme_file, "/") ? var.readme_file : "${path.module}/${var.readme_file}")

  decoded_yaml = yamldecode(file(local.teams_file_path))
  raw_config   = local.decoded_yaml != null ? local.decoded_yaml : {}

  # Enforced sub-teams and their fixed GitHub repository permissions.
  # GitHub requires team names to be unique across the entire organization,
  # so sub-teams are prefixed with `team-<product-name>-`.
  subteam_specs = {
    viewers = {
      name        = "team-${var.product_name}-viewers"
      description = "Read-only viewers for product ${var.product_name}"
      permission  = "pull"
    }
    users = {
      name        = "team-${var.product_name}-users"
      description = "Write-access users for product ${var.product_name}"
      permission  = "push"
    }
    admins = {
      name        = "team-${var.product_name}-admins"
      description = "Administrators for product ${var.product_name}"
      permission  = "admin"
    }
  }

  # Strict enforcement: only viewers, users, and admins are allowed in teams.yaml.
  unexpected_keys = sort(setsubtract(toset(keys(local.raw_config)), toset(keys(local.subteam_specs))))

  # Normalize each role's member list (handling omitted or null YAML values cleanly).
  role_members = {
    for role in keys(local.subteam_specs) :
    role => distinct(try(local.raw_config[role], null) != null ? local.raw_config[role] : [])
  }

  # Flatten sub-team memberships into a map keyed by "<subteam>:<username>".
  team_memberships = merge(concat([{}], [
    for role, usernames in local.role_members : {
      for username in usernames :
      "${role}:${username}" => {
        subteam  = role
        username = username
      }
    }
  ])...)

  # Unique set of users referenced across all three sub-teams.
  all_users = toset(distinct(flatten(values(local.role_members))))

  # Parse component repositories listed under `## Component Repositories` in README.md.
  readme_content = local.readme_file_path != "" ? file(local.readme_file_path) : ""
  readme_components_section = local.readme_content != "" ? try(
    regex("(?ms)^##[ \\t]+Component Repositories[ \\t]*\\r?\\n(.*?)(?:\\r?\\n##[ \\t]+|\\z)", local.readme_content)[0],
    ""
  ) : ""

  readme_component_repos = [
    for match in regexall("(?m)^[ \\t]*[-*][ \\t]+(?:\\[([A-Za-z0-9._-]+)\\]\\([^)]+\\)|`([A-Za-z0-9._-]+)`|([A-Za-z0-9._-]+))(?:[ \\t]+.*)?\\r?$", local.readme_components_section) :
    coalesce(match...)
  ]

  # Complete set of repositories belonging to this product (product repo + component repos).
  product_repositories = toset(distinct(concat(
    [var.product_name],
    local.readme_component_repos,
    var.component_repositories,
  )))

  # Cross-product of enforced sub-teams x product repositories.
  team_repository_grants = merge(concat([{}], [
    for role, spec in local.subteam_specs : {
      for repo in local.product_repositories :
      "${role}:${repo}" => {
        subteam    = role
        repository = repo
        permission = spec.permission
      }
    }
  ])...)
}

# Verify that every user referenced in teams.yaml belongs to the organization.
data "github_membership" "users" {
  for_each = var.verify_org_membership ? local.all_users : toset([])

  organization = var.github_org
  username     = each.value
}

# Verify that the product repository and all component repositories exist in the organization.
data "github_repository" "product_repos" {
  for_each = var.verify_repositories ? local.product_repositories : toset([])

  name = each.value
}

# 1. Parent team for the product (container team; no direct repo permissions so child teams don't inherit elevated access)
resource "github_team" "product" {
  name                      = "team-${var.product_name}"
  description               = "Parent team for product ${var.product_name}"
  privacy                   = "closed"
  notification_setting      = "notifications_enabled"
  create_default_maintainer = false

  lifecycle {
    precondition {
      condition     = length(local.unexpected_keys) == 0
      error_message = "teams.yaml contains unsupported key(s): ${join(", ", local.unexpected_keys)}. Only 'viewers', 'users', and 'admins' are allowed."
    }
  }
}

# 2. Enforced sub-teams nested under team-<product-name>
resource "github_team" "subteams" {
  for_each = local.subteam_specs

  name                      = each.value.name
  description               = each.value.description
  privacy                   = "closed"
  notification_setting      = "notifications_enabled"
  parent_team_id            = github_team.product.id
  create_default_maintainer = false
}

# 3. Sub-team memberships (auto-maps org owners to 'maintainer' to match GitHub's behavior and avoid drift)
resource "github_team_membership" "memberships" {
  for_each = local.team_memberships

  team_id  = github_team.subteams[each.value.subteam].id
  username = each.value.username
  role     = var.verify_org_membership && try(data.github_membership.users[each.value.username].role, "") == "admin" ? "maintainer" : "member"

  lifecycle {
    precondition {
      condition     = !var.verify_org_membership || try(data.github_membership.users[each.value.username].state, "") == "active"
      error_message = "User '${each.value.username}' must be an active member of '${var.github_org}' before being added to '${local.subteam_specs[each.value.subteam].name}'."
    }
  }
}

# 4. Repository permission grants across the product repository and all component repositories
resource "github_team_repository" "permissions" {
  for_each = local.team_repository_grants

  team_id    = github_team.subteams[each.value.subteam].id
  repository = each.value.repository
  permission = each.value.permission

  lifecycle {
    precondition {
      condition     = !var.verify_repositories || !try(data.github_repository.product_repos[each.value.repository].archived, false)
      error_message = "Repository '${each.value.repository}' is archived and cannot receive team permission assignments."
    }
  }
}
