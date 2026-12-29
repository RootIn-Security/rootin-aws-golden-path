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

Rehearsed on 2026-12-28 with a small database: about 30 minutes, of which the app was down for under 4. Larger databases take longer.

Get a second person before you start, and never delete the damaged database first. Anything written after the moment you choose is only in the damaged copy.

1. **Create a new database** as it was at a chosen moment, beside the old one. If someone deleted data, choose the second before. AWS can restore up to about five minutes ago, so you may have to wait.

   ```bash
   db() { aws rds describe-db-instances --db-instance-identifier $NAME --query "DBInstances[0].$1" --output text; }
   db LatestRestorableTime

   aws rds restore-db-instance-to-point-in-time \
     --source-db-instance-identifier $NAME --target-db-instance-identifier $NAME-restored \
     --restore-time 2026-01-31T09:00:00Z \
     --db-instance-class "$(db DBInstanceClass)" --max-allocated-storage "$(db MaxAllocatedStorage)" \
     --db-subnet-group-name "$(db DBSubnetGroup.DBSubnetGroupName)" \
     --vpc-security-group-ids "$(db 'VpcSecurityGroups[0].VpcSecurityGroupId')" \
     --db-parameter-group-name "$(db 'DBParameterGroups[0].DBParameterGroupName')" \
     --enable-cloudwatch-logs-exports postgresql --copy-tags-to-snapshot --no-publicly-accessible \
     --multi-az   # Use --no-multi-az for dev.
   aws rds wait db-instance-available --db-instance-identifier $NAME-restored
   ```

2. **Check the data** before anyone uses it. Only the app's tasks can reach the database: [`prove/restore.sh`](../../prove/restore.sh) shows how to run a query from one.

3. **Swap the names.** The app keeps the same address and password. It is down while the names change.

   ```bash
   aws rds modify-db-instance --db-instance-identifier $NAME --new-db-instance-identifier $NAME-damaged --apply-immediately
   # Wait until $NAME-damaged is available, then:
   aws rds modify-db-instance --db-instance-identifier $NAME-restored --new-db-instance-identifier $NAME --apply-immediately
   ```

4. **Tell Terraform** which database is the real one now, and apply. Until then, database alerts watch the damaged copy. Read the plan first: it must not replace or destroy the database.

   ```bash
   terraform state rm 'module.app.module.database[0].aws_db_instance.this'
   terraform import 'module.app.module.database[0].aws_db_instance.this' $NAME
   terraform apply
   ```

5. **Delete the damaged database** once nothing in it is needed. It is billed until then. Its log groups, `/aws/rds/instance/$NAME-damaged` and `$NAME-restored`, stay until you delete them.

## 4. Confirm

- The app's URL answers, including a page that uses the database.
- Server errors on the dashboard are back to zero.
- The alert email says `OK`. This takes a few minutes after the fix.
