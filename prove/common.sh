# shellcheck shell=bash
# Shared by the scripts in this folder. Needs the AWS CLI, Docker, curl and:
#   NAME        app and profile, such as sample-app-standard
#   URL         the app's URL
#   AWS_REGION  where it runs
set -euo pipefail
: "${NAME:?set NAME, such as sample-app-standard}" "${URL:?set URL}" "${AWS_REGION:?set AWS_REGION}"
export AWS_PAGER="" MSYS_NO_PATHCONV=1

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
K6=grafana/k6:2.4.0@sha256:d41bb79cd8de5a7ad619b53570e3712633e8bff0937010a5c6c57a4747e7a276

log() { echo "$(date -u +%H:%M:%S) $*"; }
since() { echo $(($(date +%s) - $1)); }

# load STAGES OUTPUT_FILE: runs k6 and waits. stop_load ends it early; it still prints its results.
load() {
  docker run --rm -i --name prove-load -e URL="$URL/page" -e STAGES="$1" "$K6" run --quiet --no-usage-report --log-format raw - \
    <"$here/load.js" >"$2" 2>&1
}

# Prints the results without k6's line for every failed request.
report() { grep -E ' requests, |^not sent' "$1"; }

stop_load() { docker kill --signal INT prove-load >/dev/null || true; }

service() {
  aws ecs describe-services --cluster "$NAME" --services "$NAME" --query "services[0].$1" --output text
}

healthy() {
  aws elbv2 describe-target-health --target-group-arn "$TARGET_GROUP" \
    --query "length(TargetHealthDescriptions[?TargetHealth.State=='healthy'])" --output text
}

running_tasks() {
  aws ecs list-tasks --cluster "$NAME" --service-name "$NAME" --desired-status RUNNING --query 'taskArns[]' --output text
}

TARGET_GROUP=$(service 'loadBalancers[0].targetGroupArn')
