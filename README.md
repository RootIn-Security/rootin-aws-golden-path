# RootIn AWS Golden Path

**Bring a Dockerfile. Get a secure, autoscaling AWS environment, with the evidence to back it up.**

Terraform modules and CI/CD workflows for small teams that handle sensitive data and don't have a platform team.

> **Status: in development.** All three profiles have been deployed to AWS and [tested](#evidence), `regulated` with a smaller database and without enforced encryption. Results are published only once measured.

[![Watch the 85-second demo](docs/demo.png)](https://rootin-security.com/blog/breaking-our-own-aws-platform)

**[Watch the demo and read the case study](https://rootin-security.com/blog/breaking-our-own-aws-platform)** (85 seconds, no sound): what happened when we broke it on purpose.

## What you get

- **Runtime:** ECS Fargate with autoscaling, and rollback when a release never becomes healthy
- **Data:** encrypted PostgreSQL with backups, reachable only from the app
- **Security:** a database password that never enters Terraform state, HTTPS, read-only containers, an app role that starts with no permissions
- **Edge protection:** AWS WAF with managed rules and a per-IP rate limit, on by default in `standard`
- **Delivery:** GitHub Actions with no stored AWS keys; images scanned, signed and deployed by digest
- **Reliability:** SLOs, burn-rate alerts, a dashboard and [runbooks](docs/runbooks/README.md), on by default in `standard`
- **Regulated data:** a `regulated` profile with encryption enforced inside the network, six years of logs and a [table of the HIPAA safeguards it supports](docs/hipaa.md)
- **Proof:** [scripts](prove/README.md) that load it, break it and restore it
- **Cost control:** a budget alarm, and a `dev` profile without NAT gateways

## How it works

You describe the app in one file:

```hcl
module "app" {
  source = "git::https://github.com/RootIn-Security/rootin-aws-golden-path.git//modules/app?ref=<version>"

  name        = "patient-portal"
  profile     = "standard"
  image       = var.image
  port        = 8080
  health_path = "/healthz"
  database    = true
  domain      = { name = "app.example.com", zone_id = "Z0123456789" }
}
```

Your container must listen on `PORT` and return 2xx on the health path. With `database = true` it also receives `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER` and `DB_PASSWORD`. Only `/tmp` is writable by default; a non-root image needs `VOLUME /tmp` in its Dockerfile.

The database accepts only encrypted connections, and there is no separate step for database changes: your app applies them when it starts.

**[Use it with your own app](docs/your-app.md)** covers all of this, from checking that your app fits to rolling back a release. For a complete example, see the [clinic appointments app](https://github.com/RootIn-Security/clinic-appointments), a Node.js app with its own repository, database changes and pipelines.

Under heavy load, your app should refuse extra requests quickly and still answer the health path. An app that queues everything looks dead to the load balancer, and gets replaced when it is only busy. [The sample app](sample-app/app.py) shows one way.

![Architecture: GitHub Actions tests, signs and deploys the image. Users reach app tasks in two availability zones through AWS WAF and a load balancer. The tasks use a PostgreSQL primary with a standby in the second zone.](docs/architecture.svg)

The diagram shows `standard`, and what `regulated` adds. In `dev`, tasks run in public subnets without NAT gateways, and still accept traffic only from the load balancer.

## Profiles

| Profile | Design | Use it for |
|---|---|---|
| `dev` | One Fargate Spot task, single-AZ database, no NAT gateway | Demos and testing, never real user data |
| `standard` | Multi-AZ app and database, on-demand baseline plus Spot | Most production apps |
| `regulated` | `standard` without Spot, plus encryption enforced inside the network, your own encryption key, database audit logs, six years of logs and 35 days of backups | Apps under HIPAA or similar rules |

## Try it

You need Terraform 1.11+, Docker, the AWS CLI and an AWS account. **This creates billable resources.**

The commands use `us-east-1`. New AWS accounts may be limited to one region: to use another, set `region` in both stacks and in `backend.hcl`.

1. **Bootstrap the account** (budget alarm, state bucket, container repository):

   ```
   terraform -chdir=bootstrap init
   terraform -chdir=bootstrap apply -var alert_email=you@example.com
   ```

2. **Push the sample app.** Take the repository URL from the output:

   ```
   aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin <account-id>.dkr.ecr.us-east-1.amazonaws.com
   docker build --platform linux/amd64 --build-arg APP_VERSION=v1 -t <repository-url>:v1 sample-app
   docker push <repository-url>:v1
   ```

   On Windows, `docker login` can fail with `The stub received bad data`. [Sign in this way instead](docs/your-app.md#windows).

3. **Deploy.** In `examples/sample-app`, copy `backend.hcl.example` to `backend.hcl` and `terraform.tfvars.example` to `terraform.tfvars`, fill them in, then:

   ```
   terraform -chdir=examples/sample-app init "-backend-config=backend.hcl"
   terraform -chdir=examples/sample-app apply
   ```

4. **Tear down.** One command removes the `dev` environment:

   ```
   terraform -chdir=examples/sample-app destroy
   ```

   `standard` and `regulated` block this on purpose: set `overrides = { deletion_protection = false }` on the module and apply first. The bootstrap stack stays.

Run the tests, which need no AWS account, with `terraform init -backend=false` and `terraform test` in any folder under `modules/`.

## Pipeline

These workflows deploy the sample app. **[Use the same pipeline in your own app's repository](docs/pipelines.md)** with three short files.

| Workflow | Runs on | What it does |
|---|---|---|
| [Check](.github/workflows/check.yml) | Every pull request and `main` | Tests the Terraform, app and policies; scans configuration and image; comments the `dev` plan on the pull request |
| [Image](.github/workflows/image.yml) | `main`, when the app changes | Builds, scans, pushes and signs the image |
| [Deploy dev](.github/workflows/deploy.yml) | By hand | Verifies the signature, checks the plan against policy, deploys, tests the URL; can also destroy |

How access is limited:

- **No AWS keys in GitHub.** Each job gets credentials that last up to an hour, tied to this repository's permanent ID.
- **Pull requests are read-only.** They can plan, and read the app's `dev` secrets because Terraform needs them to plan. Forks get no access.
- **Each app has its own access.** Its pipeline can't use another app's images, secrets, state or database. For full isolation, use separate AWS accounts.
- **Only `main` can deploy.** Roles it creates are capped by a permissions boundary, so the pipeline cannot create an administrator.
- **The image job can only push images,** and gets that access after the build and scan.
- **Actions are pinned to commits, and tools to checksums.**

[Policy rules](policy/terraform.rego) stop a plan that would expose or delete a database, open a port other than 80 or 443, create an uncapped role, or deploy an image by tag.

To run these sample app workflows in your copy of this repository, add this to `bootstrap/terraform.tfvars` and apply. `gh api repos/<owner>/<name> --jq '.owner.id, .id'` prints both IDs.

```hcl
github_repository = { owner = "<owner>", owner_id = 123, name = "<name>", id = 456 }
```

Then set the repository variable `AWS_REGION` and the secret `AWS_ACCOUNT_ID`. The account ID is not a credential; storing it as a secret keeps it out of public logs.

## Service level objectives

The defaults, measured over 30 days at the load balancer:

| Objective | Target | Error budget |
|---|---|---|
| Availability | 99.9% of requests without a server error | About 43 minutes of full outage |
| Latency | 99% of responses start within 1 second | 1% may be slower |

Alerts follow how fast the budget is being used, not single errors. Each needs a long and a short window to agree, so a brief spike does not page anyone and an alert clears soon after the fix.

| Alert | Fires when | Means |
|---|---|---|
| Fast burn | 2% of the budget is gone in 1 hour, and still burning over the last 5 minutes | Act now |
| Slow burn | 5% is gone in 6 hours, and still burning over the last 30 minutes | Act today |

You also hear about failed releases, database events, and having no healthy task. Every alert links to a runbook. Set `alert_email` on the module, or the `ALERT_EMAIL` secret for the pipeline, and confirm the email AWS sends.

Change the targets with `slo = { availability = 99.5, latency_ms = 500 }`.

## Known limits

- AWS reports CPU almost three minutes late, so new tasks take about four minutes to help. Before an expected spike, raise `overrides.min_tasks`.
- A restore can go back to about five minutes ago. If the database itself is lost, so are those minutes.
- If your domain has CAA records, they must allow `amazon.com`, or the HTTPS certificate fails.
- The AWS free plan allows only the smallest database and one day of backups. For `standard`, set `db_instance_class = "db.t4g.micro"` and `backup_retention_days = 1` in `overrides`. `regulated` also needs `vpc_encryption = "monitor"`, and then fails the policy check on purpose.
- Alerts ignore windows with fewer than 5 bad requests, so apps with very little traffic may not page on errors.
- The "no healthy task" alert takes about 10 minutes. With enough traffic, the fast-burn alert covers the same outage sooner.
- The scan fails only on vulnerabilities that have a fix. Unfixed ones are not reported as failures.
- Signatures are recorded for good in the public Sigstore log, with the repository and workflow name. That matters if your repository is private.
- Anyone who can push to `main` can deploy. Protect the branch.
- The app connects as the database's main user. Create a narrower user before production.
- Without a domain, `dev` serves plain HTTP.
- The budget alarm sends email. It does not stop resources, and AWS billing data lags by hours.

## Evidence

Each result is from one run on real AWS, in us-east-2, on 2026-12-28 (US time), with the [sample app](sample-app/app.py): a small Python app that uses PostgreSQL. Your app will differ, so load test it too.

**`standard`**, run with the smallest database (`db.t4g.micro`), one day of backups and deletion protection off:

| Test | Result | Script |
|---|---|---|
| One of two tasks killed, 20 requests/s | 0 of 3,128 requests failed. Full capacity back in 65 s | [task-kill.sh](prove/task-kill.sh) |
| Release that crashes at startup, 20 requests/s | 0 of 5,903 requests failed. Fully rolled back in 3 min 55 s | [bad-release.sh](prove/bad-release.sh) |
| Table deleted, database restored | All 180 rows recovered. App back on the restored data after 30 min, including 3 min 37 s to swap databases | [restore.sh](prove/restore.sh) |
| Traffic grows from 20 to 120 requests/s in 26 minutes | 692 of 106,717 requests refused (0.65%). Median 97 ms, measured from Mexico. 2 to 9 tasks | [scale-out.sh](prove/scale-out.sh) |
| Traffic jumps from 20 to 60 requests/s at once | 14% of requests refused for about 4 minutes, then none | [scale-out.sh](prove/scale-out.sh) |
| WAF rate limit, one address at 20 requests/s | Blocked after about 2 min 35 s | [load.js](prove/load.js) |

The first version failed the traffic jump: overloaded tasks missed their health checks, ECS kept replacing them, and the app did not recover. The defaults now scale earlier and wait longer before replacing a busy task, and the sample app refuses excess requests instead of queueing them.

**`dev`:**

| Test | Result |
|---|---|
| New environment, `terraform apply` to healthy app | 11 min 35 s, of which the database took 10 min 24 s |
| Teardown with one command | 4 min 39 s, all 50 resources |
| Deploy from GitHub Actions with WAF: signature check to passing smoke test | 11 min 33 s, 54 resources |
| WAF | Blocked script injection, path traversal and Log4j requests; allowed normal traffic and a 10 KB upload |
| Release with an image that does not exist | 0 of 632 requests failed. Rolled back in 7 min 41 s |
| Database stopped: time to the fast-burn alert | 3 min 29 s from the first failed request |
| Every task removed: time to the "no healthy task" alert | 10 min 27 s |

**`regulated`**, run with the smallest database, one day of backups, deletion protection off, and encryption inside the network recorded instead of enforced. The free plan does not offer a database that supports enforcement, so **enforcement itself has not been tested**:

| [Check](prove/controls.sh) | Result |
|---|---|
| Traffic between load balancer and tasks | All 822 recorded flows encrypted by AWS hardware |
| Traffic between tasks and database | TLS only. This small database class has no hardware encryption; the default class does |
| Unencrypted connections | Database refuses them, HTTP only redirects to HTTPS, TLS 1.1 is refused |
| Encryption at rest | Database, password and all five log groups use the environment's own key |
| Records | Requests, database logins, database structure changes, blocked attacks and AWS account activity all arrived. Ordinary queries did not, as intended |

**Monthly cost before traffic**, from AWS list prices in us-east-2 and the real Terraform plan ([cost.py](prove/cost.py)):

| | `dev` | `standard` | `regulated` |
|---|---|---|---|
| App tasks | $9.01 | $36.04 | $36.04 |
| Database | $13.98 | $52.05 | $250.61 |
| Load balancer and public IP addresses | $27.38 | $31.03 | $31.03 |
| NAT gateways | none | $65.70 | $65.70 |
| Firewall | none | $9.00 | $9.00 |
| Encryption inside the network, and its key | none | none | $110.50 |
| Monitoring | $0.10 | $18.60 | $18.60 |
| Database password | $0.40 | $0.40 | $0.40 |
| **Total** | **about $51** | **about $213** | **about $522** |

These use each profile's default database: `db.t4g.micro`, `db.t4g.small` and `db.m7g.large`. Requests, data transfer, logs and extra tasks under load cost more. These are estimates, not a bill.

## Compliance

This project implements technical controls that can **support** a HIPAA program. [What it covers, and what it leaves to you](docs/hipaa.md). It does not make an app or a company HIPAA compliant. That also takes policies, risk analysis, training, and agreements such as a BAA with AWS.

## Out of scope

Windows workloads, GPUs, multi-region and Kubernetes.

## Who builds this

Built by Gerardo Monterroza, founder of [RootIn Security](https://rootin-security.com/): SRE and DevOps consulting with security at the foundation.

**Need this in your AWS account?** [Book a 30-minute consultation](https://rootin-security.com/#contact).
