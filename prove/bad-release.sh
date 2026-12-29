#!/usr/bin/env bash
# A release that crashes at startup goes out under load. Is it stopped, and do users notice?
# Usage: bad-release.sh [requests/s]
source "$(dirname "$0")/common.sh"
rate=${1:-20}
out=$(mktemp)
spec=$(mktemp)

good=$(service taskDefinition)
aws ecs describe-task-definition --task-definition "$good" --query taskDefinition --output json | python3 -c '
import json, sys
spec = json.load(sys.stdin)
for key in ("taskDefinitionArn", "revision", "status", "requiresAttributes", "compatibilities", "registeredAt", "registeredBy", "deregisteredAt"):
    spec.pop(key, None)
spec["containerDefinitions"][0]["command"] = ["python", "-c", "raise SystemExit(\"broken on purpose\")"]
json.dump(spec, sys.stdout)' >"$spec"
bad=$(aws ecs register-task-definition --cli-input-json "$(cat "$spec")" --query taskDefinition.taskDefinitionArn --output text)

log "start: ${good##*/} is live, ${rate}/s"
load "$rate:15m" "$out" &
load_pid=$!
sleep 30

released=$(date +%s)
log "releasing ${bad##*/}, which crashes at startup"
aws ecs update-service --cluster "$NAME" --service "$NAME" --task-definition "$bad" --query service.status --output text >/dev/null
until [[ $(service "deployments[?taskDefinition=='$bad'] | [0].rolloutState") == FAILED ]]; do
  sleep 3
  (($(since "$released") < 840)) || { log "not rolled back in 14 minutes"; break; }
done
log "ECS gave up on the release after $(since "$released")s"
until [[ $(service taskDefinition) == "$good" && $(service 'deployments[0].rolloutState') == COMPLETED ]]; do sleep 3; done
log "${good##*/} is the only version again after $(since "$released")s"

sleep 30
stop_load
aws ecs deregister-task-definition --task-definition "$bad" --query taskDefinition.status --output text >/dev/null
wait "$load_pid" || true
report "$out"
grep FAILED "$out" | sed -n "1p;\$p" || true
