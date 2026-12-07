#!/usr/bin/env bash
# Regression coverage for stale cache selection and corrupted matching archives.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/artifacts/helm" "$work/kagent-config" "$work/chart" "$work/ready"
printf 'apiVersion: v2\nname: kagent\nversion: 1.0.1\n' > "$work/chart/Chart.yaml"
helm package "$work/chart" --destination "$work/ready" >/dev/null
cd "$work"
source "$root/scripts/lib/chart.sh"
printf 'old cache' > artifacts/helm/kagent-1.0.0-alpha13.tgz
printf 'old checksum' > artifacts/helm/SHA256SUMS
[[ "$(select_chart kagent 1.0.1 oci://example.invalid/helm)" == oci://example.invalid/helm/kagent ]] || exit 1
echo 'PASS: stale cache falls back to requested OCI version'
cp ready/kagent-1.0.1.tgz artifacts/helm/
(cd artifacts/helm && shasum -a 256 kagent-1.0.1.tgz > SHA256SUMS)
[[ "$(select_chart kagent 1.0.1 oci://example.invalid/helm)" == artifacts/helm/kagent-1.0.1.tgz ]] || exit 1
echo 'PASS: matching cache metadata and digest verified'
printf 'corrupt' >> artifacts/helm/kagent-1.0.1.tgz
if select_chart kagent 1.0.1 oci://example.invalid/helm >/dev/null 2>&1; then
  echo 'FAIL: corrupt archive accepted' >&2
  exit 1
fi
echo 'PASS: matching corrupt cache rejected'
