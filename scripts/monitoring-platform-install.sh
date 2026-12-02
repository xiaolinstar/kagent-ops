#!/usr/bin/env bash
# Install/upgrade slim kube-prometheus-stack for kagent platform observability.
set -euo pipefail

CONTEXT="${1:-}"
if [[ -z "${CONTEXT}" ]]; then
  echo "usage: $0 <kubectl-context>" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VALUES="${ROOT}/kagent-config/monitoring/values-kagent-platform.yaml"
RULES="${ROOT}/kagent-config/monitoring/prometheus-rules/kagent-platform-pod-health.yaml"
# Prefer a local chart tarball when GitHub Releases is slow/unreachable.
# Example: MONITORING_CHART=~/.cache/helm/repository/kube-prometheus-stack-91.5.0.tgz
CHART_VERSION="${MONITORING_CHART_VERSION:-51.2.0}"
RELEASE="monitoring"
NS="monitoring"

kubectl --context "${CONTEXT}" get ns "${NS}" >/dev/null 2>&1 || \
  kubectl --context "${CONTEXT}" create namespace "${NS}"

chart_ref="prometheus-community/kube-prometheus-stack"
helm_version_args=(--version "${CHART_VERSION}")
if [[ -n "${MONITORING_CHART:-}" && -f "${MONITORING_CHART}" ]]; then
  chart_ref="${MONITORING_CHART}"
  helm_version_args=()
  echo "using local chart: ${MONITORING_CHART}"
else
  # Avoid inherited broken local proxies (e.g. 127.0.0.1:7890 down).
  unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY || true
  helm repo add prometheus-community https://prometheus-community.github.io/helm-charts 2>/dev/null || true
  helm repo update prometheus-community || true
fi

helm upgrade --install "${RELEASE}" "${chart_ref}" \
  "${helm_version_args[@]}" \
  --kube-context "${CONTEXT}" \
  -n "${NS}" \
  -f "${VALUES}" \
  --wait --timeout 15m

kubectl --context "${CONTEXT}" apply -f "${RULES}"

echo "OK: platform monitoring on context=${CONTEXT} ns=${NS}"