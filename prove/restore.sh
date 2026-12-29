#!/usr/bin/env bash
# Someone deletes data. How long to get it back, and how much is lost?
#
# DESTRUCTIVE: drops its own table, then replaces the live database with a restored copy.
# The damaged database is kept as NAME-damaged. Afterwards, follow step 3 of
# docs/runbooks/database-down.md to hand the restored one to Terraform.
# Usage: restore.sh --yes
source "$(dirname "$0")/common.sh"
[[ ${1:-} == --yes ]] || { echo "This replaces the live database of $NAME. Run with --yes." >&2; exit 2; }

db() { aws rds describe-db-instances --db-instance-identifier "$1" --query "DBInstances[0].$2" --output text; }
epoch() { date -u -d "$1" +%s; }
rename() {
  aws rds modify-db-instance --db-instance-identifier "$1" --new-db-instance-identifier "$2" --apply-immediately \
    --query DBInstance.DBInstanceStatus --output text >/dev/null
  until [[ $(db "$2" DBInstanceStatus 2>/dev/null) == available ]]; do sleep 5; done
}

# in_app DB_HOST PYTHON: runs code in a one-off copy of the app's task, the only thing that
# may reach the database, and prints what it logged.
in_app() {
  local network overrides task
  network=$(aws ecs describe-services --cluster "$NAME" --services "$NAME" --query 'services[0].networkConfiguration' --output json)
  overrides=$(python3 -c '
import json, sys
print(json.dumps({"containerOverrides": [{
    "name": "app",
    "environment": [{"name": "DB_HOST", "value": sys.argv[1]}],
    "command": ["python", "-c", "import app, time\nwith app.get_pool().connection() as c:\n c.autocommit = True\n" + "".join(" " + line + "\n" for line in sys.argv[2].splitlines())],
}]}))' "$1" "$2")
  task=$(aws ecs run-task --cluster "$NAME" --task-definition "$(service taskDefinition)" --capacity-provider-strategy capacityProvider=FARGATE \
    --network-configuration "$network" --overrides "$overrides" --query 'tasks[0].taskArn' --output text)
  until [[ $(aws ecs describe-tasks --cluster "$NAME" --tasks "$task" --query 'tasks[0].lastStatus' --output text) == STOPPED ]]; do sleep 5; done
  sleep 5
  aws logs get-log-events --log-group-name "$LOGS" --log-stream-name "app/app/${task##*/}" --query 'events[].message' --output text
}

LOGS=$(aws logs describe-log-groups --log-group-name-prefix "/ecs/$NAME/" --query 'logGroups[0].logGroupName' --output text)
HOST=$(db "$NAME" Endpoint.Address)

log "writing one row a second for 3 minutes, then deleting the table"
# shellcheck disable=SC2016  # $$ is PostgreSQL quoting.
result=$(in_app "$HOST" 'c.execute("DROP TABLE IF EXISTS prove_rows")
c.execute("CREATE TABLE prove_rows (at timestamptz NOT NULL)")
for _ in range(180): c.execute("INSERT INTO prove_rows VALUES (clock_timestamp())"); time.sleep(1)
print("ROWS", c.execute("SELECT count(*) FROM prove_rows").fetchone()[0], flush=True)
print("DELETED", c.execute("SELECT to_char(clock_timestamp() AT TIME ZONE $$utc$$, $$YYYY-MM-DD\"T\"HH24:MI:SS.MS\"Z\"$$)").fetchone()[0], flush=True)
c.execute("DROP TABLE prove_rows")')
echo "$result"
deleted_at=$(grep -oE 'DELETED \S+' <<<"$result" | awk '{print $2}')
rows=$(grep -oE 'ROWS [0-9]+' <<<"$result" | awk '{print $2}')
start=$(epoch "$deleted_at")
restore_to=$(date -u -d "@$start" +%FT%TZ)

latest=$(db "$NAME" LatestRestorableTime)
log "newest restorable moment is $latest"
until (($(epoch "$(db "$NAME" LatestRestorableTime)") >= start)); do sleep 10; done
log "backups reach the deletion $(since "$start")s after it; restoring to $restore_to"

flags=(--no-multi-az)
[[ $(db "$NAME" MultiAZ) != True ]] || flags=(--multi-az)
[[ $(db "$NAME" DeletionProtection) != True ]] || flags+=(--deletion-protection)
aws rds restore-db-instance-to-point-in-time \
  --source-db-instance-identifier "$NAME" --target-db-instance-identifier "$NAME-restored" --restore-time "$restore_to" \
  --db-instance-class "$(db "$NAME" DBInstanceClass)" --max-allocated-storage "$(db "$NAME" MaxAllocatedStorage)" \
  --db-subnet-group-name "$(db "$NAME" DBSubnetGroup.DBSubnetGroupName)" \
  --vpc-security-group-ids "$(db "$NAME" 'VpcSecurityGroups[0].VpcSecurityGroupId')" \
  --db-parameter-group-name "$(db "$NAME" 'DBParameterGroups[0].DBParameterGroupName')" \
  --enable-cloudwatch-logs-exports postgresql --copy-tags-to-snapshot --no-publicly-accessible "${flags[@]}" \
  --query DBInstance.DBInstanceStatus --output text
until [[ $(db "$NAME-restored" DBInstanceStatus) == available ]]; do sleep 10; done
log "restored database is available $(since "$start")s after the deletion"

check='n, last = c.execute("SELECT count(*), max(at) FROM prove_rows").fetchone()
print("FOUND", n, last.timestamp(), flush=True)'
found=$(in_app "$(db "$NAME-restored" Endpoint.Address)" "$check" | grep -oE 'FOUND .*')
log "restored database has ${found#FOUND } (rows, time of the last one); $rows were written"
awk -v t="$(date -u -d "$deleted_at" +%s.%3N)" -v last="${found##* }" 'BEGIN { printf "newest data lost: %.1f s\n", t - last }'

log "swapping names, so the app keeps the same address"
swap=$(date +%s)
rename "$NAME" "$NAME-damaged"
rename "$NAME-restored" "$NAME"
until [[ $(curl -s -o /dev/null -m 10 -w '%{http_code}' "$URL/page") == 200 ]] &&
  [[ $(in_app "$HOST" "$check") == *"$found"* ]]; do sleep 5; done
log "app is using the restored data $(since "$start")s after the deletion; the swap took $(since "$swap")s"
