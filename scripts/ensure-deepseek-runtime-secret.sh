#!/usr/bin/env bash
# Ensure external DeepSeek Secret exists (never Helm-owned).
# Prefer: reuse cluster Secret → DEEPSEEK_API_KEY / deepseek-secret.yaml via Ruby emitter.
# Usage: scripts/ensure-deepseek-runtime-secret.sh [kubectl-context]
set -euo pipefail
cd "$(dirname "$0")/.."

context="${1:-${KAGENT_CONTEXT:-}}"
kc=(kubectl)
[[ -z "$context" ]] || kc=(kubectl --context "$context")

"${kc[@]}" create namespace kagent --dry-run=client -o yaml | "${kc[@]}" apply -f -

if "${kc[@]}" get secret kagent-deepseek-runtime -n kagent \
  -o go-template='{{if index .data "DEEPSEEK_API_KEY"}}{{"present"}}{{end}}' 2>/dev/null \
  | grep -qx present; then
  echo "DeepSeek Secret already present (reused; not managed by Helm)"
  exit 0
fi

echo "Creating DeepSeek Secret from DEEPSEEK_API_KEY or deepseek-secret.yaml"
ruby scripts/apply-deepseek-runtime-secret.rb | "${kc[@]}" apply -f -
