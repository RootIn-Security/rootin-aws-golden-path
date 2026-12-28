# RootIn AWS Golden Path

**Bring a Dockerfile. Get a secure, autoscaling AWS environment, with the evidence to back it up.**

Terraform modules and CI/CD workflows for small teams that handle sensitive data and don't have a platform team.

> **Status: in development.** The `dev` profile has been deployed to AWS and tested. `standard` has only been tested against a mocked AWS. Results are published only once measured.

## What you get

**Built**

- **Runtime:** ECS Fargate with autoscaling, and rollback when a release never becomes healthy
- **Data:** encrypted PostgreSQL with backups, reachable only from the app
- **Security:** a database password that never enters Terraform state, HTTPS, read-only containers, an app role that starts with no permissions
- **Edge protection:** AWS WAF with managed rules and a per-IP rate limit, on by default in `standard`
- **Delivery:** GitHub Actions with no stored AWS keys; images scanned, signed and deployed by digest
- **Reliability:** SLOs, burn-rate alerts, a dashboard and [runbooks](docs/runbooks/README.md), on by default in `standard`
- **Cost control:** a budget alarm, and a `dev` profile without NAT gateways

**Planned**

- **Reliability:** a tested restore, load tests and failure tests
- **Security:** load balancer access logs and the `regulated` profile

## How it works

You describe the app in one file:

```hcl
module "app" {
  source = "./modules/app"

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

```mermaid
flowchart LR
  user([Users]) --> alb[Load balancer<br>public subnets]
  alb --> tasks[ECS Fargate tasks<br>private subnets]
  tasks --> db[(PostgreSQL<br>isolated subnets)]
  tasks --> nat[NAT gateway per AZ] --> internet([Internet])
  secrets[Secrets Manager] -. password .-> tasks
```

The diagram shows `standard`. In `dev`, tasks run in public subnets without NAT gateways, and still accept traffic only from the load balancer.

## Profiles

| Profile | Design | Use it for |
|---|---|---|
| `dev` | One Fargate Spot task, single-AZ database, no NAT gateway | Demos and testing, never real user data |
| `standard` | Multi-AZ app and database, on-demand baseline plus Spot | Most production apps |
| `regulated` (planned) | `standard`, on-demand only, with stricter logging, retention and access controls | Apps under HIPAA or similar rules |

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

   On Windows, `docker login` can fail with `The stub received bad data`: the ECR token is too long for Windows Credential Manager. Run the login and push from WSL instead.

3. **Deploy.** In `examples/sample-app`, copy `backend.hcl.example` to `backend.hcl` and `terraform.tfvars.example` to `terraform.tfvars`, fill them in, then:

   ```
   terraform -chdir=examples/sample-app init "-backend-config=backend.hcl"
   terraform -chdir=examples/sample-app apply
   ```

4. **Tear down.** One command removes the `dev` environment:

   ```
   terraform -chdir=examples/sample-app destroy
   ```

   `standard` blocks this on purpose: set `overrides = { deletion_protection = false }` on the module and apply first. The bootstrap stack stays.

Run the tests, which need no AWS account, with `terraform init -backend=false` and `terraform test` in any folder under `modules/`.

## Pipeline

| Workflow | Runs on | What it does |
|---|---|---|
| [Check](.github/workflows/check.yml) | Every pull request and `main` | Tests the Terraform, app and policies; scans configuration and image; comments the `dev` plan on the pull request |
| [Image](.github/workflows/image.yml) | `main`, when the app changes | Builds, scans, pushes and signs the image |
| [Deploy dev](.github/workflows/deploy.yml) | By hand | Verifies the signature, checks the plan against policy, deploys, tests the URL; can also destroy |

How access is limited:

- **No AWS keys in GitHub.** Each job gets credentials that last up to an hour, tied to this repository's permanent ID.
- **Pull requests are read-only.** They can plan, and read the `dev` database password because Terraform needs it to plan. Forks get no access.
- **Only `main` can deploy.** Roles it creates are capped by a permissions boundary, so the pipeline cannot create an administrator.
- **The image job can only push images,** and gets that access after the build and scan.
- **Actions are pinned to commits, and tools to checksums.**

[Policy rules](policy/terraform.rego) stop a plan that would expose or delete a database, open a port other than 80 or 443, create an uncapped role, or deploy an image by tag.

To connect your own repository, add this to `bootstrap/terraform.tfvars` and apply. `gh api repos/<owner>/<name> --jq '.owner.id, .id'` prints both IDs.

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

- Alerts ignore windows with fewer than 5 bad requests, so apps with very little traffic may not page on errors.
- The "no healthy task" alert takes about 10 minutes. With enough traffic, the fast-burn alert covers the same outage sooner.
- The scan fails only on vulnerabilities that have a fix. Unfixed ones are not reported as failures.
- Signatures are recorded in the public Sigstore log, with the repository and workflow name.
- Anyone who can push to `main` can deploy. Protect the branch.
- The app connects as the database's main user. Create a narrower user before production.
- Without a domain, `dev` serves plain HTTP.
- The budget alarm sends email. It does not stop resources, and AWS billing data lags by hours.

## Evidence

| Test | Result |
|---|---|
| New `dev` environment, `terraform apply` to healthy app | 11 min 35 s, of which the database took 10 min 24 s (one run, us-east-2, 2026-12-28) |
| Teardown of `dev` with one command | 4 min 39 s, all 50 resources (one run, us-east-2, 2026-12-28) |
| Deploy from GitHub Actions with WAF: signature check to passing smoke test | 11 min 33 s, 54 resources (one run, us-east-2, 2026-12-28) |
| WAF on the live app | Blocked script injection, path traversal and Log4j requests; allowed normal traffic and a 10 KB upload |
| Scale-out under load | Not measured yet |
| Task killed under load: failed requests | Not measured yet |
| Bad release (image that does not exist): time to roll back | 7 min 41 s, with 0 of 632 requests failed (one run, `dev`, us-east-2, 2026-12-28) |
| Database stopped: time to the fast-burn alert | 3 min 29 s from the first failed request (one run, `dev`, light traffic, us-east-2, 2026-12-28) |
| Every task removed: time to the "no healthy task" alert | 10 min 27 s (one run, `dev`, us-east-2, 2026-12-28) |
| Database restore: time and data loss | Not measured yet |
| Monthly cost per profile | `dev`: about $50 running all month, estimated from us-east-2 list prices. `standard`: not measured yet |

Each result will link to the script that produced it.

## Compliance

This project implements technical controls that can **support** a HIPAA program. It does not make an app or a company HIPAA compliant. That also takes policies, risk analysis, training, and agreements such as a BAA with AWS.

## Out of scope

Windows workloads, GPUs, multi-region and Kubernetes.

## Who builds this

Built by Gerardo Monterroza, founder of [RootIn Security](https://rootin-security.com/): SRE and DevOps consulting with security at the foundation.

**Need this in your AWS account?** [Book a 30-minute consultation](https://rootin-security.com/#contact).
