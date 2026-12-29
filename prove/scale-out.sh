#!/usr/bin/env bash
# How fast does the app add capacity when traffic grows, and does anyone notice?
# Usage: scale-out.sh [rate:duration,...], in requests per second. The first step is the normal load.
source "$(dirname "$0")/common.sh"
stages=${1:-20:2m,60:8m}
out=$(mktemp)

last=$(healthy)
log "start: $last healthy tasks, $stages"
start=$(date +%s)
load "$stages" "$out" &
load_pid=$!

while kill -0 "$load_pid" 2>/dev/null; do
  now=$(healthy)
  if [[ $now != "$last" ]]; then
    log "$(since "$start")s: $last -> $now healthy tasks"
    last=$now
  fi
  sleep 5
done
wait "$load_pid" || true
report "$out"
echo "failures by minute and status:"
{ grep FAILED "$out" || true; } | sed -E 's/.*T([0-9]+:[0-9]+):.* (status=[0-9]+).*/\1 \2/' | sort | uniq -c
echo "scaling decisions:"
aws application-autoscaling describe-scaling-activities --service-namespace ecs --resource-id "service/$NAME/$NAME" \
  --query 'ScalingActivities[:8].[StartTime,Description]' --output text
