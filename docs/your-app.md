# Use it with your own app

This guide deploys an app from its own repository. You need a Dockerfile, Terraform 1.11 or later, Docker, the AWS CLI signed in, and an AWS account.

For a complete example, see the [clinic appointments app](https://github.com/RootIn-Security/clinic-appointments). Its [first pull request](https://github.com/RootIn-Security/clinic-appointments/pull/1) shows the changes it needed to fit.

**Deploying creates billable resources.** `dev` costs [about $51 a month](../README.md#evidence) before traffic if you leave it running. Use it only with made-up data.

Here you deploy from your computer, which is the quickest way to try it. To deploy from GitHub Actions instead, follow steps 1 to 3, then [set up the pipelines](pipelines.md).

## 1. Check that your app fits

| Your app must | Details |
|---|---|
| Listen on `PORT` | `8080` unless you set `port` |
| Return 2xx on a health path | `/healthz` unless you set `health_path`. It must answer within a minute of starting. Don't make it depend on the database, or a short database outage replaces every copy of your app |
| Accept separate database settings | `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER` and `DB_PASSWORD`. If your app expects one `DATABASE_URL`, change the app |
| Encrypt database connections | [See below](#encrypt-database-connections) |
| Write files only to `/tmp` | If the image doesn't run as root and needs `/tmp`, add `VOLUME /tmp` to the Dockerfile. For an app that must write elsewhere, set `readonly_root_filesystem = false` |
| Keep nothing important in memory or on disk | Copies of your app come and go. Keep logins in signed cookies or the database |
| Trust the load balancer's headers | `X-Forwarded-For` has the visitor's address, and `X-Forwarded-Proto` says if they used HTTPS. Without the first, every visitor shares one login limit |

### Encrypt database connections

The database refuses unencrypted connections. To check that you are talking to the right server, your app also needs Amazon's certificates. Add them in your Dockerfile:

```dockerfile
ADD --chmod=444 https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem /app/rds-ca.pem
```

Then turn on full verification. For libraries built on libpq, such as psycopg, set `sslmode=verify-full` and `sslrootcert=/app/rds-ca.pem`. For Node.js with `pg`:

```js
new pg.Pool({ host, port, database, user, password, ssl: { ca: readFileSync("/app/rds-ca.pem", "utf8") } });
```

### Update the database when the app starts

There is no separate step for database changes, so apply them when the app starts, before it serves requests.

- **Take a lock first,** such as `pg_advisory_xact_lock`. Several copies can start at once.
- **Don't break the previous version.** It keeps running until the new one is healthy, and you may roll back to it. Add columns as optional, and remove old ones in a later release.
- **Keep changes quick.** An app that isn't healthy soon after its first minute is stopped. A change that takes longer needs its own one-off task, which this project doesn't include.

## 2. Set up the AWS account

Do this once per AWS account. Get this repository:

```
git clone https://github.com/RootIn-Security/rootin-aws-golden-path.git
cd rootin-aws-golden-path
```

Create `bootstrap/terraform.tfvars`. New AWS accounts may be limited to one region, so use yours:

```hcl
region       = "us-east-1"
alert_email  = "you@example.com"
repositories = ["my-app"]
```

The name must match the `name` you give the app in step 3. `repositories` is the full list of apps that get a container repository. When you add an app later, **keep the existing names**: Terraform removes the ones you leave out.

```
terraform -chdir=bootstrap init
terraform -chdir=bootstrap apply
```

Keep `bootstrap/terraform.tfstate` and `bootstrap/terraform.tfvars` somewhere safe and private. Terraform needs both to change this setup later, and Git ignores them. You'll use the outputs in the next steps.

## 3. Describe your app

In your app's repository, create an `infra` folder with this `main.tf`:

```hcl
terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {
    encrypt      = true
    use_lockfile = true
  }
}

variable "region" {
  type = string
}

variable "image" {
  type = string
}

variable "permissions_boundary_arn" {
  type = string
}

provider "aws" {
  region = var.region
}

module "app" {
  source = "git::https://github.com/RootIn-Security/rootin-aws-golden-path.git//modules/app?ref=<version>"

  name                     = "my-app"
  profile                  = "dev"
  image                    = var.image
  database                 = true
  permissions_boundary_arn = var.permissions_boundary_arn

  environment = {
    LOG_LEVEL = "info"
  }

  secrets = {
    SESSION_SECRET = aws_secretsmanager_secret_version.session.arn
  }
}

# A secret that AWS generates. Its value never enters Terraform's state.
ephemeral "aws_secretsmanager_random_password" "session" {
  password_length     = 40
  exclude_punctuation = true
}

resource "aws_secretsmanager_secret" "session" {
  name_prefix             = "my-app-dev/session-"
  recovery_window_in_days = 0 # Deleted at once. Use 7 or more in production.
}

resource "aws_secretsmanager_secret_version" "session" {
  secret_id                = aws_secretsmanager_secret.session.id
  secret_string_wo         = ephemeral.aws_secretsmanager_random_password.session.random_password
  secret_string_wo_version = 1
}

output "url" {
  value = module.app.url
}
```

- **`<version>`:** pin it, so the platform changes only when you choose. Use a tag from the [releases page](https://github.com/RootIn-Security/rootin-aws-golden-path/releases) if there is one, or the commit that `git rev-parse HEAD` prints in your copy of this repository.
- **`permissions_boundary_arn`:** caps what your app's AWS roles can ever do, even if someone attaches a broader policy later.
- **No secrets of your own?** Remove the `secrets` block and the three blocks after the module.

Every other setting is in [modules/app/variables.tf](../modules/app/variables.tf).

Add two more files, using the bootstrap outputs. `infra/backend.hcl`, with the `state_bucket` output:

```hcl
bucket = "<state-bucket>"
key    = "my-app/dev.tfstate"
region = "us-east-1"
```

`infra/terraform.tfvars`, with the `permissions_boundary_arn` output. You'll get the digest in the next step:

```hcl
region                   = "us-east-1"
image                    = "<repository-url>@sha256:<digest>"
permissions_boundary_arn = "<permissions-boundary-arn>"
```

Both contain your AWS account ID, so keep them out of Git. Do commit `infra/.terraform.lock.hcl`. Add this to `.gitignore`:

```
.terraform/
*.tfstate
*.tfstate.*
*.tfvars
backend.hcl
```

## 4. Build and push the image

`<repository-url>` comes from the `repository_urls` output, and `<registry>` is the part before the `/`. Tags can't be overwritten, so use a new one for every release.

```
docker build --platform linux/amd64 -t <repository-url>:v1 .
```

Sign in on macOS or Linux:

```
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin <registry>
```

<a id="windows"></a>On Windows, that can fail with `The stub received bad data`: the token is too long for Windows Credential Manager. In PowerShell, use a temporary folder instead:

```powershell
$env:DOCKER_CONFIG = "$env:TEMP\ecr-login"
New-Item -ItemType Directory -Force $env:DOCKER_CONFIG
Set-Content -Encoding ascii "$env:DOCKER_CONFIG\config.json" '{"auths":{"none":{}}}'
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin <registry>
```

Docker warns that the token is stored unencrypted, so delete the folder after you push.

Push on any system:

```
docker push <repository-url>:v1
```

Copy the `sha256:...` digest it prints into `infra/terraform.tfvars`. A digest always means exactly this image, while a tag is only a label.

On Windows, now delete the temporary sign-in:

```powershell
Remove-Item -Recurse -Force $env:DOCKER_CONFIG; Remove-Item Env:DOCKER_CONFIG
```

## 5. Deploy

```
terraform -chdir=infra init "-backend-config=backend.hcl"
terraform -chdir=infra apply
```

Read the plan before you type `yes`. The first deployment takes about 12 minutes, mostly for the database, then prints the URL.

Without a domain, `dev` uses plain HTTP and is open to the internet. Cookies marked `Secure` don't work there, so mark them only when `X-Forwarded-Proto` is `https`.

If your app doesn't start, look at its logs. The app's name in AWS includes the profile:

```
aws logs describe-log-groups --log-group-name-prefix /ecs/my-app-dev --query "logGroups[].logGroupName"
aws logs tail <log-group> --since 30m
```

### If the firewall blocks normal use

The firewall is on in `standard` and `regulated`. It answers 403 to text that looks like an attack, and people do write such text: a note that mentions `../../reports` or contains a pasted `<script>` tag can't be saved. Test with the kind of text your users really write. In `dev`, turn it on with `overrides = { waf_enabled = true }`.

To see which rule blocked a request, look in the `aws-waf-logs-<name>-<profile>` log group. Then let that rule count matches instead of blocking them:

```hcl
overrides = {
  waf_count_rules = ["GenericLFI_BODY", "CrossSiteScripting_BODY"]
}
```

**This removes a layer of protection for the whole app,** so do it only for rules that your app handles safely itself. For these two, that means it never uses text from users as a file path, and always escapes it when showing it. Matches are still logged. Rules against known exploits, such as Log4j, can't be turned off this way.

## 6. Release and roll back

**To release,** push the image with a new tag, put its digest in `infra/terraform.tfvars`, and run `terraform -chdir=infra apply`. The plan should change only the task definition and the service. **Stop if it wants to replace the database.**

The old version keeps serving until the new one is healthy. If the new one never becomes healthy, AWS returns to the old one and the apply fails.

**To roll back** a release that is healthy but wrong, put the earlier digest back and apply again. To find it:

```
aws ecr describe-images --region us-east-1 --repository-name my-app --image-ids imageTag=v1 --query "imageDetails[0].imageDigest" --output text
```

A rollback changes the app, not the database. Its data and new columns stay. The repository keeps the last 100 entries, which is at least 25 releases.

## 7. Go to production, or remove it

For production, set `profile = "standard"` and add a `domain`. See the [profiles](../README.md#profiles) and [known limits](../README.md#known-limits). Give each environment its own `key` in `backend.hcl`.

To remove a `dev` environment, **including its database and all its data**:

```
terraform -chdir=infra destroy
```

The bootstrap setup and your images stay.
