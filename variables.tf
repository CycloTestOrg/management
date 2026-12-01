variable "github_org" {
  description = "GitHub organization login managed by this configuration."
  type        = string
  default     = "CycloTestOrg"
}

variable "teams_file" {
  description = "Path (relative to this module) to the YAML file defining GitHub teams and custom roles."
  type        = string
  default     = "teams.yaml"
}

variable "verify_org_membership" {
  description = "When true, verify that every user assigned to a team is already an active member of the organization."
  type        = bool
  default     = true
}

variable "enable_custom_roles" {
  description = "When true, create custom repository roles defined under 'custom_roles' in teams.yaml (requires GitHub Enterprise Cloud)."
  type        = bool
  default     = false
}
