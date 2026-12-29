#!/usr/bin/env bash
# One task dies under load. Do users see errors, and how long until capacity is back?
# Usage: task-kill.sh [requests/s]
source "$(dirname "$0")/common.sh"
rate=${1:-20}
out=$(mktemp)

want=$(healthy)
log "start: $want healthy tasks, ${rate}/s"
load "$rate:6m" "$out" &
load_pid=$!
sleep 60

victim=$(running_tasks | awk '{print $1; exit}')
killed=$(date +%s)
log "stopping task ${victim##*/}"
aws ecs stop-task --cluster "$NAME" --task "$victim" --reason "prove/task-kill.sh" --query task.lastStatus --output text >/dev/null

until [[ $(running_tasks) != *"$victim"* ]]; do sleep 2; done
until (($(healthy) < want)); do sleep 2; (($(since "$killed") < 60)) || break; done
until (($(healthy) >= want)); do sleep 2; done
log "back to $want healthy tasks $(since "$killed")s after the kill"

sleep 30
stop_load
wait "$load_pid" || true
report "$out"
grep FAILED "$out" | sed -n "1p;\$p" || true
