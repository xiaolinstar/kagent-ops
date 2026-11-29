# kagent-ops entrypoints. Install: brew install just
# Architecture: docs/image-pull-architecture.md (Mirror-first)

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

# Local kind-kagent bring-up
local-up:
    just check-mode
    ./scripts/local-up.sh

# Scale down local workloads and stop kind node
local-stop:
    ./scripts/local-stop.sh

# Cloud ECS / k3s install (Linux + verified CLI)
cloud-install context:
    just check-mode
    ./scripts/cloud-install.sh {{context}}

# Smoke invoke sre-readonly (API port-forward must be up)
smoke:
    ./scripts/smoke-agent.sh
