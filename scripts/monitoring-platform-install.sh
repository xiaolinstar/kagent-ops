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
CHART_VERSION="$(ruby -ryaml -e 'puts YAML.load_file(ARGV[0]).fetch("version")' "${ROOT}/kagent-config/monitoring/chart.yaml")"
RELEASE="monitoring"
NS="monitoring"

cd "$ROOT"
# Reject environment-specific profiles before any monitoring changes.
check_profile_context() {
  ruby -ryaml -e 'expected=YAML.load_file(ARGV[0])["monitoring_context"]; abort "Business profile requires context #{expected}" if expected && expected != ARGV[1]' "$1" "$CONTEXT"
}
[[ -z "${MONITORING_BUSINESS_PROFILE:-}" ]] || check_profile_context "$MONITORING_BUSINESS_PROFILE"
kubectl --context "${CONTEXT}" get ns "${NS}" >/dev/null 2>&1 || \
  kubectl --context "${CONTEXT}" create namespace "${NS}"
if [[ -n "${MONITORING_CHART:-}" ]]; then
  [[ -f "$MONITORING_CHART" ]] || { echo "MONITORING_CHART does not exist" >&2; exit 1; }
  chart_ref="$MONITORING_CHART"
  helm show chart "$chart_ref" | ruby -ryaml -e 'x=YAML.load(STDIN.read); abort "Monitoring Chart metadata mismatch" unless x["name"]=="kube-prometheus-stack" && x["version"]==ARGV[0]' "$CHART_VERSION"
else
  source scripts/lib/chart.sh
  chart_ref="$(select_chart kube-prometheus-stack "$CHART_VERSION" unused)"
  if [[ "$chart_ref" == unused/* ]]; then
    repository="$(ruby -ryaml -e 'puts YAML.load_file(ARGV[0]).fetch("repository")' kagent-config/monitoring/chart.yaml)"
    helm repo add prometheus-community "$repository" --force-update
    helm repo update prometheus-community
    chart_ref=prometheus-community/kube-prometheus-stack
  fi
fi
helm_version_args=(--version "$CHART_VERSION")
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
# Local development defaults to admin/admin; preserve credentials on later upgrades.
if ! kubectl --context "$CONTEXT" -n monitoring get secret kagent-grafana-admin >/dev/null 2>&1; then
  umask 077
  printf admin > "$work/admin-user"
  if [[ "$CONTEXT" == kind-kagent ]]; then
    printf admin > "$work/admin-password"
  else
    ruby -rsecurerandom -e 'print SecureRandom.hex(24)' > "$work/admin-password"
  fi
  kubectl --context "$CONTEXT" -n monitoring create secret generic kagent-grafana-admin \
    --from-file="admin-user=$work/admin-user" --from-file="admin-password=$work/admin-password"
fi
kubectl --context "$CONTEXT" apply -f kagent-config/monitoring/grafana-pvc.yaml
business_values=()
profile="${MONITORING_BUSINESS_PROFILE:-}"
if [[ -z "$profile" ]]; then
  if kubectl --context "$CONTEXT" -n monitoring get configmap kagent-business-profile --ignore-not-found -o json > "$work/profile.json"; then
    ruby -rjson -e 'text=File.read(ARGV[0]); x=text.empty? ? {} : JSON.parse(text); print x.fetch("data").fetch("profile.yaml") unless x.empty?' "$work/profile.json" > "$work/profile.yaml"
    [[ ! -s "$work/profile.yaml" ]] || profile="$work/profile.yaml"
  else
    echo 'Failed to read existing business monitoring profile' >&2
    exit 1
  fi
fi
if [[ -n "$profile" ]]; then
  check_profile_context "$profile"
  ruby scripts/render-business-monitoring.rb "$profile" "$work/business"
  business_values=(-f "$work/business/values.yaml")
fi

# Clear Kubernetes' defaulted rollingUpdate fields before switching an existing
# Deployment to Recreate; Helm 4 server-side apply otherwise preserves them.
if [[ "$(ruby -ryaml -e 'puts YAML.load_file(ARGV[0]).dig("grafana","deploymentStrategy","type")' "$VALUES")" == Recreate ]] \
  && kubectl --context "$CONTEXT" -n "$NS" get deployment monitoring-grafana >/dev/null 2>&1; then
  kubectl --context "$CONTEXT" -n "$NS" patch deployment monitoring-grafana --type=merge \
    -p '{"spec":{"strategy":{"type":"Recreate","rollingUpdate":null}}}'
fi

helm upgrade --install "${RELEASE}" "${chart_ref}" \
  "${helm_version_args[@]}" \
  --kube-context "${CONTEXT}" \
  -n "${NS}" \
  -f "${VALUES}" ${business_values[@]+"${business_values[@]}"} \
  --wait --timeout 15m

kubectl --context "${CONTEXT}" wait --for=condition=Established crd/servicemonitors.monitoring.coreos.com crd/prometheusrules.monitoring.coreos.com --timeout=120s

kubectl --context "${CONTEXT}" apply -f "${RULES}"

if [[ -n "$profile" ]]; then
  kubectl --context "$CONTEXT" apply -f "$work/business/resources.yaml"
  kubectl --context "$CONTEXT" -n monitoring rollout status deployment/business-blackbox --timeout=180s
  kubectl --context "$CONTEXT" -n monitoring create configmap kagent-business-profile \
    --from-file="profile.yaml=$profile" --dry-run=client -o yaml | kubectl --context "$CONTEXT" apply -f -
fi

echo "OK: platform monitoring on context=${CONTEXT} ns=${NS}"
