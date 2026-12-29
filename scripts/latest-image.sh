#!/usr/bin/env bash
# Prints the newest pushed image of an app, pinned by digest. Skips signatures.
# Usage: latest-image.sh [app]
set -euo pipefail
app=${1:-sample-app}

# shellcheck disable=SC2016  # Backticks are JMESPath literals.
read -r registry digest < <(aws ecr describe-images --repository-name "$app" --output text --query '
  sort_by(imageDetails[?imageTags && !starts_with(imageTags[0], `sha256-`)], &imagePushedAt)[-1].[registryId, imageDigest]')

if [[ $digest != sha256:* ]]; then
  echo "No image found. Run the Image workflow first." >&2
  exit 1
fi
echo "$registry.dkr.ecr.$AWS_REGION.amazonaws.com/$app@$digest"
