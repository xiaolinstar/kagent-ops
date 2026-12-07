#!/usr/bin/env bash
# Force ateworker-gvisor to pass runsc --platform=ptrace (interim ops baseline).
# Default systrap fails with fake OOM on this fleet (WSL + cloud ECS); no /dev/kvm required.
# Prefer: just cloud-install <ctx> (calls this after Helm). Re-apply: just gvisor-ptrace.
# See docs/todo-upstream-gvisor-platform.md.
#
# Requires: deploy/kagent-default WorkerPool Deployment.
# Usage: just gvisor-ptrace
#    or: ./scripts/apply-gvisor-platform-ptrace.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# Resolve kubeconfig without wiping a working default. Empty/missing KUBECONFIG
# makes kubectl fall back to http://localhost:8080 (not k3s).
if [[ -z "${KUBECONFIG:-}" ]]; then
  if [[ -f "${HOME}/.kube/config" ]]; then
    export KUBECONFIG="${HOME}/.kube/config"
  elif [[ -r /etc/rancher/k3s/k3s.yaml ]]; then
    export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
  fi
fi
echo "==> kubectl: $(command -v kubectl)"
echo "==> KUBECONFIG=${KUBECONFIG:-<kubectl-default>} user=$(id -un) home=${HOME}"
if ! kubectl get --raw=/readyz >/dev/null 2>&1; then
  echo "kubectl cannot reach the API. Do NOT use sudo for this script." >&2
  echo "Try: export KUBECONFIG=\$HOME/.kube/config && kubectl get nodes" >&2
  kubectl config view --minify -o jsonpath='server={.clusters[0].cluster.server}{"\n"}' 2>/dev/null || true
  exit 1
fi

FLAGS_FILE=deploy/cloud/ateworker-runsc-flags-ptrace.json
[[ -f "$FLAGS_FILE" ]] || { echo "missing $FLAGS_FILE" >&2; exit 1; }
python_bin="${PYTHON_BIN:-python3}"
if ! "$python_bin" --version >/dev/null 2>&1; then
  if [[ "$(uname -s)" == Darwin ]] && /usr/bin/python3 --version >/dev/null 2>&1; then
    python_bin=/usr/bin/python3
  else
    echo 'A working Python 3 is required (set PYTHON_BIN).' >&2
    exit 1
  fi
fi

echo '==> wait for WorkerPool Deployment'
for _ in $(seq 1 90); do
  if kubectl get deploy -n kagent kagent-default >/dev/null 2>&1; then
    break
  fi
  sleep 2
done
kubectl get deploy -n kagent kagent-default >/dev/null

echo '==> ConfigMap ateworker-runsc-flags-ptrace'
kubectl -n kagent create configmap ateworker-runsc-flags-ptrace \
  --from-file=internal_flags.json="$FLAGS_FILE" \
  --dry-run=client -o yaml | kubectl apply -f -

echo '==> ensure ate-controller up'
kubectl -n ate-system scale deploy/ate-controller --replicas=1
kubectl -n ate-system rollout status deploy/ate-controller --timeout=120s

echo '==> patch deploy/kagent-default (flags mount; no ate.dev/kvm)'
tmp_in="$(mktemp)"
tmp_out="$(mktemp)"
trap 'rm -f "$tmp_in" "$tmp_out"' EXIT
kubectl -n kagent get deploy kagent-default -o json > "$tmp_in"
"$python_bin" - "$tmp_in" "$tmp_out" <<'PY'
import json, sys
src, dst = sys.argv[1], sys.argv[2]
d = json.loads(open(src).read())
pod = d["spec"]["template"]
pod.setdefault("metadata", {}).setdefault("annotations", {})["kagent-ops/gvisor-platform"] = "ptrace"
c = pod["spec"]["containers"][0]
sc = c.setdefault("securityContext", {})
sc["privileged"] = False
sc["allowPrivilegeEscalation"] = False
res = c.setdefault("resources", {})
# drop any prior kvm device requests from experiments
for bucket in ("requests", "limits"):
    b = res.setdefault(bucket, {})
    b.pop("ate.dev/kvm", None)
vms = [v for v in c.get("volumeMounts", []) if v.get("name") not in ("runsc-flags-kvm", "runsc-flags-ptrace", "dev-kvm")]
vms.append({
    "name": "runsc-flags-ptrace",
    "mountPath": "/var/run/ko/internal_flags.json",
    "subPath": "internal_flags.json",
    "readOnly": True,
})
c["volumeMounts"] = vms
vols = [v for v in pod["spec"].get("volumes", []) if v.get("name") not in ("runsc-flags-kvm", "runsc-flags-ptrace", "dev-kvm")]
vols.append({"name": "runsc-flags-ptrace", "configMap": {"name": "ateworker-runsc-flags-ptrace"}})
pod["spec"]["volumes"] = vols
d.pop("status", None)
open(dst, "w").write(json.dumps(d))
PY
kubectl replace -f "$tmp_out"
kubectl -n kagent rollout status deploy/kagent-default --timeout=180s
kubectl -n kagent get pods -l ate.dev/worker-pool=kagent-default -o wide
echo "gVisor platform=ptrace applied."
