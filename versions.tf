terraform {
  required_version = ">= 1.5.0"

  required_providers {
    github = {
      source  = "integrations/github"
      version = "~> 6.0"
    }
  }

  # IMPORTANT FOR CI/CD:
  # GitHub Actions runners are ephemeral, so configure a remote backend before
  # running multiple `terraform apply` workflows (otherwise Terraform loses
  # state between runs and attempts to recreate existing teams).
  #
  # Example (HCP Terraform / Terraform Cloud — free tier):
  # cloud {
  #   organization = "your-hcp-org"
  #   workspaces {
  #     name = "cyclotestorg-management"
  #   }
  # }
  #
  # Example (AWS S3):
  # backend "s3" {
  #   bucket       = "your-tfstate-bucket"
  #   key          = "cyclotestorg/management/terraform.tfstate"
  #   region       = "eu-west-1"
  #   use_lockfile = true
  # }
}

provider "github" {
  owner    = var.github_org
  base_url = var.github_base_url != "" ? var.github_base_url : null
  # Reads GITHUB_TOKEN (and optionally GITHUB_BASE_URL) from the environment.
}
