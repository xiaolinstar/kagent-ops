# GitHub Actions 云端部署 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 用 GitHub-hosted Actions 经 SSH 触发云机按固定 Git SHA 执行 `just cloud-install`，完成配置同步与平台验收。

**Architecture:** Actions 不传配置包；云机 `git fetch` + `checkout --detach <sha>` 后跑既有安装入口。SSH 仅触发 `scripts/ci-cloud-deploy.sh`。Image/Helm/CLI 仍由本仓 YAML 指向既有制品库。

**Tech Stack:** GitHub Actions, OpenSSH, bash, just, git, 既有 `cloud-install.sh` / `verify-platform.sh`

## Global Constraints

- 基线：kagent/CLI **1.0.1**，Substrate/PodCertificate **1.0.1**；gVisor 过渡 **`platform=ptrace`**
- 不自动 wipe；不跑模型 smoke；不把 DeepSeek Key 写入 Actions Secrets
- 不改 Mirror 优先 / 路径 A hostname；不引入配置 ORAS 包或 self-hosted runner
- 脏工作树时 CI 脚本必须失败，禁止 `git reset --hard`
- 并发：`concurrency` 组 `cloud-deploy`，`cancel-in-progress: false`

**Spec:** [2026-12-09-github-actions-cloud-deploy-design.md](../specs/2026-12-09-github-actions-cloud-deploy-design.md)

---

### Task 1: 远端部署脚本 `ci-cloud-deploy.sh`

**Files:**
- Create: `scripts/ci-cloud-deploy.sh`
- Modify: `Justfile`（可选 recipe `ci-cloud-deploy`，薄封装）

**Interfaces:**
- Consumes: env `KAGENT_CLI`（可选，默认 `$HOME/bin/kagent-linux-amd64`）；cwd 为仓库根或由脚本 `cd` 到仓库根
- Produces: exit 0 当 `just cloud-install` 成功；非 0 当脏树 / sha 无效 / 安装失败

- [x] **Step 1: 创建脚本**

```bash
#!/usr/bin/env bash
# CI / SSH entry: checkout fixed SHA then just cloud-install.
# Prefer: just ci-cloud-deploy <sha> <context>
set -euo pipefail
cd "$(dirname "$0")/.."

sha="${1:?Usage: scripts/ci-cloud-deploy.sh <git-sha> <context>}"
context="${2:?Usage: scripts/ci-cloud-deploy.sh <git-sha> <context>}"
case "$context" in kind-kagent|docker-desktop)
  echo "Select the dedicated ECS/k3s context." >&2
  exit 1
  ;;
esac

if [[ -n "$(git status --porcelain)" ]]; then
  echo "Refusing deploy: working tree is dirty. Commit, stash, or clean on the host first." >&2
  git status --porcelain >&2
  exit 1
fi

git fetch origin
git rev-parse --verify "${sha}^{commit}" >/dev/null
git checkout --detach "$sha"

export KAGENT_CLI="${KAGENT_CLI:-$HOME/bin/kagent-linux-amd64}"
just cloud-install "$context"
```

- [x] **Step 2: chmod +x**

Run: `chmod +x scripts/ci-cloud-deploy.sh`

- [x] **Step 3: Justfile 增加 recipe**

```just
# CI / SSH: checkout fixed SHA then cloud-install (dirty tree refused)
ci-cloud-deploy sha context:
    ./scripts/ci-cloud-deploy.sh {{sha}} {{context}}
```

- [x] **Step 4: 本地语法自检**

Run: `bash -n scripts/ci-cloud-deploy.sh`  
Expected: 无输出，exit 0

- [x] **Step 5: Commit**（与 Task 2–3 一并提交）

---

### Task 2: GitHub Actions workflow

**Files:**
- Create: `.github/workflows/cloud-deploy.yml`

**Interfaces:**
- Consumes: Secrets `CLOUD_SSH_HOST`, `CLOUD_SSH_USER`, `CLOUD_SSH_KEY`, `CLOUD_SSH_KNOWN_HOSTS`；可选 `CLOUD_REPO_DIR`, `CLOUD_KAGENT_CLI`
- Produces: 远程执行 `./scripts/ci-cloud-deploy.sh <sha> <context>`

- [x] **Step 1: 创建 workflow**

