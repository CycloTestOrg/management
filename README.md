# CycloTestOrg Management

Declarative GitHub Organization management for **`CycloTestOrg`** using **YAML + Terraform + GitHub Actions**.

Edit [`teams.yaml`](./teams.yaml), open a Pull Request to preview the `terraform plan`, and merge to `main` (or trigger the workflow manually) to reconcile teams, members, and repository permissions automatically.

## Repository Structure

| Path | Purpose |
| --- | --- |
| [`teams.yaml`](./teams.yaml) | Source of truth declaring custom repository roles, GitHub teams, subteams, members, maintainers, and repository permissions |
| [`schemas/teams.schema.json`](./schemas/teams.schema.json) | JSON Schema used for IDE autocomplete and CI validation |
| [`versions.tf`](./versions.tf) | Terraform & `integrations/github` (`~> 6.0`) provider config + remote backend template |
| [`variables.tf`](./variables.tf) | Input variables (`github_org`, `teams_file`, `verify_org_membership`, `enable_custom_roles`) |
| [`main.tf`](./main.tf) | Decodes `teams.yaml` and manages `github_organization_repository_role`, `github_team`, `github_team_membership`, and `github_team_repository` |
| [`outputs.tf`](./outputs.tf) | Exposes created custom roles, team/subteam IDs, slugs, and assignment counts |
| [`.github/workflows/terraform.yml`](./.github/workflows/terraform.yml) | CI/CD pipeline: YAML validation, `terraform fmt/validate/plan` on PRs, and `terraform apply` on `main` |

## YAML Schema (`teams.yaml`)

Declares custom repository roles (`custom_roles`, e.g., `reviewer`), root-level teams (`team01`, `team02`, `team03`), and nested subteams (`subteam01` under `team03`):

```yaml
custom_roles:
  reviewer:
    description: "PR reviewer: can review, comment, request reviews, and triage PRs without pushing or merging code"
    base_role: read # read | triage | write | maintain
    permissions:
      - request_pr_review
      - add_label
      - add_assignee

teams:
  team01:
    description: "Root-level team 01"
    privacy: closed # "closed" or "secret" (must be "closed" if subteams are defined)
    maintainers: [] # GitHub usernames (must be active org members)
    members: # GitHub usernames (must be active org members; org owners belong under maintainers)
      - MarcAureleCoste
    repositories: # pull | triage | push | maintain | admin | <custom_role_name>
      repo-test-01: push

  team02:
    description: "Root-level team 02"
    privacy: closed
    maintainers: []
    members:
      - 8p2e8mik
    repositories:
      repo-test-02: push

  team03:
    description: "Root-level team 03"
    privacy: closed
    maintainers: []
    members:
      - MarcAureleCoste
    repositories:
      repo-test-03: push
    subteams:
      subteam01:
        description: "Subteam 01 under team03"
        privacy: closed # GitHub requires child teams to be "closed"
        maintainers: []
        members:
          - 8p2e8mik
        repositories: {} # inherits parent team repository permissions automatically
```

Terraform automatically verifies via `data "github_membership"` that every username is already an **active** member of `CycloTestOrg` (and prevents assigning an Org Owner to `members`, which GitHub would force back to `maintainer`).

### Custom Repository Roles (`enable_custom_roles`)
GitHub custom repository roles require **GitHub Enterprise Cloud**, so `github_organization_repository_role` creation is gated behind `enable_custom_roles` (default: `false`).
- Once on GitHub Enterprise Cloud, set repository variable **`ENABLE_CUSTOM_ROLES=true`** (*Settings → Secrets and variables → Actions → Variables*) to create the roles under `custom_roles` and assign them by name in `teams.<name>.repositories`.
- Note on PR approvals: `base_role: read` permits viewing code, commenting, and submitting Approve / Request Changes reviews without pushing or merging, while binding approvals for branch-protection required reviews require `write` (`push`) access (typically paired with a branch protection rule or ruleset restricting pushes/merges to `main`).

## Setup Required Before Running CI

### 1. Add the `ORG_ADMIN_TOKEN` repository secret
GitHub Actions' built-in `GITHUB_TOKEN` cannot create or manage organization teams. Add a repository secret named **`ORG_ADMIN_TOKEN`** (*Settings → Secrets and variables → Actions*):

- **Fine-grained PAT** (Resource owner: `CycloTestOrg`):
  - Organization permissions: **Members → Read and write** *(plus **Custom repository roles → Read and write** when `ENABLE_CUSTOM_ROLES=true`)*
  - Repository permissions: **Administration → Read and write** *(needed once assigning `repositories`)*
- *Or* a **Classic PAT** with `admin:org` (and `repo` for private repositories).

### 2. Configure Remote Terraform State (Important for CI!)
GitHub Actions runners are ephemeral — local `terraform.tfstate` is discarded after each run. Before running `terraform apply` multiple times from CI, uncomment a remote backend in [`versions.tf`](./versions.tf):

- **HCP Terraform (free tier):** uncomment the `cloud { ... }` block and add your HCP API token as repository secret `TF_API_TOKEN`.
- **AWS S3 / GCS / Azure Blob:** uncomment/add the corresponding `backend` block and credentials.

## Triggering the Workflow

- **Pull Request to `main`:** validates `teams.yaml`, runs `terraform plan`, and posts the plan as a PR comment.
- **Push / Merge to `main`:** validates `teams.yaml` and runs `terraform apply -auto-approve`.
- **Manual run:** **Actions → Manage GitHub Teams (Terraform) → Run workflow** and choose `plan` or `apply`.
