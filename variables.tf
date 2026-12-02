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
  description = "Path (relative to this module) to the YAML file defining GitHub teams, custom roles, and topic-based access policies."
  type        = string
  default     = "teams.yaml"
}

variable "verify_org_membership" {
  description = "When true, verify that every user assigned to a team is already an active member of the organization."
  type        = bool
  default     = true
}

variable "enable_custom_roles" {
  description = "When true, create custom repository roles defined under 'custom_roles' in teams.yaml (requires GitHub Enterprise Cloud or GitHub Enterprise Server)."
  type        = bool
  default     = false
}

variable "enable_topic_discovery" {
  description = "When true, dynamically discover non-archived organization repositories matching topics declared under 'topics' in teams.yaml."
  type        = bool
  default     = true
}

variable "excluded_repositories" {
  description = "Repositories always excluded from automatic topic-based discovery (explicit entries under teams.<name>.repositories still apply)."
  type        = list(string)
  default     = ["management"]
}
