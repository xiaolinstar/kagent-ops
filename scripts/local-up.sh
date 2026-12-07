#!/usr/bin/env bash
# Local kind-kagent bring-up. Prefer: just local-up
# Stages: preflight → secret → install → scale → helm → crds → verify
set -euo pipefail
cd "$(dirname "$0")/.."

context="${KAGENT_CONTEXT:-kind-kagent}"
VERSION=1.0.1
install_config="${KAGENT_INSTALL_CONFIG:-kagent-install-config.yaml}"
if [[ "$context" != kind-kagent ]]; then
  echo 'This local baseline targets kind-kagent only.' >&2
  exit 1
fi

echo '==> preflight'
for executable in kubectl helm ruby shasum; do command -v "$executable" >/dev/null; done
[[ -x ./kagent-darwin-arm64 ]]
./kagent-darwin-arm64 version | ruby -rjson -e 'abort "Use the pinned 1.0.1 CLI" unless JSON.parse(STDIN.read)["kagent_version"]=="1.0.1"'
while read -r digest artifact; do
  [[ ! -f "$artifact" ]] || printf '%s  %s\n' "$digest" "$artifact" | shasum -a 256 -c -
done < kagent-config/artifacts.sha256
./kagent-darwin-arm64 --config "$install_config" config validate
ruby scripts/verify_image_pull_mode.rb

# Resume this project's kind node only; never touch Docker Desktop's control plane.
if command -v docker >/dev/null && docker inspect kagent-control-plane >/dev/null 2>&1; then
  cluster_label="$(docker inspect kagent-control-plane --format '{{ index .Config.Labels "io.x-k8s.kind.cluster" }}')"
  [[ "$cluster_label" == kagent ]] || { echo 'Unexpected kind node ownership.' >&2; exit 1; }
  if [[ "$(docker inspect kagent-control-plane --format '{{.State.Running}}')" != true ]]; then
    docker start kagent-control-plane
  fi
  for ((attempt=0; attempt<60; attempt++)); do
    if kubectl --context "$context" --request-timeout=3s get namespace kube-system >/dev/null 2>&1; then break; fi
    sleep 2
  done
  kubectl --context "$context" wait --for=condition=Ready node/kagent-control-plane --timeout=120s
fi
kubectl --context "$context" get namespace kube-system >/dev/null
architecture="$(kubectl --context "$context" get nodes -o jsonpath='{.items[*].status.nodeInfo.architecture}')"
case " $architecture " in
  *" arm64 "*|*" amd64 "*) ;;
  *) echo "Unsupported node architecture: $architecture (need arm64 or amd64)." >&2; exit 1 ;;
esac

# CLI has no --context: temporary single-context kubeconfig (does not change current-context).
umask 077
task_kubeconfig="$(mktemp)"
trap 'rm -f "$task_kubeconfig"' EXIT
kubectl --context "$context" config view --raw --minify > "$task_kubeconfig"
export KUBECONFIG="$task_kubeconfig"

echo '==> namespace + model secret'
./scripts/ensure-deepseek-runtime-secret.sh

echo '==> platform monitoring and CRDs'
./scripts/monitoring-platform-install.sh "$context"

echo '==> installer (first time only)'
if ! helm status kagent -n kagent >/dev/null 2>&1; then
  # CLI bootstrap can reach the final release before failing on an existing
  # external model Secret. Only proceed when its required dependencies exist.
  if ! OPENAI_API_KEY=bootstrap-placeholder ./kagent-darwin-arm64 --config "$install_config" install; then
    echo 'CLI bootstrap incomplete; checking dependencies before Helm reconciliation.' >&2
  fi
fi
kubectl --context "$context" -n ate-system get deployment ate-api-server ate-controller >/dev/null
kubectl --context "$context" -n ate-system get daemonset atelet >/dev/null
kubectl --context "$context" -n kagent get secret kagent-postgres-owner kagent-postgres-readwrite >/dev/null

echo '==> scale substrate + postgres + WorkerPool'
kubectl --context "$context" scale deployment ate-api-server ate-controller atenet-egress atenet-router k8s-credential-provider rustfs -n ate-system --replicas=1
kubectl --context "$context" scale deployment kagent-postgresql -n kagent --replicas=1 || true
kubectl --context "$context" patch workerpool kagent-default -n kagent --type=merge -p '{"spec":{"replicas":1}}' || true
kubectl --context "$context" set env daemonset/atelet -n ate-system GODEBUG=http2client=0
kubectl --context "$context" rollout status daemonset/atelet -n ate-system --timeout=180s
kubectl --context "$context" rollout status deployment/ate-api-server -n ate-system --timeout=180s

echo '==> helm upgrade (NJU OCI; optional local cache)'
source scripts/lib/chart.sh
repository="$(ruby -ryaml -e 'puts YAML.load_file(ARGV[0]).dig("install","kagent","repository")' "$install_config")"
chart="$(select_chart kagent "$VERSION" "$repository")"
crd_chart="$(select_chart kagent-crds "$VERSION" "$repository")"
helm upgrade --install kagent-crds "$crd_chart" -n kagent --version "$VERSION" --server-side=false
kubectl --context "$context" get secret kagent-deepseek-runtime -n kagent >/dev/null
helm upgrade --install kagent "$chart" -n kagent --version "$VERSION" --reset-values \
  -f kagent-config/helm/values.yaml --server-side=false --wait --timeout 180s

if kubectl --context "$context" get sandboxconfig gvisor-default >/dev/null 2>&1; then
  if kubectl --context "$context" get crd sandboxconfigs.ate.dev -o jsonpath='{.spec.versions[0].schema.openAPIV3Schema.properties.spec.properties.pauseImage}' | grep -q .; then
    kubectl --context "$context" patch sandboxconfig gvisor-default --type=merge \
      --patch-file deploy/cloud/sandboxconfig-pause.patch.yaml
  fi
fi

echo '==> gVisor ptrace baseline'
./scripts/apply-gvisor-platform-ptrace.sh

echo '==> apply Agent + Harness'
kubectl --context "$context" apply --dry-run=server -f kagent-config/crds/
kubectl --context "$context" apply -f kagent-config/crds/
# A local network fallback may change the registry, but never the pinned ADK digest.
adk_image="${KAGENT_ADK_IMAGE:-}"
if [[ -z "$adk_image" && -f .local/kagent-adk-image ]]; then
  read -r adk_image < .local/kagent-adk-image
fi
if [[ -n "$adk_image" ]]; then
  digest="$(ruby -ryaml -e 'puts YAML.load_file("kagent-config/crds/harness.yaml").dig("spec","workload","image").split("@").last')"
  [[ "$adk_image" == *@"$digest" ]] || { echo 'ADK override must retain the baseline digest.' >&2; exit 1; }
  patch="$(ruby -rjson -e 'puts({spec:{workload:{image:ARGV[0]}}}.to_json)' "$adk_image")"
  kubectl --context "$context" -n kagent patch harness sre-readonly --type=merge -p "$patch"
fi

echo '==> verify'
./scripts/verify-readonly.sh
kubectl --context "$context" wait --for=condition=Ready agents.api.kagent.dev --all -n kagent --timeout=600s
kubectl --context "$context" get pods,agents.api.kagent.dev,harnesses.api.kagent.dev -n kagent

./scripts/verify-platform.sh "$context"
