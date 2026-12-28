# Server errors or database down

**You are here because** too many requests fail with a server error, or RDS reported a problem. The database is the usual cause, but check first.

The health check does not test the database on purpose: replacing healthy tasks would not fix it. So tasks can look healthy while every request fails.

## 1. App or database?

```bash
aws rds describe-db-instances --db-instance-identifier $NAME \
  --query 'DBInstances[0].[DBInstanceStatus,MultiAZ,AllocatedStorage]' --output text

LOGS=$(aws logs describe-log-groups --log-group-name-prefix "/ecs/$NAME/" --query 'logGroups[0].logGroupName' --output text)
aws logs tail "$LOGS" --since 15m

aws rds describe-events --source-type db-instance --source-identifier $NAME --duration 120 \
  --query 'Events[].[Date,Message]' --output text
```

- **Database is `available` and the logs show no database errors:** it is the app. If a release went out recently, go to [Failed deploy, step 3](failed-deploy.md#3-go-back-to-a-good-release).
- **Otherwise,** continue.

## 2. Fix it

| Status or error | Do this |
|---|---|
| `stopped` | `aws rds start-db-instance --db-instance-identifier $NAME`. Takes several minutes. |
| `rebooting`, `failing-over`, `backing-up`, `modifying` | Wait. A Multi-AZ failover usually takes one to two minutes. |
| `storage-full` | Raise `max_storage_gb` in `modules/database` and deploy. |
| `available`, `password authentication failed` | The password changed without restarting the tasks. Raise `db_password_version` by one and deploy. |
| `available`, `too many connections` | Restart the tasks: `aws ecs update-service --cluster $NAME --service $NAME --force-new-deployment`. Then lower the app's pool size or use a larger database. |
| `available`, `timeout expired` | Look at database CPU on the dashboard. If it is high, see [High latency](high-latency.md). If not, check whether security groups changed. |
| `failed`, or data is wrong or missing | Restore (step 3). |

## 3. Restore

**Not rehearsed yet.** Get a second person before you start, and never delete the damaged database first.

This creates a new database beside the old one, as it was at a chosen moment:

```bash
aws rds describe-db-instance-automated-backups --db-instance-identifier $NAME \
  --query 'DBInstanceAutomatedBackups[0].RestoreWindow'

aws rds restore-db-instance-to-point-in-time \
  --source-db-instance-identifier $NAME --target-db-instance-identifier $NAME-restored \
  --restore-time 2026-01-31T09:00:00Z \
  --db-subnet-group-name "$(aws rds describe-db-instances --db-instance-identifier $NAME --query 'DBInstances[0].DBSubnetGroup.DBSubnetGroupName' --output text)" \
  --vpc-security-group-ids "$(aws rds describe-db-instances --db-instance-identifier $NAME --query 'DBInstances[0].VpcSecurityGroups[0].VpcSecurityGroupId' --output text)" \
  --no-publicly-accessible
```

Check the restored data before pointing the app at it.

## 4. Confirm

- The app's URL answers, including a page that uses the database.
- Server errors on the dashboard are back to zero.
- The alert email says `OK`. This takes a few minutes after the fix.
