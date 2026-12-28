# Runbooks

Each alert email links to one of these:

| Alert | What users see | Runbook |
|---|---|---|
| `…-availability-fast-burn` | Many errors right now | [Database down](database-down.md) |
| `…-availability-slow-burn` | A steady trickle of errors | [Database down](database-down.md) |
| `…-latency-fast-burn`, `…-latency-slow-burn` | Slow pages | [High latency](high-latency.md) |
| `…-no-healthy-tasks` | Nothing works | [Failed deploy](failed-deploy.md) |
| "a release failed" | Usually nothing; the old version keeps running | [Failed deploy](failed-deploy.md) |
| RDS notification | Depends on the event | [Database down](database-down.md) |

`…-no-healthy-tasks` can arrive as `INSUFFICIENT_DATA` instead of `ALARM`. It means the same: no task is left to report.

**Fast** means act now: at this rate the month's error budget is gone in about two days. **Slow** means act today: it is gone in about five.

The commands use Bash. Set these first:

```bash
export AWS_REGION=us-east-1   # your region
NAME=sample-app-dev           # <app>-<profile>
```

## During an incident

1. **Say you have it,** so two people do not work against each other.
2. **Stop the harm before finding the cause.** Going back to the last good release is usually faster than fixing forward.
3. **Write down what you change and when.** You will need it for the review.

## Afterwards

Within two days, write down what happened, how long users were affected, why the alert did or did not catch it, and one or two changes that would prevent it. Describe systems, not people's mistakes.
