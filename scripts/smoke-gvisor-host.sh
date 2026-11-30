#!/usr/bin/env bash
# Host-level gVisor smoke test (closer to Substrate than K8s RuntimeClass).
#
# Why not RuntimeClass?
#   kagent/substrate does NOT use Kubernetes runtimeClassName=gvisor.
#   ateworker embeds runsc and execs it directly (this WSL node used platform=systrap).
#   Cluster RuntimeClass only proves "containerd can schedule a gVisor Pod".
#
# Needs sudo. Usage:
#   ./scripts/smoke-gvisor-host.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUNSC="${RUNSC:-$ROOT/.local/gvisor/runsc}"
[[ -x "$RUNSC" ]] || { echo "missing $RUNSC" >&2; exit 1; }

echo "==> runsc version"
sudo "$RUNSC" --version

echo "==> platform=systrap (matches prior kagent worker logs)"
sudo "$RUNSC" --platform=systrap --network=host do /bin/echo 'SYSTRAP_OK'

echo "==> platform=kvm (this WSL has /dev/kvm)"
if [[ -e /dev/kvm ]]; then
  sudo "$RUNSC" --platform=kvm --network=host do /bin/echo 'KVM_OK'
else
  echo 'skip kvm: no /dev/kvm'
fi

echo "Done."
echo "If systrap fails here, Agent golden (runsc start) is expected to fail the same way."