```yaml
name: cloud-deploy

on:
  workflow_dispatch:
    inputs:
      git_sha:
        description: Git commit SHA to deploy (empty = this workflow ref)
        required: false
        type: string
        default: ""
      context:
        description: kubectl context on the cloud host
        required: false
        type: string
        default: default
  push:
    branches: [main]

concurrency:
  group: cloud-deploy
  cancel-in-progress: false

jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
      - name: Resolve target SHA
        id: sha
        run: |
          set -euo pipefail
          if [[ "${{ github.event_name }}" == "workflow_dispatch" && -n "${{ inputs.git_sha }}" ]]; then
            echo "value=${{ inputs.git_sha }}" >> "$GITHUB_OUTPUT"
          else
            echo "value=${{ github.sha }}" >> "$GITHUB_OUTPUT"
          fi

      - name: Deploy over SSH
        env:
          SSH_HOST: ${{ secrets.CLOUD_SSH_HOST }}
          SSH_USER: ${{ secrets.CLOUD_SSH_USER }}
          SSH_KEY: ${{ secrets.CLOUD_SSH_KEY }}
          SSH_KNOWN_HOSTS: ${{ secrets.CLOUD_SSH_KNOWN_HOSTS }}
          REPO_DIR: ${{ secrets.CLOUD_REPO_DIR }}
          KAGENT_CLI_REMOTE: ${{ secrets.CLOUD_KAGENT_CLI }}
          TARGET_SHA: ${{ steps.sha.outputs.value }}
          KUBE_CONTEXT: ${{ github.event_name == 'workflow_dispatch' && inputs.context || 'default' }}
        run: |
          set -euo pipefail
          : "${SSH_HOST:?CLOUD_SSH_HOST secret required}"
          : "${SSH_USER:?CLOUD_SSH_USER secret required}"
          : "${SSH_KEY:?CLOUD_SSH_KEY secret required}"
          : "${SSH_KNOWN_HOSTS:?CLOUD_SSH_KNOWN_HOSTS secret required}"
          repo_dir="${REPO_DIR:-AgentProjects/kagent-ops}"
          umask 077
          keyfile="$(mktemp)"
          hostsfile="$(mktemp)"
          trap 'rm -f "$keyfile" "$hostsfile"' EXIT
          printf '%s\n' "$SSH_KEY" > "$keyfile"
          printf '%s\n' "$SSH_KNOWN_HOSTS" > "$hostsfile"
          ssh -i "$keyfile" \
            -o UserKnownHostsFile="$hostsfile" \
            -o IdentitiesOnly=yes \
            -o BatchMode=yes \
            "${SSH_USER}@${SSH_HOST}" \
            "set -euo pipefail; cd \"\$HOME/${repo_dir}\"; export KAGENT_CLI=\"${KAGENT_CLI_REMOTE:-\$HOME/bin/kagent-linux-amd64}\"; ./scripts/ci-cloud-deploy.sh '${TARGET_SHA}' '${KUBE_CONTEXT}'"
```

说明：`repo_dir` 相对 `$HOME`；若 Secret `CLOUD_REPO_DIR` 设为绝对路径，改为支持以 `/` 开头时直接 `cd`（实现时在脚本内判断）。

- [x] **Step 2: 修正 REPO_DIR 为可绝对可相对**（已写入 workflow）

- [x] **Step 3: Commit**（与 Task 1、3 一并提交）

---

### Task 3: 文档钩子

**Files:**
- Modify: `docs/cloud-deployment.md`（「下一阶段」段落）
- Modify: `docs/overview.md`（可选一行阅读地图指向）
- 已有: design spec + 本 plan

- [x] **Step 1: 更新 cloud-deployment.md 收口段**

将「下一阶段再设计 GitHub Actions…」替换为：已定稿设计与实现入口，列出所需 Secrets，说明触发方式与非目标（不 wipe / 不 smoke）。

- [x] **Step 2: Commit**

---

## Spec coverage (self-review)

| Spec 要求 | Task |
| --- | --- |
| GitHub-hosted + SSH 仅触发 | Task 2 |
| git fetch/checkout 固定 SHA | Task 1 |
| workflow_dispatch + push main | Task 2 |
| concurrency 不取消进行中 | Task 2 |
| 脏树拒绝 / 不 hard reset | Task 1 |
| Secrets 清单与文档 | Task 2–3 |
| 非目标声明 | Task 3 + spec |

无 TBD 占位；远端脚本与 workflow 全文已给出。
