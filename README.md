# CycloTestOrg Management

Declarative GitHub Organization management for **`CycloTestOrg`** (compatible with **github.com**, **GitHub Enterprise Cloud**, and **GitHub Enterprise Server**) using **YAML + Terraform + GitHub Actions**.

Edit [`teams.yaml`](./teams.yaml), open a Pull Request to preview the `terraform plan`, and merge to `main` (or trigger the workflow manually) to reconcile custom roles, teams, members, and topic-driven repository permissions automatically.

## How the Topic → Team → Role Model Works

In GitHub, every repository access grant is a 3-way link: **`(Team, Repository, Role)`**.
Rather than repeating every repository under every team in `teams.yaml`, **predefined repository topics** act as the bridge:

1. **In GitHub (on each repository):** assign one (or two) predefined topics from `topics:` (e.g. `project-alpha`).
2. **In [`teams.yaml`](./teams.yaml) (`topics:`):** declare which teams get which role on any repository carrying that topic.
3. **In Terraform ([`main.tf`](./main.tf)):** `data "github_repositories"` discovers all non-archived organization repositories per topic and automatically creates the resulting `github_team_repository` assignments.
4. **Onboarding a new repository:** create the repo, tag it with a predefined topic, and re-run the workflow (**Actions → Run workflow → `apply`**) — no edit to `teams.yaml` is required.

### Precedence & Conflict Resolution

1. **Multi-topic collisions on the same `(team, repo)`:** when a repository carries multiple topics that assign *different* roles to the same team, Terraform selects the highest-ranked role according to `role_priority` (lowest → highest). If a conflicting role is missing from `role_priority`, Terraform fails fast with an explicit error.
2. **Manual per-repo overrides (`teams.<name>.repositories`):** explicit entries always win over topic-derived grants. Set a repository to `none` to explicitly suppress a topic-inherited grant for a specific team/repo pair.
3. **Exclusions:** `var.excluded_repositories` (default: `["management"]`) and per-topic `exclude: [...]` lists prevent sensitive repositories from receiving automatic topic grants. Archived repositories are always skipped (`archived:false`).

## Repository Structure

| Path | Purpose |
| --- | --- |
| [`teams.yaml`](./teams.yaml) | Source of truth declaring `role_priority`, `custom_roles`, `topics` access policies, `teams`, subteams, members, and manual `repositories` overrides |
| [`schemas/teams.schema.json`](./schemas/teams.schema.json) | JSON Schema used for IDE autocomplete and CI validation (lock `$defs.topicName` with an `enum` to enforce a strict org-wide topic catalog) |
| [`versions.tf`](./versions.tf) | Terraform & `integrations/github` (`~> 6.0`) provider config (including GHES `base_url` support) + remote backend template |
| [`variables.tf`](./variables.tf) | Input variables (`github_org`, `github_base_url`, `teams_file`, `verify_org_membership`, `enable_custom_roles`, `enable_topic_discovery`, `excluded_repositories`) |
| [`main.tf`](./main.tf) | Decodes `teams.yaml`, discovers repositories by topic, resolves conflicts/overrides, and manages roles, teams, memberships, and repository permissions |
| [`outputs.tf`](./outputs.tf) | Exposes created roles, teams, subteams, `discovered_repositories_by_topic`, `resolved_repository_assignments`, and counts |
| [`.github/workflows/terraform.yml`](./.github/workflows/terraform.yml) | CI/CD pipeline: YAML/schema/reference validation, `terraform fmt/validate/plan` on PRs, and `terraform apply` on `main`, manual dispatch, or `repository_dispatch` |

## YAML Schema (`teams.yaml`)

```yaml
role_priority:
  - pull
  - reviewer
  - triage
  - push
  - maintain
  - admin

custom_roles:
  reviewer:
    description: "PR reviewer: can review, comment, request reviews, and triage PRs without pushing or merging code"
    base_role: read # read | triage | write | maintain
    permissions:
      - request_pr_review
      - add_label
      - add_assignee

topics:
  project-alpha:
    description: "Repositories belonging to Project Alpha"
    exclude: []
    teams:
      team01: push
      team02: pull # switch to `reviewer` when enable_custom_roles = true

teams:
  team01:
    description: "Root-level team 01"
    privacy: closed # "closed" or "secret" (must be "closed" if subteams are defined)
    maintainers: [] # GitHub usernames (must be active org members)
    members: # GitHub usernames (must be active org members; org owners belong under maintainers)
      - MarcAureleCoste
    repositories: # explicit overrides: pull | triage | push | maintain | admin | <custom_role> | none
      repo-test-01: push
```

