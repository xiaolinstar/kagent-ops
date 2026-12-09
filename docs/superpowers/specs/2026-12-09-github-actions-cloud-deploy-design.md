# GitHub Actions 云端部署

**状态：** 已实现（workflow + `ci-cloud-deploy.sh`；待配置 Secrets 后首跑验收）  
**日期：** 2026-12-09  
**相关：** [cloud-deployment.md](../../cloud-deployment.md)、[overview.md](../../overview.md)、[image-pull-architecture.md](../../image-pull-architecture.md)、[plan](../plans/2026-12-09-github-actions-cloud-deploy.md)

## 背景

云端 ECS（k3s）已完成 kagent/Substrate **1.0.1** 手工安装与验收（见 [cloud-deployment.md](../../cloud-deployment.md) 2026-12-09 记录）。本仓尚无自动部署 workflow。目标是用 GitHub Actions 在**已就绪**云机上按固定 Git 提交同步配置并执行既有 `just cloud-install`，而非重建集群或改镜像拉取架构。

## 决策

| 项 | 选择 |
| --- | --- |
| Runner | GitHub-hosted |
| 配置交付 | 云机已有 clone；`git fetch` + `checkout <sha>`（远端 `github.com/xiaolinstar/kagent-ops`） |
| SSH 角色 | **仅触发**远端脚本；不 scp 整仓；不打 ORAS/配置制品包 |
| 制品边界 | 仅 Container Image、Helm Chart、CLI 二进制为制品；本仓 YAML/Just/scripts 走 Git |
| 触发 | `workflow_dispatch`（可指定 SHA）+ `push` 到 `main` |
| 并发 | `concurrency` 组 `cloud-deploy`，`cancel-in-progress: false` |
| 安装入口 | 既有 `just cloud-install <context>`（含平台验收 `verify-platform`） |
| 失败处理 | job 失败即停；**不**自动回滚、**不**自动 wipe；回滚 = 再部署上一 SHA |

镜像与 Helm **由本仓配置钉住**：云机 checkout 到某 SHA 后，按该提交内的 YAML 去拉对应制品。Actions **不构建**上游 Image/Chart。

| 制品 | 本仓控制点 | 实际拉取 |
| --- | --- | --- |
| Helm（kagent 等） | `kagent-install-config.yaml` 的 `repository` / `version` | 通道 C：南大 OCI 或 `artifacts/helm` |
| 平台镜像（路径 A） | `kagent-config/helm/values.yaml` 等（保留 `ghcr.io`/`docker.io`） | 节点 `registries.yaml` mirror |
| ADK（路径 B） | `kagent-config/crds/harness.yaml` | atelet 直拉南大引用 |
| CLI | `deploy/cloud/cli.sha256` | 云机预置路径；安装时校验 |

## 非目标

- self-hosted runner
- 将本仓配置打包为 GHCR/ORAS 制品
- 自动 `wipe`、裸机/k3s 初始化
- 模型 `just smoke`（需额外授权与 port-forward）
- 业务 Probe / 值班通知 / 整机恢复演练
- 改 Mirror 优先或路径 A hostname 策略
- 将 DeepSeek API Key 放入 GitHub Secrets（继续集群外 `kagent-deepseek-runtime`）

## 架构

```text
workflow_dispatch | push main
  → GitHub-hosted runner
      → SSH（Secrets：主机、用户、密钥、known_hosts）
          → 云机 scripts/ci-cloud-deploy.sh <sha> <context>
              → git fetch + checkout <sha>（detached）
              → export KAGENT_CLI=…（预置 Linux CLI）
              → just cloud-install <context>
                  → Helm / 镜像按本仓 YAML
                  → verify-platform
```

## 组件

1. **`.github/workflows/cloud-deploy.yml`**  
   - 解析目标 SHA（dispatch 的 `git_sha` 或 `github.sha`）  
   - `context` 默认 `default`  
   - 单 job：装配 SSH → 远程执行 `ci-cloud-deploy.sh`

2. **`scripts/ci-cloud-deploy.sh`**  
   - 参数：`<git_sha> <kubectl-context>`  
   - 在仓库根目录运行；拒绝脏工作树（未提交改动）以免覆盖现场手工修改而不自知  
   - `git fetch origin`，`git checkout --detach <sha>`  
   - 校验 `KAGENT_CLI`（默认 `$HOME/bin/kagent-linux-amd64`）  
   - `just cloud-install <context>`

3. **GitHub L2（dev-standards platform / `SERVER_*`）**  
   - Secrets：`SERVER_HOST`、`SERVER_USER` + **`SERVER_PASSWORD`（默认）或 `SERVER_SSH_KEY`**；`SERVER_SSH_KNOWN_HOSTS` 可选  
   - Variables（可选）：`SERVER_REPO_DIR`、`SERVER_KAGENT_CLI`、`SERVER_KUBE_CONTEXT`  
   - Workflow：`appleboy/ssh-action`（与 gateway 一致）  
   - 本地 IaC：`~/.config/xiaolinstar/kagent-ops/github/{variables,secrets}.env` → `sync.sh env sync-github --project kagent-ops`

## 验收标准（本设计落地后）

1. 手动 `workflow_dispatch` 指定已存在的 SHA，云机 checkout 该 SHA 并完成 `cloud-install` + 平台验收，Actions 显示成功。  
2. 并发第二次部署排队或拒绝并行（不取消进行中的第一次）。  
3. 验收失败时 workflow 失败；集群不自动 wipe。  
4. 文档：`cloud-deployment.md` 指向本设计与实现 plan；Secrets 清单可运维配置。

## 风险与缓解

| 风险 | 缓解 |
| --- | --- |
| 云机 `git fetch` 失败 | 前置条件：云机可访问本仓库；失败则 job 失败，人工按 12-09 bundle 例外处理 |
| 脏工作树阻断部署 | 脚本显式失败并提示；禁止 CI 静默 `reset --hard`（避免抹掉未备份现场改动） |
| SSH 密钥泄露 | 仅存 GitHub Secrets；最小权限用户；known_hosts 钉死 |
| main 误推即部署 | 保留 dispatch；可用分支保护；必要时去掉 `push` 触发 |

## 落地顺序

1. 本文定稿  
2. 实现 plan：`docs/superpowers/plans/2026-12-09-github-actions-cloud-deploy.md`  
3. 实现 workflow、远端脚本、文档钩子  
