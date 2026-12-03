variable "product_name" {
  description = "Name of the product (matches the product repository name, e.g. 'product-A')."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9._-]+$", var.product_name))
    error_message = "product_name must contain only letters, digits, dots, underscores, or hyphens."
  }
}

variable "github_org" {
  description = "GitHub organization login managed by this configuration."
  type        = string
  default     = "CycloTestOrg"
}

variable "github_base_url" {
  description = "Optional GitHub API base URL for GitHub Enterprise Server (e.g. 'https://github.example.com/api/v3/'). Leave empty for github.com."
  type        = string
  default     = ""
}

variable "teams_file" {
  description = "Path (absolute or relative to this module) to the product's teams.yaml file defining viewers, users, and admins."
  type        = string
  default     = "teams.yaml"
}

variable "readme_file" {
  description = "Optional path (absolute or relative to this module) to the product's README.md used to discover associated component repositories under '## Component Repositories'."
  type        = string
  default     = ""
}

variable "component_repositories" {
  description = "Optional explicit list of component repository names belonging to this product (merged with repositories parsed from readme_file)."
  type        = list(string)
  default     = []
}

variable "verify_org_membership" {
  description = "When true, verify that every user in teams.yaml is an active member of the organization and automatically map org owners to team maintainers."
  type        = bool
  default     = true
}

variable "verify_repositories" {
  description = "When true, verify that the product repository and all component repositories exist in the organization and are not archived."
  type        = bool
  default     = true
}