Terraform automatically verifies via `data "github_membership"` that every username is already an **active** member of the organization (and prevents assigning an Org Owner to `members`, which GitHub would force back to `maintainer`).

### Custom Repository Roles (`enable_custom_roles`)
GitHub custom repository roles require **GitHub Enterprise Cloud** or **GitHub Enterprise Server** (note: GHES < 3.19 limits orgs to 5 custom repository roles), so `github_organization_repository_role` creation is gated behind `enable_custom_roles` (default: `false`).
- On GitHub Enterprise Cloud or GitHub Enterprise Server, set repository variable **`ENABLE_CUSTOM_ROLES=true`** (*Settings → Secrets and variables → Actions → Variables*) to create the roles under `custom_roles` and reference them under `topics.<topic>.teams` or `teams.<name>.repositories`.
- Note on PR approvals: `base_role: read` permits viewing code, commenting, and submitting Approve / Request Changes reviews without pushing or merging, while binding approvals for branch-protection required reviews require `write` (`push`) access (typically paired with a branch protection rule or ruleset restricting pushes/merges to `main`).

## GitHub Enterprise Server (GHES) Compatibility

- **API Endpoint:** `.github/workflows/terraform.yml` automatically passes `${{ github.api_url }}/` to `TF_VAR_github_base_url` when running on GHES (you can also override it via repository variable `GITHUB_BASE_URL` or `-var="github_base_url=https://github.example.com/api/v3/"`).
- **Self-Hosted Runners:** set repository variable **`RUNNER_LABEL`** (e.g. `self-hosted`) if your GHES runners use a custom label instead of `ubuntu-latest`.
- **Actions Availability:** ensure `actions/checkout`, `hashicorp/setup-terraform`, and `actions/github-script` are enabled via GitHub Connect or synced to your GHES instance via `actions-sync`.

## Setup Required Before Running CI

### 1. Add the `ORG_ADMIN_TOKEN` repository secret
GitHub Actions' built-in `GITHUB_TOKEN` cannot create or manage organization teams or read all org repositories. Add a repository secret named **`ORG_ADMIN_TOKEN`** (*Settings → Secrets and variables → Actions*):

- **Fine-grained PAT** (Resource owner: your organization):
  - Organization permissions: **Members → Read and write** *(plus **Custom repository roles → Read and write** when `ENABLE_CUSTOM_ROLES=true`)*
  - Repository permissions: **Metadata → Read-only** and **Administration → Read and write** (across **All repositories** so topic discovery and permission assignment work automatically)
- *Or* a **Classic PAT** with `admin:org` and `repo`.

### 2. Configure Remote Terraform State (Important for CI!)
GitHub Actions runners are ephemeral — local `terraform.tfstate` is discarded after each run. Before running `terraform apply` multiple times (or enabling scheduled reconciliation), uncomment a remote backend in [`versions.tf`](./versions.tf):

- **HCP Terraform (free tier):** uncomment the `cloud { ... }` block and add your HCP API token as repository secret `TF_API_TOKEN`.
- **AWS S3 / MinIO / GCS / Azure Blob:** uncomment/add the corresponding `backend` block and credentials.

## Triggering the Workflow

- **Pull Request to `main`:** validates `teams.yaml`, runs `terraform plan`, and posts the plan as a PR comment.
- **Push / Merge to `main`:** validates `teams.yaml` and runs `terraform apply -auto-approve`.
- **Manual run (e.g. after tagging a new repo with a topic):** **Actions → Manage GitHub Teams (Terraform) → Run workflow** and choose `plan` or `apply`.
- **Webhook / automated reconciliation:** trigger `repository_dispatch` with `event_type: reconcile-repos`, or uncomment the `schedule` trigger in [`.github/workflows/terraform.yml`](./.github/workflows/terraform.yml) once remote state is configured.
