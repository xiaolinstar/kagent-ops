# kagent-ops entrypoints. Install: brew install just / cargo install just
# Architecture: docs/image-pull-architecture.md (Mirror-first)
# Baseline: kagent + Substrate 1.0.1; interim gVisor platform=ptrace (systrap broken on WSL/ECS)

set shell := ["bash", "-euo", "pipefail", "-c"]

# List recipes (default)
default:
    @just --list

# Mirror-first static gate (no cluster)
check-mode:
    ruby scripts/verify_image_pull_mode.rb

# sre-readonly RBAC checks (needs cluster)
check-readonly context=env_var_or_default('KAGENT_CONTEXT', 'kind-kagent'):
    KAGENT_CONTEXT={{context}} ./scripts/verify-readonly.sh

# check-mode + check-readonly
verify context=env_var_or_default('KAGENT_CONTEXT', 'kind-kagent'):
    just check-mode
    just check-readonly {{context}}

# Optional: cache five baseline charts under artifacts/helm
cache-charts dest="artifacts/helm":
    ./scripts/cache-helm-charts.sh {{dest}}

# Ensure external DeepSeek Secret (reuse cluster / env / deepseek-secret.yaml)
ensure-secret context=env_var_or_default('KAGENT_CONTEXT', ''):
    ./scripts/ensure-deepseek-runtime-secret.sh {{context}}

# Clean wipe before 1.0.1 reinstall (preserves Secret backup under .local/)
wipe context:
    ./scripts/wipe-kagent.sh {{context}}

# Local kind-kagent bring-up
local-up:
    just check-mode
    ./scripts/local-up.sh

# Scale down local workloads and stop kind node
local-stop:
    ./scripts/local-stop.sh

# Cloud / WSL k3s install (Linux + verified CLI; applies gVisor platform=ptrace)
cloud-install context:
    just check-mode
    ./scripts/cloud-install.sh {{context}}

# CI / SSH: checkout fixed SHA then cloud-install (dirty tree refused)
ci-cloud-deploy sha context:
    ./scripts/ci-cloud-deploy.sh {{sha}} {{context}}

# 安装/升级 kagent 平台监控（Prometheus；不含业务 Probe）
monitoring-platform context:
    ./scripts/monitoring-platform-install.sh {{context}}

# Grafana local access: http://localhost:31080 (local default admin/admin)
grafana context="kind-kagent":
    kubectl --context "{{context}}" -n monitoring port-forward svc/monitoring-grafana 31080:80 --address 127.0.0.1

# Re-apply runsc --platform=ptrace if ate-controller reconciled the worker patch away
gvisor-ptrace:
    ./scripts/apply-gvisor-platform-ptrace.sh

# Optional: force runsc --platform=kvm (needs /dev/kvm; not ECS baseline)
gvisor-kvm:
    ./scripts/apply-gvisor-platform-kvm.sh

# Smoke invoke sre-readonly (API port-forward must be up)
smoke:
    ./scripts/smoke-agent.sh

# Prefilled Tencent business health and explicitly enabled private metrics
monitoring-business context profile="kagent-config/business/tencent.yaml":
    MONITORING_BUSINESS_PROFILE={{profile}} ./scripts/monitoring-platform-install.sh {{context}}

# Local-only metric credentials and loopback bridges; no business resource writes.
monitoring-local-business:
    /usr/bin/python3 scripts/local-business-monitoring.py start
    MONITORING_BUSINESS_PROFILE=kagent-config/business/local.yaml ./scripts/monitoring-platform-install.sh kind-kagent

monitoring-local-business-stop:
    /usr/bin/python3 scripts/local-business-monitoring.py stop

check-platform context:
    ./scripts/verify-platform.sh {{context}}

check-business context profile="kagent-config/business/tencent.yaml":
    ./scripts/verify-platform.sh {{context}} {{profile}}

check-business-health context profile="kagent-config/business/tencent.yaml":
    ./scripts/verify-platform.sh {{context}} {{profile}} --health-only

check-ci:
    ./scripts/ci-check.sh

check-backup-restore context:
    ./scripts/verify-backup-restore.py {{context}}

check-alerts context:
    ./scripts/verify-alert-drill.py {{context}}

cache-monitoring dest="artifacts/helm":
    ./scripts/cache-monitoring-chart.sh {{dest}}
