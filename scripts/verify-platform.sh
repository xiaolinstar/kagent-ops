#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
context="${1:?Usage: scripts/verify-platform.sh <context> [business-profile]}"
case "${3:-}" in ''|--health-only) ;; *) echo 'Unsupported verification mode' >&2; exit 2;; esac
if [[ "${3:-}" == --health-only && -z "${2:-}" ]]; then echo 'Health-only requires a business profile' >&2; exit 2; fi
python_bin="${PYTHON_BIN:-python3}"
if ! "$python_bin" --version >/dev/null 2>&1; then
  python_bin=/usr/bin/python3
  "$python_bin" --version >/dev/null
fi
KAGENT_CONTEXT="$context" ./scripts/verify-readonly.sh
for agent in sre-readonly platform-readonly metrics-readonly; do
  kubectl --context "$context" -n kagent wait --for=condition=Ready "agent/$agent" --timeout=600s
done
kubectl --context "$context" -n kagent get deployment kagent-default -o json | ruby -rjson -e '
  x=JSON.parse(STDIN.read)
  abort "Worker ptrace override drifted; reapply using the selected context" unless x.dig("spec","template","metadata","annotations","kagent-ops/gvisor-platform")=="ptrace"
'
work="$(mktemp -d)"
forward_pid=''
trap '[[ -z "$forward_pid" ]] || kill "$forward_pid" 2>/dev/null || true; rm -rf "$work"' EXIT
kubectl --context "$context" -n monitoring port-forward svc/monitoring-kube-prometheus-prometheus :9090 --address 127.0.0.1 > "$work/forward.log" 2>&1 &
forward_pid=$!
for ((attempt=0; attempt<30; attempt++)); do
  grep -q 'Forwarding from' "$work/forward.log" && break
  kill -0 "$forward_pid" 2>/dev/null || { cat "$work/forward.log" >&2; exit 1; }
  sleep 1
done
port="$(sed -n 's/.*127.0.0.1:\([0-9]*\) ->.*/\1/p' "$work/forward.log" | head -1)"
[[ -n "$port" ]] || { cat "$work/forward.log" >&2; exit 1; }
checks=()
if [[ -n "${2:-}" ]]; then
  ruby scripts/render-business-monitoring.rb "$2" "$work/business"
  checks+=(--business-expected "$work/business/expected.json")
fi
[[ "${3:-}" != --health-only ]] || checks+=(--health-only)
ready=false
for ((attempt=0; attempt<12; attempt++)); do
  if "$python_bin" scripts/check-prometheus.py "http://127.0.0.1:$port" ${checks[@]+"${checks[@]}"} > "$work/result.log" 2>&1; then
    ready=true
    break
  else
    status=$?
    if [[ "$status" == 2 ]]; then
      cat "$work/result.log"
      exit 2
    fi
  fi
  sleep 5
done
cat "$work/result.log"
[[ "$ready" == true ]] || exit 1
echo 'Telemetry/RBAC checks passed. Run just smoke with the controller API port-forward for model/tool validation.'
