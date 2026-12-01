output "custom_roles" {
  description = "Summary of custom GitHub repository roles managed by Terraform (populated when enable_custom_roles = true)."
  value = {
    for name, role in github_organization_repository_role.custom_roles : name => {
      role_id   = role.role_id
      base_role = role.base_role
    }
  }
}

output "teams" {
  description = "Summary of root-level GitHub teams managed by Terraform."
  value = {
    for name, team in github_team.teams : name => {
      id   = team.id
      slug = team.slug
    }
  }
}

output "subteams" {
  description = "Summary of GitHub subteams managed by Terraform."
  value = {
    for name, team in github_team.subteams : name => {
      id          = team.id
      slug        = team.slug
      parent_team = local.subteams[name].parent_team
    }
  }
}

output "membership_count" {
  description = "Total number of team membership assignments managed."
  value       = length(github_team_membership.memberships)
}

output "repository_assignment_count" {
  description = "Total number of team-to-repository permission assignments managed."
  value       = length(github_team_repository.repositories)
}
