#!/usr/bin/env bash
# Clean uninstall for path-A reinstall (design: wipe then install 1.0.1).
# Preserves DeepSeek Secret by default (export to temp + restore optional).
# Usage: scripts/wipe-kagent.sh <context> [--delete-secret]
set -euo pipefail
cd "$(dirname "$0")/.."

context="${1:?Usage: scripts/wipe-kagent.sh <context> [--delete-secret]}"
shift || true
delete_secret=false
case "${1:-}" in
  --delete-secret) delete_secret=true ;;
  "") ;;
  *) echo "Unknown arg: $1" >&2; exit 1 ;;
esac

case "$context" in
  docker-desktop) echo "Refusing docker-desktop." >&2; exit 1 ;;
esac

umask 077
task_kubeconfig="$(mktemp)"
trap 'rm -f "$task_kubeconfig"' EXIT
kubectl --context "$context" config view --raw --flatten --minify > "$task_kubeconfig"
export KUBECONFIG="$task_kubeconfig"
kc=(kubectl)
echo "==> wipe on context $context"

secret_backup=""
if [[ "$delete_secret" != true ]] \
  && "${kc[@]}" get secret kagent-deepseek-runtime -n kagent >/dev/null 2>&1; then
  secret_backup="$(mktemp)"
  umask 077
  "${kc[@]}" get secret kagent-deepseek-runtime -n kagent -o yaml > "$secret_backup"
  echo "Backed up DeepSeek Secret to temp file (will re-apply after wipe if ns recreated later by ensure)"
fi

# Helm releases (ignore missing)
for rel_ns in \
  "kagent:kagent" \
  "kagent-crds:kagent" \
  "substrate:ate-system" \
  "substrate-atelet:ate-system" \
  "substrate-crds:ate-system" \
  "substrate-podcert:podcertificate-controller-system"
do
  rel="${rel_ns%%:*}"
  ns="${rel_ns##*:}"
  if helm status "$rel" -n "$ns" >/dev/null 2>&1; then
    echo "helm uninstall $rel -n $ns"
    helm uninstall "$rel" -n "$ns" --wait --timeout 5m || true
  fi
done

for ns in kagent ate-system podcertificate-controller-system; do
  if "${kc[@]}" get ns "$ns" >/dev/null 2>&1; then
    echo "delete namespace $ns"
    "${kc[@]}" delete namespace "$ns" --wait=true --timeout=5m || true
  fi
done

if [[ -n "$secret_backup" && -f "$secret_backup" ]]; then
  echo "DeepSeek Secret YAML kept at $secret_backup — run ensure after ns recreate, or:"
  echo "  kubectl --context $context apply -f $secret_backup"
  # Stash in repo-ignored path for ensure convenience
  mkdir -p .local
  cp -a "$secret_backup" .local/kagent-deepseek-runtime.secret.yaml
  chmod 600 .local/kagent-deepseek-runtime.secret.yaml
  echo "Also copied to .local/kagent-deepseek-runtime.secret.yaml (gitignored)"
fi

echo "Wipe done."
