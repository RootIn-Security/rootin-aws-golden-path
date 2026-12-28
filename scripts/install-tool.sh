#!/usr/bin/env bash
# Installs a pinned tool on a Linux CI runner and refuses it if the checksum differs.
# Usage: install-tool.sh trivy|conftest
set -euo pipefail

case "${1:-}" in
  trivy)
    url=https://github.com/aquasecurity/trivy/releases/download/v0.77.0/trivy_0.77.0_Linux-64bit.tar.gz
    sha=c9504e6ff8184b91e8e7266c84ad8538f76347f1e5488e07cb083855883cd9a6
    ;;
  conftest)
    url=https://github.com/open-policy-agent/conftest/releases/download/v0.71.1/conftest_0.71.1_Linux_x86_64.tar.gz
    sha=c3f6b2a753bd56e377a1e51a95ae3e057f926f2e9139f7d5b5dfbbaf810f7985
    ;;
  *)
    echo "usage: $0 trivy|conftest" >&2
    exit 2
    ;;
esac

dir=$(mktemp -d)
curl -sSfL --retry 3 -o "$dir/tool.tar.gz" "$url"
echo "$sha  $dir/tool.tar.gz" | sha256sum --check --quiet
tar -xzf "$dir/tool.tar.gz" -C "$dir" "$1"
sudo install "$dir/$1" "/usr/local/bin/$1"
"$1" --version
