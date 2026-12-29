# We broke our own AWS platform on purpose. Here is what happened.

**Golden Path is RootIn Security's own reference project: a ready-made AWS environment for any app in a container.** It is not client work. We built it, attacked its weak points on real AWS, and published the results, including the test it failed.

## The problem

A small healthtech or SaaS team often has a good product and nobody whose job is infrastructure. The app runs, but some questions have no tested answer:

- If a server dies at 2 a.m., do users notice?
- If a release is broken, who rolls it back, and how fast?
- If someone deletes a table, does the backup really restore?
- When a customer asks about HIPAA, what can we show them?

## What we built

You describe an app in one short file and choose a profile. Terraform builds the rest.

![Architecture: GitHub Actions deploys to AWS, where users reach app containers in two zones through a firewall and load balancer, backed by a PostgreSQL database with a standby.](architecture.svg)

| Profile | For | Estimated cost per month, before traffic |
|---|---|---|
| `dev` | Demos and testing | $51 |
| `standard` | Most production apps | $213 |
| `regulated` | Apps under HIPAA or similar rules | $522 |

Three decisions shaped it:

- **No stored keys.** GitHub gets AWS access that expires within an hour. The database password never appears in Terraform's files.
- **The safe path is the easy one.** A plan that would delete a database or open the wrong port fails before it reaches AWS.
- **Every claim needs a test.** If we did not measure it, the README says so.

## What happened when we broke it

One run of each, on `standard` with the smallest database, using a small sample app:

| We did this | Result |
|---|---|
| Killed one of two servers under traffic | **0 of 3,128 requests failed.** Full capacity back in 65 seconds |
| Released a version that crashes at startup | **0 of 5,903 requests failed.** Rolled back on its own in under 4 minutes |
| Deleted a database table | **All 180 rows recovered.** App back on its data in 30 minutes |
| Grew traffic sixfold in 26 minutes | 0.65% of 106,717 requests refused, while it grew from 2 to 9 servers |

## The test it failed

Then we tripled traffic at once, and the first version went down.

The servers were busy, not broken. But they answered health checks too slowly, so AWS replaced them. That left fewer servers for the same traffic, which made the rest slower, so AWS replaced those too. Eight minutes later, when the test ended, it was still failing.

We changed three things:

1. The platform waits longer before it replaces a busy server.
2. It adds capacity earlier.
3. The sample app refuses extra requests quickly instead of queueing them all.

In the same test, the new version stayed up. It refused 14% of requests for about four minutes, then none. That is not perfect, and we publish it: a sudden jump still needs extra capacity in advance.

A design review would probably have missed this. A load test found it in ten minutes.

## Support for HIPAA

The `regulated` profile adds your own encryption key, database audit logs, six years of logs and 35 days of backups. [A table](hipaa.md) maps each control to the HIPAA safeguard it supports, and says what is left to you.

We checked 22 controls on a running environment. 21 passed. The other needs a larger database than our test account allows, so encryption *enforced* between AWS services is built but not yet tested.

It supports a HIPAA program. It does not make a company compliant: that also takes risk analysis, policies, training and contracts.

## What this means for your team

You can start from a platform that has already been broken and fixed, in your own AWS account, with code you keep. Your app will behave differently from our sample, so the same tests run against yours.

**Want to know what would happen if your servers died tonight?** [Book a 30-minute consultation](https://rootin-security.com/#contact).
