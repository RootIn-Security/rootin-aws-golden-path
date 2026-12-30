# Deploy your app from GitHub Actions

These pipelines check, sign and deploy an app from its own repository. No AWS keys are stored in GitHub. They need version `v0.2.0` or later.

First [set up your app](your-app.md) through step 3. Your `infra` folder must accept the variables `region`, `image` and `permissions_boundary_arn`, and have a `url` output, as in that guide.

| Pipeline | Run it on | What it does |
|---|---|---|
| `app-check.yml` | Pull requests | Validates the Terraform, scans the configuration and image, and comments the `dev` plan on the pull request |
| `app-image.yml` | `main` | Builds, scans, pushes and signs the image |
| `app-deploy.yml` | By hand | Verifies the signature, checks the plan against policy, deploys and tests the URL. Can also destroy |

For working copies of every file on this page, see the [clinic appointments app](https://github.com/RootIn-Security/clinic-appointments/tree/main/.github/workflows).

## 1. Give your repository access

Print the two IDs that identify your repository, even if it is renamed or someone else takes its name later:

```
gh api repos/<owner>/<repo> --jq '.owner.id, .id'
```

Add your app to `bootstrap/terraform.tfvars`, next to the settings that are already there, and apply:

```hcl
repositories = ["my-app"]

app_repositories = {
  my-app = { owner = "<owner>", owner_id = 123, name = "<repo>", id = 456 }
}
```

```
terraform -chdir=bootstrap apply
```

This creates two roles for the app:

- **Plan**, for pull requests. Read-only. It can also read the app's `dev` secrets, because Terraform needs them to plan. Forks get no access.
- **Deploy**, for `main` only. Roles it creates are capped by the permissions boundary.

Neither can use another app's images, secrets, Terraform state or database. **This is protection against mistakes, not full isolation:** both roles still have broad access to the rest of the account. Apps that must not trust each other belong in separate AWS accounts.

These limits go by name. Start the names of your own secrets with `<app>-<environment>/`, such as `my-app-dev/session-`, or pull requests can't plan.

## 2. Tell GitHub about your account

```
gh variable set AWS_REGION --body us-east-1
gh secret set AWS_ACCOUNT_ID
```

The account ID is not a credential. Storing it as a secret keeps it out of logs.

**Protect `main`:** require pull requests and passing checks. Anyone who can push to `main` can deploy.

## 3. Add the workflows

Replace `<version>` with a [release](https://github.com/RootIn-Security/rootin-aws-golden-path/releases). For the strictest pin, use the full commit ID of that release.

`.github/workflows/check.yml`:

```yaml
name: Check
on: pull_request

permissions: {}

jobs:
  check:
    uses: RootIn-Security/rootin-aws-golden-path/.github/workflows/app-check.yml@<version>
    permissions:
      contents: read
      id-token: write
      pull-requests: write
    with:
      app: my-app
      aws-region: ${{ vars.AWS_REGION }}
    secrets:
      aws-account-id: ${{ secrets.AWS_ACCOUNT_ID }}
```

`.github/workflows/image.yml`:

```yaml
name: Image
on:
  push:
    branches: [main]
  workflow_dispatch:

permissions: {}

jobs:
  image:
    uses: RootIn-Security/rootin-aws-golden-path/.github/workflows/app-image.yml@<version>
    permissions:
      contents: read
      id-token: write
    with:
      app: my-app
      aws-region: ${{ vars.AWS_REGION }}
    secrets:
      aws-account-id: ${{ secrets.AWS_ACCOUNT_ID }}
```

`.github/workflows/deploy.yml`:

```yaml
name: Deploy dev
on:
  workflow_dispatch:
    inputs:
      action:
        description: Destroy deletes the database and its data
        type: choice
        options: [deploy, destroy]
        default: deploy
      digest:
        description: Image to deploy, as sha256:... Empty means the newest.
        type: string
        default: ""

permissions: {}

jobs:
  deploy:
    uses: RootIn-Security/rootin-aws-golden-path/.github/workflows/app-deploy.yml@<version>
    permissions:
      contents: read
      id-token: write
    with:
      app: my-app
      aws-region: ${{ vars.AWS_REGION }}
      action: ${{ inputs.action }}
      digest: ${{ inputs.digest }}
    secrets:
      aws-account-id: ${{ secrets.AWS_ACCOUNT_ID }}
```

**Private repositories:** signing writes your repository's name, workflow and commit to the public [Sigstore log](https://docs.sigstore.dev/logging/overview/), and it can't be removed. The image pipeline refuses to run until you accept that with `allow-public-signature: true` under `with`.

## 4. Use them

- **First pull request:** no image exists yet, so the plan uses a placeholder and says so.
- **Release:** merge to `main`, wait for the Image workflow, then run Deploy.
- **Roll back:** run Deploy with an older digest. Each Image run shows its digest in the summary. Only images signed by the pipeline deploy, so images you pushed by hand are refused.
- **Remove:** run Deploy with `destroy`.

For another environment, pass `environment` and `var-file` to `app-deploy.yml`:

```yaml
      environment: production
      var-file: production.tfvars
```

It gets its own Terraform state. Commit that file, with nothing secret in it. Your `.gitignore` needs an exception: `!production.tfvars`.
