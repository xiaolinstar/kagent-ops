#!/usr/bin/env bash
# OPTIONAL: force ateworker-gvisor to pass runsc --platform=kvm.
# Ops baseline is upstream default systrap (cloud-install does NOT call this).
# Use only when systrap mis-reports OOM (e.g. WSL mirrored seccomp EBUSY;
# see docs/todo-upstream-gvisor-platform.md) AND the node has /dev/kvm.
#
# Requires: /dev/kvm on the node, atelet advertising ate.dev/kvm, deploy/kagent-default.
# Keeps ate-controller running (needed for Worker registration).
#
# Usage: just gvisor-kvm
#    or: ./scripts/apply-gvisor-platform-kvm.sh
set -euo pipefail
cd "$(dirname "$0")/.."
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/config}"

FLAGS_FILE=deploy/cloud/ateworker-runsc-flags-kvm.json
[[ -f "$FLAGS_FILE" ]] || { echo "missing $FLAGS_FILE" >&2; exit 1; }
[[ -e /dev/kvm ]] || { echo "missing /dev/kvm — cannot use platform=kvm" >&2; exit 1; }

echo '==> wait for WorkerPool Deployment'
for _ in $(seq 1 90); do
  if kubectl get deploy -n kagent kagent-default >/dev/null 2>&1; then
    break
  fi
  sleep 2
done
kubectl get deploy -n kagent kagent-default >/dev/null

echo '==> ConfigMap ateworker-runsc-flags-kvm'
kubectl -n kagent create configmap ateworker-runsc-flags-kvm \
  --from-file=internal_flags.json="$FLAGS_FILE" \
  --dry-run=client -o yaml | kubectl apply -f -

echo '==> ensure ate-controller up'
kubectl -n ate-system scale deploy/ate-controller --replicas=1
kubectl -n ate-system rollout status deploy/ate-controller --timeout=120s

echo '==> patch deploy/kagent-default (flags mount + ate.dev/kvm)'
tmp_in="$(mktemp)"
tmp_out="$(mktemp)"
trap 'rm -f "$tmp_in" "$tmp_out"' EXIT
kubectl -n kagent get deploy kagent-default -o json > "$tmp_in"
python3 - "$tmp_in" "$tmp_out" <<'PY'
import json, sys
src, dst = sys.argv[1], sys.argv[2]
d = json.loads(open(src).read())
pod = d["spec"]["template"]
pod.setdefault("metadata", {}).setdefault("annotations", {})["kagent-ops/gvisor-platform"] = "kvm"
c = pod["spec"]["containers"][0]
sc = c.setdefault("securityContext", {})
sc["privileged"] = False
sc["allowPrivilegeEscalation"] = False
res = c.setdefault("resources", {})
res.setdefault("limits", {})["ate.dev/kvm"] = "1"
res.setdefault("requests", {})["ate.dev/kvm"] = "1"
vms = [v for v in c.get("volumeMounts", []) if v.get("name") not in ("runsc-flags-kvm", "dev-kvm")]
vms.append({
    "name": "runsc-flags-kvm",
    "mountPath": "/var/run/ko/internal_flags.json",
    "subPath": "internal_flags.json",
    "readOnly": True,
})
c["volumeMounts"] = vms
vols = [v for v in pod["spec"].get("volumes", []) if v.get("name") not in ("runsc-flags-kvm", "dev-kvm")]
vols.append({"name": "runsc-flags-kvm", "configMap": {"name": "ateworker-runsc-flags-kvm"}})
pod["spec"]["volumes"] = vols
d.pop("status", None)
open(dst, "w").write(json.dumps(d))
PY
kubectl replace -f "$tmp_out"
kubectl -n kagent rollout status deploy/kagent-default --timeout=180s
kubectl -n kagent get pods -l ate.dev/worker-pool=kagent-default -o wide
echo "gVisor platform=kvm applied."
