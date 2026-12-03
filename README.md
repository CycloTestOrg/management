# management — Enforced Product GitHub Teams (Terraform)

Shared Terraform configuration and reusable GitHub Actions workflow for provisioning a standardized, enforced GitHub team hierarchy per **product**.

## How the Product Model Works

Each product in `CycloTestOrg` consists of:
1. A **product repository** (e.g. `product-A`, `product-B`) containing:
   - `README.md` with a `## Component Repositories` section listing the product's component repositories.
   - `teams.yaml` declaring team memberships strictly under `viewers`, `users`, and `admins`.
   - `.github/workflows/teams.yml` calling this repository's reusable workflow.
2. Zero or more **component repositories** (e.g. `product-A-comp-01`, `product-A-comp-02`).

When the product repository's CI pipeline runs Terraform from `management`, it enforces the exact team structure below:

| GitHub Team | Parent Team | Repository Permission (Product + Components) |
| --- | --- | --- |
| `team-<product-name>` | *(root)* | *(none — container team only)* |
| `team-<product-name>-viewers` | `team-<product-name>` | `pull` (Read) |
| `team-<product-name>-users` | `team-<product-name>` | `push` (Write) |
| `team-<product-name>-admins` | `team-<product-name>` | `admin` (Admin) |

> **Why sub-teams are prefixed with `team-<product-name>-`:** GitHub requires team names and slugs to be unique across the entire organization, even for nested child teams.

## Repository Structure

| Path | Purpose |
| --- | --- |
| [`versions.tf`](./versions.tf) | Terraform (`>= 1.5.0`) and `integrations/github` (`~> 6.0`) provider configuration (with GHES `base_url` support and commented remote backend templates) |
| [`variables.tf`](./variables.tf) | Input variables (`product_name`, `github_org`, `github_base_url`, `teams_file`, `readme_file`, `component_repositories`, `verify_org_membership`, `verify_repositories`) |
| [`main.tf`](./main.tf) | Enforces parent team, 3 sub-teams, org-member-validated memberships (auto-handling org owners), `README.md` component discovery, and repository permissions |
| [`outputs.tf`](./outputs.tf) | Exposes created teams, managed repositories, and assignment counts |
| [`schemas/teams.schema.json`](./schemas/teams.schema.json) | Strict Draft 2020-12 JSON Schema allowing only `viewers`, `users`, and `admins` |
| [`.github/workflows/product-teams.yml`](./.github/workflows/product-teams.yml) | Reusable GitHub Actions workflow invoked by each product repository |

## Product Repository Conventions

### 1. `teams.yaml`

```yaml
---
viewers:
  - user01
  - user02
users:
  - user01
admins:
  - user03
```

- Only `viewers`, `users`, and `admins` keys are accepted (`additionalProperties: false`).
- Every username must be an active member of the GitHub organization. Organization owners are automatically assigned the GitHub team `maintainer` role to match GitHub's API behavior and avoid Terraform drift.

### 2. `README.md`

List associated component repositories as Markdown bullets under `## Component Repositories`:

```markdown
## Component Repositories

- [product-A-comp-01](https://github.com/CycloTestOrg/product-A-comp-01)
- [product-A-comp-02](https://github.com/CycloTestOrg/product-A-comp-02)
```

### 3. `.github/workflows/teams.yml`

```yaml
name: Product Teams (Terraform)

on:
  pull_request:
    paths:
      - teams.yaml
      - README.md
      - .github/workflows/teams.yml
  push:
    branches:
      - main
    paths:
      - teams.yaml
      - README.md
      - .github/workflows/teams.yml
  workflow_dispatch:
    inputs:
      action:
        description: "Terraform action to run"
        type: choice
        options:
          - plan
          - apply
        default: plan

permissions:
  contents: read
  pull-requests: write

jobs:
  teams:
    uses: CycloTestOrg/management/.github/workflows/product-teams.yml@feat/product-teams-terraform
    with:
      management_ref: feat/product-teams-terraform
      action: ${{ github.event_name == 'workflow_dispatch' && inputs.action || '' }}
    secrets: inherit
```

## Setup Prerequisites

1. **`ORG_ADMIN_TOKEN` secret:** Configure `ORG_ADMIN_TOKEN` as an **Organization Actions secret** in `CycloTestOrg` (recommended so every product repository inherits it automatically) or as a repository secret on each product repository.
   - Fine-grained PAT: **Org Members → Read & write** and **All repositories → Metadata (Read) & Administration (Read & write)**; or
   - Classic PAT: `admin:org` and `repo`.
2. **Remote Terraform State:** Before running repeated `terraform apply` workflows per product on ephemeral GitHub Actions runners, configure a per-product remote backend in [`versions.tf`](./versions.tf) (e.g., HCP Terraform workspace per product or S3 key `<product-name>/terraform.tfstate`).
