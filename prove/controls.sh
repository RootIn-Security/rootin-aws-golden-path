#!/usr/bin/env bash
# Are the controls in docs/hipaa.md really working? Looks at the running environment, not at Terraform.
# Sends a few harmless requests and creates one temporary table. Run it 15 minutes after traffic starts,
# because logs arrive late.
# Usage: controls.sh
source "$(dirname "$0")/common.sh"
failed=0

check() { # NAME EXPECTED ACTUAL
  if [[ $3 == "$2" ]]; then echo "ok    $1"; else echo "FAIL  $1: expected $2, got $3" && failed=1; fi
}
some() { # NAME COUNT
  if [[ $2 =~ ^[0-9]+$ ]] && (($2 > 0)); then echo "ok    $1 ($2 found)"; else echo "FAIL  $1: none found" && failed=1; fi
}
db() { aws rds describe-db-instances --db-instance-identifier "$NAME" --query "DBInstances[0].$1" --output text; }
log_group() { aws logs describe-log-groups --log-group-name-prefix "$1" --query 'logGroups[0].logGroupName' --output text; }
count_logs() { # GROUP FILTER
  aws logs filter-log-events --log-group-name "$1" --filter-pattern "$2" --start-time $((($(date +%s) - 7200) * 1000)) \
    --query 'length(events)' --output text | awk '{ n += $1 } END { print n + 0 }'
}

key=$(aws kms describe-key --key-id "alias/$NAME" --query KeyMetadata.Arn --output text)
host=${URL#https://}

echo "In transit"
check "HTTP only redirects to HTTPS" 301 "$(curl -s -o /dev/null -m 10 -w '%{http_code}' "http://$host/")"
# Means nothing if your own curl refuses TLS 1.1. Test it on https://tls-v1-1.badssl.com:1011 first.
check "TLS 1.1 is refused" 000 "$(curl -s -o /dev/null -m 10 --tls-max 1.1 -w '%{http_code}' "$URL/" || true)"
check "TLS 1.2 is accepted" 200 "$(curl -s -o /dev/null -m 10 --tlsv1.2 --tls-max 1.2 -w '%{http_code}' "$URL/healthz")"

# Only the app's tasks can reach the database, so ask from one.
network=$(aws ecs describe-services --cluster "$NAME" --services "$NAME" --query 'services[0].networkConfiguration' --output json)
overrides=$(python3 -c '
import json
code = """
import os, psycopg, app
try:
    psycopg.connect(host=os.environ["DB_HOST"], dbname=os.environ["DB_NAME"], user=os.environ["DB_USER"], password=os.environ["DB_PASSWORD"], sslmode="disable", connect_timeout=5)
    print("PLAINTEXT accepted", flush=True)
except psycopg.OperationalError as e:
    print("PLAINTEXT", "refused" if "no encryption" in str(e) else e, flush=True)
with app.get_pool().connection() as c:
    c.execute("CREATE TABLE prove_controls (id int)")
    c.execute("DROP TABLE prove_controls")
"""
print(json.dumps({"containerOverrides": [{"name": "app", "command": ["python", "-c", code]}]}))')
task=$(aws ecs run-task --cluster "$NAME" --task-definition "$(service taskDefinition)" --capacity-provider-strategy capacityProvider=FARGATE \
  --network-configuration "$network" --overrides "$overrides" --query 'tasks[0].taskArn' --output text)
aws ecs wait tasks-stopped --cluster "$NAME" --tasks "$task"
sleep 10
check "Database refuses unencrypted connections" "PLAINTEXT refused" \
  "$(aws logs get-log-events --log-group-name "$(log_group "/ecs/$NAME/")" --log-stream-name "app/app/${task##*/}" --query 'events[0].message' --output text)"

# Flow log fields: 5 destination address, 6 source port, 7 destination port, 15 encryption (0 none, 1 hardware, 2 TLS to AWS, 3 both).
# Port 5432 fails on t-class databases, which have no hardware encryption. They still use TLS.
flow=$(log_group "/vpc/$NAME/flow-")
port=$(aws elbv2 describe-target-groups --target-group-arns "$TARGET_GROUP" --query 'TargetGroups[0].Port' --output text)
for p in "$port" 5432; do
  statuses=$(aws logs filter-log-events --log-group-name "$flow" --start-time $((($(date +%s) - 1200) * 1000)) \
    --filter-pattern "[v, account, eni, src=\"10.*\", dst=\"10.*\", sport, dport=$p, proto, packets, bytes, start, end, action=ACCEPT, status, enc]" \
    --query 'events[].message' --output text | tr '\t' '\n' | awk 'NF { print $NF }' | sort | uniq -c | awk '{ printf "%s%s flows with status %s", (NR > 1 ? ", " : ""), $1, $2 }')
  if [[ -n $statuses && ! $statuses =~ status\ [0-] ]]; then echo "ok    Traffic to port $p is encrypted ($statuses)"; else echo "FAIL  Traffic to port $p: ${statuses:-no flows found}" && failed=1; fi
done

echo "At rest"
check "Database uses our key" "$key" "$(db KmsKeyId)"
check "Password uses our key" "$key" "$(aws secretsmanager list-secrets --filters "Key=name,Values=$NAME/" --query 'SecretList[0].KmsKeyId' --output text)"
check "Our key rotates" True "$(aws kms get-key-rotation-status --key-id "$key" --query KeyRotationEnabled --output text)"
for prefix in "/ecs/$NAME/" "/vpc/$NAME/" "/aws/rds/instance/$NAME/" "aws-waf-logs-$NAME" "/aws/ecs/containerinsights/$NAME/"; do
  check "Log group $prefix: our key, six years" "$key 2192" \
    "$(aws logs describe-log-groups --log-group-name-prefix "$prefix" --query 'logGroups[0].[kmsKeyId,retentionInDays]' --output text | tr '\t' ' ')"
done

echo "Access"
check "Database is not public" False "$(db PubliclyAccessible)"
check "Database has a standby" True "$(db MultiAZ)"
# shellcheck disable=SC2046  # One argument per task.
check "No task runs on Spot" 0 "$(aws ecs describe-tasks --cluster "$NAME" --tasks $(running_tasks) --query "length(tasks[?capacityProviderName!='FARGATE'])" --output text)"

echo "Records"
bucket=$(aws elbv2 describe-load-balancer-attributes --load-balancer-arn "$(aws elbv2 describe-load-balancers --names "$NAME" --query 'LoadBalancers[0].LoadBalancerArn' --output text)" \
  --query "Attributes[?Key=='access_logs.s3.bucket'].Value" --output text)
some "Request logs in S3" "$(aws s3api list-objects-v2 --bucket "$bucket" --prefix AWSLogs/ --query "length(Contents[?ends_with(Key, '.gz')])" --output text)"
rds=$(log_group "/aws/rds/instance/$NAME/")
some "Database logins" "$(count_logs "$rds" '"connection authorized"')"
some "Database structure changes" "$(count_logs "$rds" '"CREATE TABLE prove_controls"')"
check "No ordinary queries in the logs" 0 "$(count_logs "$rds" '"SELECT now()"')"
curl -s -o /dev/null -m 10 "$URL/?q=%3Cscript%3Ealert(1)%3C/script%3E" || true
sleep 60
some "Blocked attacks" "$(count_logs "aws-waf-logs-$NAME" '{ $.action = "BLOCK" }')"
some "Account activity trail is recording" "$(aws cloudtrail describe-trails --query 'length(trailList[?LogFileValidationEnabled])' --output text)"

exit $failed
