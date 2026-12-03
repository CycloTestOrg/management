output "product_team" {
  description = "Parent GitHub team created for the product."
  value = {
    id   = github_team.product.id
    name = github_team.product.name
    slug = github_team.product.slug
  }
}

output "subteams" {
  description = "Enforced sub-teams created under the product parent team."
  value = {
    for role, team in github_team.subteams : role => {
      id         = team.id
      name       = team.name
      slug       = team.slug
      permission = local.subteam_specs[role].permission
    }
  }
}

output "managed_repositories" {
  description = "Product repository and associated component repositories receiving team permissions."
  value       = sort(tolist(local.product_repositories))
}

output "membership_count" {
  description = "Total number of sub-team membership assignments managed."
  value       = length(github_team_membership.memberships)
}

output "repository_assignment_count" {
  description = "Total number of team-to-repository permission assignments managed."
  value       = length(github_team_repository.permissions)
}
