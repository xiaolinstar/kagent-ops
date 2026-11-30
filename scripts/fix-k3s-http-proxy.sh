#!/usr/bin/env bash
# Fix k3s pulling via a dead local HTTP proxy (127.0.0.1:7890).
# Run in your terminal (needs sudo password):
#   ./scripts/fix-k3s-http-proxy.sh
set -euo pipefail

env_file=/etc/systemd/system/k3s.service.env
[[ -f "$env_file" ]] || { echo "missing $env_file" >&2; exit 1; }

backup="${env_file}.bak.$(date +%Y%m%d%H%M%S)"
sudo cp -a "$env_file" "$backup"
echo "Backup: $backup"

# Clear proxy for k3s/containerd; keep cluster + common CIDRs in NO_PROXY if proxies are re-enabled later.
sudo tee "$env_file" >/dev/null <<'EOF'
# Managed by kagent-ops scripts/fix-k3s-http-proxy.sh
# Empty proxy so containerd/kubelet can use registries.yaml mirrors (e.g. ghcr.nju.edu.cn) directly.
HTTP_PROXY=
HTTPS_PROXY=
http_proxy=
https_proxy=
NO_PROXY=127.0.0.1,localhost,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,.svc,.cluster.local
no_proxy=127.0.0.1,localhost,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,.svc,.cluster.local
EOF

sudo systemctl daemon-reload
sudo systemctl restart k3s
echo "k3s restarted. Wait for node Ready, then: just cloud-install default"
