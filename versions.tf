terraform {
  required_version = ">= 1.5.0"

  required_providers {
    github = {
      source  = "integrations/github"
      version = "~> 6.0"
    }
  }

  # IMPORTANT FOR CI/CD:
  # GitHub Actions runners are ephemeral, so configure a remote backend isolated
  # per product before running multiple `terraform apply` workflows (otherwise
  # Terraform loses state between runs and attempts to recreate existing teams).
  #
  # Example (HCP Terraform / Terraform Cloud):
  # cloud {
  #   organization = "your-hcp-org"
  #   workspaces {
  #     tags = ["github-product-teams"]
  #   }
  # }
  #
  # Example (AWS S3 with per-product key passed via -backend-config="key=<product>/terraform.tfstate"):
  # backend "s3" {
  #   bucket       = "your-tfstate-bucket"
  #   region       = "eu-west-1"
  #   use_lockfile = true
  # }
}

provider "github" {
  owner    = var.github_org
  base_url = var.github_base_url != "" ? var.github_base_url : null
  # Reads GITHUB_TOKEN (and optionally GITHUB_BASE_URL) from the environment.
}
