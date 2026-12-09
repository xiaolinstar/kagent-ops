#!/usr/bin/env bash
# Cloud / WSL k3s install. Prefer: just cloud-install <context>
# Stages: preflight → ensure Secret → install → helm → atelet → pause → verify → crds
set -euo pipefail
cd "$(dirname "$0")/.."

context="${1:?Usage: scripts/cloud-install.sh <ecs-context>  (or: just cloud-install <context>)}"
case "$context" in kind-kagent|docker-desktop) echo "Select the dedicated ECS/k3s context." >&2; exit 1;; esac

VERSION=1.0.1

echo '==> preflight'
: "${KAGENT_CLI:?Set KAGENT_CLI to the absolute path of the verified Linux CLI}"
if [[ "$(uname -s)" != Linux ]]; then
  echo "cloud-install requires Linux (got $(uname -s))" >&2
  exit 1
fi
if [[ "$KAGENT_CLI" != /* ]]; then
  echo "KAGENT_CLI must be an absolute path (got: $KAGENT_CLI)" >&2
  exit 1
fi
if [[ ! -x "$KAGENT_CLI" ]]; then
  echo "KAGENT_CLI missing or not executable: $KAGENT_CLI" >&2
  exit 1
fi
case "$(uname -m)" in
  x86_64) cli_name=kagent-linux-amd64 ;;
  aarch64|arm64) cli_name=kagent-linux-arm64 ;;
  *) echo 'Unsupported Linux architecture' >&2; exit 1 ;;
esac
expected="$(awk -v file="$cli_name" '$2 == file { print $1 }' deploy/cloud/cli.sha256)"
actual="$(sha256sum "$KAGENT_CLI" | awk '{print $1}')"
[[ "$actual" == "$expected" ]] || { echo "CLI checksum mismatch for $KAGENT_CLI" >&2; exit 1; }
"$KAGENT_CLI" --config kagent-install-config.yaml config validate
ruby scripts/verify_image_pull_mode.rb

umask 077
cloud_kubeconfig="$(mktemp)"
trap 'rm -f "$cloud_kubeconfig"' EXIT
kubectl --context "$context" config view --raw --flatten --minify > "$cloud_kubeconfig"
export KUBECONFIG="$cloud_kubeconfig"
kubectl get nodes
kubectl version -o json | ruby -rjson -e '
  version = JSON.parse(STDIN.read).fetch("serverVersion")
  abort "The pilot baseline targets Kubernetes 1.37.x" unless version["major"] == "1" && version["minor"].to_i == 37
'

echo '==> ensure DeepSeek Secret (external; not Helm-owned)'
./scripts/ensure-deepseek-runtime-secret.sh

echo '==> platform monitoring and CRDs'
./scripts/monitoring-platform-install.sh "$context"

echo '==> installer (first time only)'
if ! helm status kagent -n kagent >/dev/null 2>&1; then
  # Placeholder only for CLI bootstrap; overwritten by helm --reset-values (no apiKey in values).
  # CLI may fail when Secret/partial releases already exist; continue with Helm below.
  if ! OPENAI_API_KEY=bootstrap-placeholder "$KAGENT_CLI" --config kagent-install-config.yaml install; then
    echo 'WARN: kagent CLI install failed (often Helm/Secret conflict); continuing with helm upgrade' >&2
  fi
fi

# Refuse to continue after bootstrap failure if dependencies are incomplete.
kubectl -n ate-system get deployment ate-api-server ate-controller >/dev/null
kubectl -n ate-system get daemonset atelet >/dev/null
kubectl -n kagent get secret kagent-postgres-owner kagent-postgres-readwrite >/dev/null

echo '==> helm upgrade (NJU OCI; optional local cache)'
helm_extra=()
if helm upgrade --help 2>/dev/null | grep -q -- '--server-side'; then
  helm_extra+=(--server-side=false)
fi
source scripts/lib/chart.sh
repository="$(ruby -ryaml -e 'puts YAML.load_file("kagent-install-config.yaml").dig("install","kagent","repository")')"
chart="$(select_chart kagent "$VERSION" "$repository")"
crd_chart="$(select_chart kagent-crds "$VERSION" "$repository")"
helm upgrade --install kagent-crds "$crd_chart" -n kagent --version "$VERSION" "${helm_extra[@]}"
helm upgrade --install kagent "$chart" -n kagent \
  --version "$VERSION" --reset-values "${helm_extra[@]}" \
  -f kagent-config/helm/values.yaml --wait --timeout 15m

echo '==> atelet GODEBUG (path B)'
kubectl -n ate-system set env daemonset/atelet GODEBUG=http2client=0
kubectl -n ate-system rollout status daemonset/atelet --timeout=180s

echo '==> SandboxConfig pause (atelet-reachable mirror; skipped if CRD dropped pauseImage)'
if kubectl get sandboxconfig gvisor-default >/dev/null 2>&1; then
  if kubectl get crd sandboxconfigs.ate.dev -o jsonpath='{.spec.versions[0].schema.openAPIV3Schema.properties.spec.properties.pauseImage}' 2>/dev/null | grep -q .; then
    kubectl patch sandboxconfig gvisor-default --type=merge \
      --patch-file deploy/cloud/sandboxconfig-pause.patch.yaml
  else
    echo 'note: SandboxConfig has no spec.pauseImage in this Substrate version; pause ships with sandbox assets'
  fi
fi

echo '==> gVisor platform=ptrace (interim: WSL/ECS systrap fails fake OOM; no /dev/kvm needed)'
./scripts/apply-gvisor-platform-ptrace.sh

echo '==> verify + apply Agent/Harness'
KAGENT_CONTEXT="$context" ./scripts/verify-readonly.sh
kubectl apply --dry-run=server -f kagent-config/crds/harness.yaml -f kagent-config/crds/agents.yaml
kubectl apply -f kagent-config/crds/harness.yaml -f kagent-config/crds/agents.yaml
kubectl wait -n kagent --for=condition=Ready agents.api.kagent.dev --all --timeout=600s

./scripts/verify-platform.sh "$context"
