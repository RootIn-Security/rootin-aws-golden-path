# HIPAA safeguards and the `regulated` profile

Which parts of the HIPAA Security Rule the `regulated` profile supports, where to find each control, and what is left for you.

**This is not legal advice, and using this profile does not make anyone HIPAA compliant.** Most of the rule is about people and process: risk analysis, policies, training and contracts. Infrastructure can only support it.

Based on [45 CFR Part 164, Subpart C](https://www.ecfr.gov/current/title-45/subtitle-A/subchapter-C/part-164/subpart-C), as in force on December 23, 2026. HHS [proposed a stricter version](https://www.federalregister.gov/documents/2025/01/06/2024-30983/hipaa-security-rule-to-strengthen-the-cybersecurity-of-electronic-protected-health-information) in January 2025, which would make encryption mandatory, among other changes. It was not final when this was written, so check before you rely on this page.

*Required* and *addressable* are the rule's own terms. Addressable does not mean optional: you implement it, or document why not and what you do instead.

## Before any patient data

1. **Accept the AWS Business Associate Addendum** for the account, in AWS Artifact. Without it, patient data may not go on AWS at all.
2. **Do a risk analysis.** It decides whether these defaults are enough for you.
3. **Turn on the account's audit trail:** set `audit_trail = true` in the bootstrap stack, unless the account already has a trail.
4. **Keep patient data out of URLs, log messages and alerts.** Access logs record full URLs.

Every AWS service these modules use for patient data is on AWS's [HIPAA eligible list](https://aws.amazon.com/compliance/hipaa-eligible-services-reference/).

## Technical safeguards (§ 164.312)

| Safeguard | What the profile does | What is left for you |
|---|---|---|
| **Access control** (a)(1) | The database accepts connections only from the app's tasks. The app's role starts with no permissions, and every role has a permissions boundary. [`main.tf`](../modules/app/main.tf), [`iam.tf`](../modules/service/iam.tf) | Sign-in and permissions inside the app. A database user with fewer rights than the main one |
| **Unique user identification** (a)(2)(i), required | GitHub gets its own short-lived AWS credentials. No shared keys. [`github.tf`](../bootstrap/github.tf) | One account per person, in the app and in AWS |
| **Emergency access** (a)(2)(ii), required | Runbooks for a failed release, a lost database and slow responses. [`runbooks`](runbooks/README.md) | Who may use them, and how they get access in an emergency |
| **Automatic logoff** (a)(2)(iii), addressable | Nothing | Session timeouts in the app |
| **Encryption at rest** (a)(2)(iv), addressable | Database, backups, password and CloudWatch logs use a key you control, rotated yearly. Access logs use an S3-managed key, the only kind load balancers support. [`encryption.tf`](../modules/app/encryption.tf) | Encryption of any storage you add |
| **Audit controls** (b) | Records of requests, database logins and structure changes, network traffic and blocked attacks, kept six years. AWS account activity, if you turn on the trail. [`access_logs.tf`](../modules/service/access_logs.tf), [`audit.tf`](../bootstrap/audit.tf) | **Recording which user viewed which patient.** Only the app knows that. Reviewing the logs |
| **Integrity** (c)(1), (c)(2) addressable | Images are signed and deployed by digest, and the app's filesystem is read-only. Trail files can be checked for tampering, and neither the pipeline nor an app can change them. [`deploy.yml`](../.github/workflows/deploy.yml) | Checks that records in the app were not changed improperly |
| **Authentication** (d) | The app verifies the database's certificate, in the [sample app](../sample-app/app.py) | Multi-factor sign-in for app users and AWS users. Certificate checks in your own app |
| **Transmission security** (e)(1), (e)(2) addressable | HTTPS only, TLS 1.2 or newer. The database refuses unencrypted connections. AWS encrypts traffic between the load balancer, tasks and database in hardware, and refuses resources that cannot. [`alb.tf`](../modules/service/alb.tf), [`network`](../modules/network/main.tf) | HTTPS for every outside service the app calls |

## Administrative safeguards (§ 164.308) that infrastructure can support

| Safeguard | What the profile does | What is left for you |
|---|---|---|
| **Risk management** (a)(1)(ii)(B), required | Pull requests are scanned, tested and checked against [policy](../policy/terraform.rego) before they can be deployed | The risk analysis itself, and a decision on each risk |
| **Activity review** (a)(1)(ii)(D), required | Logs, a dashboard and alerts | Someone who reviews them on a schedule, and proof that they did |
| **Malicious software** (a)(5)(ii)(B), addressable | Image scans on every change, AWS WAF, a read-only filesystem | Threat detection such as GuardDuty. Rebuilding images regularly, not only when the code changes |
| **Log-in monitoring** (a)(5)(ii)(C), addressable | Database logins are logged | Failed sign-ins in the app and in AWS, with alerts |
| **Incident response** (a)(6)(ii), required | Alerts for errors, slowness, failed releases and database events, each with a runbook | A plan for security incidents and breach notification. The alerts cover reliability, not intrusions |
| **Data backup** (a)(7)(ii)(A), required | Automatic backups for 35 days, a final snapshot, and deletion protection. [`database`](../modules/database/main.tf) | A copy in another account, so one compromised account cannot erase everything |
| **Disaster recovery** (a)(7)(ii)(B), required | Standby database in a second zone, and a [rehearsed restore](runbooks/database-down.md) | A plan for losing the whole region. Your own time and data-loss targets |
| **Testing the plan** (a)(7)(ii)(D), addressable | [Scripts](../prove/README.md) that break the app and restore the database | Running them on a schedule in a test environment |

## Not covered here

- The rest of § 164.308: security officer, workforce, training, sanctions, evaluation and contracts
- § 164.310, physical safeguards: AWS secures its data centers. Laptops and offices are yours
- § 164.314 and § 164.316: contracts, written policies, and keeping that documentation for six years
- The Privacy Rule and the Breach Notification Rule

## Choices worth knowing

- **Logs are kept six years.** The rule sets that period for documentation, not for logs. It is a cautious default, and your counsel may accept less.
- **Ordinary database queries are not logged,** because they would copy patient data into the logs.
- **Database errors are logged without the row they are about.** The error and the failed query are still logged, so send values as query parameters. Values written into the query itself, and some invalid values, still reach the logs.
- **Encryption between AWS resources costs about $110 a month** and needs a database class that supports it. With `overrides = { vpc_encryption = "monitor" }`, AWS still moves the load balancer and tasks to hardware that encrypts, but refuses nothing.
- **Overrides can weaken the profile.** The policy check fails the plan if one turns off a control it covers.
- **What was tested:** [`controls.sh`](../prove/controls.sh) checks a running environment against this table. The [results](../README.md#evidence) are from a smaller database, with encryption between AWS resources recorded but not enforced.
