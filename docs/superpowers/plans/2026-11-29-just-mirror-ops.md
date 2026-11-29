# Just + Mirror Ops Implementation Plan

> **For agentic workers:** Execute task-by-task. Steps use checkbox syntax.

**Goal:** Mirror-first configs + readable Just entrypoints; remove path-A rewrite glue.

**Architecture:** Declarative YAML keeps upstream hostnames for path A; Justfile orchestrates; thin bash/ruby helpers only where needed.

**Tech Stack:** just, bash, ruby+yaml, helm, kubectl, kagent CLI

## Global Constraints

- kagent/CLI 1.0.0-alpha13; Substrate/PodCertificate 0.5.0-alpha2
- Never change kube current-context; minify kubeconfig for CLI
- Secrets never printed or passed as Helm values
- Path A forbidden hostnames: ghcr.nju.edu.cn, docker.1ms.run, docker.m.daocloud.io

---

### Task 1: Mirror config restore + gate as Ruby

**Files:**
- Modify: `kagent-config/helm/values.yaml`, `kagent-install-config.yaml`
- Create: `scripts/verify_image_pull_mode.rb`
- Delete: `scripts/verify-image-pull-mode.sh`, `scripts/use-image-mirrors.sh`
- Keep: `kagent-config/crds/harness.yaml` (NJU ADK), `kagent-config/image-pull-mode.yaml`

- [x] Restore path A upstream images; keep NJU helm repositories
- [x] Ruby gate green
- [x] Remove rewrite helper

### Task 2: Justfile + slim install scripts

**Files:**
- Create: `Justfile`, `scripts/apply-deepseek-runtime-secret.rb`
- Modify: `scripts/local-up.sh`, `scripts/cloud-install.sh`, `scripts/local-stop.sh`, `scripts/cache-helm-charts.sh`
- Docs: README, overview, image-pull-architecture §4.4

- [x] `just check-mode` / `local-up` / `cloud-install` / etc.
- [x] Install scripts call check-mode; no use-image-mirrors
- [x] Document `brew install just`
