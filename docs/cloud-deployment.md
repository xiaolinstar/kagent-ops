# 云端 / WSL k3s 环境附录

业务配置与本地**共用**（见 [overview.md](overview.md)）：`kagent-install-config.yaml`、`kagent-config/helm/values.yaml`、`kagent-config/crds/agents.yaml`、`kagent-config/crds/harness.yaml`。本文只补 **k3s / 国内网络** 差异。

基线：kagent **1.0.1**，Substrate / PodCertificate **1.0.1**，Kubernetes **1.37.x**。升级采用 **wipe 后重装**（`just wipe <ctx>`），勿从 alpha13 热升。

## 0. 现场核对

```bash
uname -m; nproc; free -h; df -h
kubectl version; kubectl get nodes -o wide
kubectl get storageclass
```

工具：kubectl、Helm 3/4、Ruby、已校验的 Linux CLI（[cli.sha256](../deploy/cloud/cli.sha256)）。

## 1. 镜像加速（环境层）

**Mirror 优先**（见 [image-pull-architecture.md](image-pull-architecture.md)）：路径 A 清单保留 `docker.io` / `ghcr.io`，由 k3s `registries.yaml` 转发。

```bash
sudo cp deploy/cloud/registries.yaml.example /etc/rancher/k3s/registries.yaml
sudo systemctl restart k3s
```

通道 B（atelet）不读该文件。ADK 见 Harness 南大引用 + `GODEBUG=http2client=0`。Substrate **1.0.1** 的 `SandboxConfig` 已无 `spec.pauseImage`（pause 随 sandbox assets）；旧 patch 仅在 CRD 仍有该字段时才会 apply。

### gVisor：过渡 `platform=ptrace`

WSL 与云 ECS 上默认 **systrap** 目前都会假 OOM（`creating process: out of memory`）。本迭代 **`cloud-install` 在 Helm 之后强制 `runsc --platform=ptrace`**（无需 `/dev/kvm`），优先把 Agent 跑起来；性能/安全与上游 systrap 修复见 [todo-upstream-gvisor-platform.md](todo-upstream-gvisor-platform.md)。

```bash
just cloud-install <ctx>
# 若 ate-controller 冲掉 worker 补丁：
just gvisor-ptrace
kubectl -n kagent logs deploy/kagent-default --tail=30 | grep Platform   # 期望 ptrace
```

## 2. DeepSeek Secret（可迁移）

**不要**把 Key 写进 Helm values（勿设 `apiKey`）。优先复用：

```bash
export KAGENT_CONTEXT=你的k3s-context
just ensure-secret "$KAGENT_CONTEXT"
# 若集群无 Secret：export DEEPSEEK_API_KEY=... 或提供 gitignore 的 deepseek-secret.yaml
```

`just wipe` 默认把现有 Secret 备份到 `.local/`（gitignore），重装后 `ensure-secret` 可从备份恢复。

若 CLI `install` 与手建 Secret 冲突：**勿删 Secret**，继续走脚本里的 `helm upgrade --reset-values -f values.yaml`。

## 3. 安装

```bash
export KAGENT_CLI=/绝对路径/kagent-linux-amd64
just wipe "$KAGENT_CONTEXT"          # 可选：干净重装
just ensure-secret "$KAGENT_CONTEXT"
just cloud-install "$KAGENT_CONTEXT"
```

## 4. 访问

```bash
kubectl -n kagent port-forward svc/kagent-ui 8080:8080 --address 127.0.0.1
kubectl -n kagent port-forward svc/kagent-controller 18083:8083 --address 127.0.0.1
```

**勿公网暴露**（insecure）。

## 5. 命名空间

| NS | 作用 |
| --- | --- |
| `kagent` | 控制面、Agent、PG |
| `ate-system` | Substrate / atelet / rustfs |
| `podcertificate-controller-system` | 证书 |
| `kube-system` | k3s 系统组件 |

弱网可 `just cache-charts`；在线以南大 OCI 为主。

## 2026-12-09 云端 SSH 执行记录

目标为 `xiaolin@118.145.130.183`。现场核查发现服务器已有 Kubernetes v1.37.2+k3s1 和 kagent/Substrate 1.0.1，并非空白主机，因此本次未创建集群、未执行 wipe。

- Ubuntu 24.04，8 vCPU，约 16GiB 内存；根盘 40GiB，部署后可用约 16GiB。
- 仓库从干净的 `97665d3` 快进至已验收提交 `88feef3`。通过增量 Git bundle 与已校验 Chart 缓存传输，避免依赖云机访问 GitHub/OCI 下载材料。
- Linux amd64 CLI 摘要与 `deploy/cloud/cli.sha256` 一致，路径为 `/home/xiaolin/bin/kagent-linux-amd64`。
- 保留既有 PostgreSQL、RustFS 数据与 DeepSeek Secret。Grafana 通过非 root 临时迁移 Pod 完成在线 SQLite 一致性备份/完整性检查，再迁移到 1Gi PVC，保留 19 个面板。临时迁移 Pod 已删除。
- 复用原 Grafana 凭证至外部 Secret，确认账号为 admin/admin，符合当前测试环境偏好。Alertmanager 保持停用，相关无效数据源及连接告警移除。
- 执行 `scripts/cloud-install.sh default` 成功；三个 Agent Ready，RBAC、ptrace、Prometheus 实际采集检查通过。
- 获用户明确授权后，云端模型回答、SRE/平台 Pod 查询、Prometheus 查询全部通过严格验收，无额外工具调用。原始回执保留在云机 `.local/cloud-deploy-20261209/`，不提交 Git。

本次未验证整机重启恢复、业务 metrics 或值班通知；根盘余量需要持续关注，正式扩大采集前规划磁盘容量。

### 在这台已就绪的云机重复执行

```bash
ssh xiaolin@118.145.130.183
cd ~/AgentProjects/kagent-ops
export KAGENT_CLI="$HOME/bin/kagent-linux-amd64"
just cloud-install default
```

该流程会协调配置并运行平台验收；模型测试另行使用 `just smoke`，需保持 Controller API 转发并取得相应运维数据外发授权。以上命令以本机已具备的 k3s/证书 API/工具为前提，不是裸机系统初始化脚本。

### 从本地通过 SSH 访问（分别保持两个终端运行）

```bash
# 云端 kagent UI：http://localhost:18080/
ssh -o ExitOnForwardFailure=yes -L 127.0.0.1:18080:127.0.0.1:18080 \
  xiaolin@118.145.130.183 \
  'kubectl --context default -n kagent port-forward svc/kagent-ui 18080:8080 --address 127.0.0.1'

# 云端 Grafana：http://localhost:13180/，当前测试账号 admin/admin
ssh -o ExitOnForwardFailure=yes -L 127.0.0.1:13180:127.0.0.1:13180 \
  xiaolin@118.145.130.183 \
  'kubectl --context default -n monitoring port-forward svc/monitoring-grafana 13180:80 --address 127.0.0.1'
```

端口与本地 kind 的 8080/31080 区分；隧道关闭后本地入口随之关闭，Pod 重建后需重启对应转发。不需要开放云安全组中的 kagent/Grafana 公网端口。

### 本轮收口

用户已完成云端页面查验并确认效果。按要求关闭本次建立的 18080/13180 SSH 隧道及对应转发进程；关闭访问隧道不会停止云端工作负载。kagent/Substrate 运行基线保持 1.0.1（配置提交 88feef3），本轮后续仅更新部署记录。

### GitHub Actions 云端部署

设计与实现见 [github-actions-cloud-deploy-design](superpowers/specs/2026-12-09-github-actions-cloud-deploy-design.md) 与 [plan](superpowers/plans/2026-12-09-github-actions-cloud-deploy.md)。Workflow：`.github/workflows/cloud-deploy.yml`（`workflow_dispatch` + `push` `main`）；云机 `git fetch`/`checkout` 固定 SHA 后执行 `just ci-cloud-deploy`（脏工作树拒绝；不 wipe；不含模型 smoke）。

L2 对齐 dev-standards（ADR-0009 **platform** / 仓库级 `SERVER_*`）。键名与同步见 [docs/env/README.md](env/README.md)。

```bash
~/AgentProjects/dev-standards/scripts/sync.sh env init-github-env --project kagent-ops
# 编辑 ~/.config/xiaolinstar/kagent-ops/github/{variables,secrets}.env
~/AgentProjects/dev-standards/scripts/sync.sh env sync-github --project kagent-ops --dry-run
~/AgentProjects/dev-standards/scripts/sync.sh env sync-github --project kagent-ops
```

| 类型 | 键 | 说明 |
| --- | --- | --- |
| Secret | `SERVER_HOST` / `SERVER_USER` | SSH 目标 |
| Secret | `SERVER_PASSWORD` | **默认**（与 gateway 相同；账号密码登录） |
| Secret | `SERVER_SSH_KEY` | 可选替代；本地用 `SERVER_SSH_KEY_FILE` 同步 |
| Secret | `SERVER_SSH_KNOWN_HOSTS` | 可选；密码模式不需要 |
| Variable | `SERVER_REPO_DIR` / `SERVER_KAGENT_CLI` / `SERVER_KUBE_CONTEXT` | 可选 |

DeepSeek 等业务密钥仍为 L3，不进 Actions。业务指标、整机恢复演练及值班通知继续后置。

## 部署前检查门禁（2026-12-10）

`cloud-deploy` 先运行独立的 check job，通过后 deploy job 才读取 SSH 凭证并连接服务器。手动 SHA 经环境变量传入，必须为完整的 40 位十六进制提交 ID；context 禁止换行/选项注入及本地集群名称。SSH 入口也重复校验提交格式和实际解析结果。

检查代码来自 workflow 本身的版本，待部署内容单独 checkout，因此仍可验证并回退到早于 ci-check.sh 的历史提交。门禁执行 Shell/Ruby 语法、镜像模式、回归测试、业务配置渲染及固定版本 Helm 渲染；GitHub runner 通过官方公共仓获取验证用 Chart，不改变云端的镜像/Chart 源策略。运行入口：`just check-ci`。

## 分阶段业务验收与演练

- `just check-business-health default`：仅验收五个健康目标，明确不代表业务 metrics 已接入。
- `just check-business default`：完整业务指标验收；没有 metrics 入口时仍返回 2，不误报完成。
- `just check-backup-restore default`：源运维 PostgreSQL 只读逻辑备份，在无 Service、无账号挂载、网络隔离的临时数据库中恢复，按备份 COPY 数据核对表行数并清理临时 namespace。备份包含平台内部数据，保留在云机私有 `.local/recovery/`，不打印、不提交 Git。已实测恢复 2 个数据库、41 张数据表。
- `just check-alerts default`：在 kagent 中仅创建两个受限的 `ops-drill-*` 临时 Pod，验证真实 OOM/重启规则触发及删除后恢复。测试会暂时产生预期告警，Alertmanager 仍保持停用，不修改任何已有业务 Pod。

上述逻辑恢复不覆盖 RustFS、Kubernetes 身份池和整机恢复。整机重启目前因 SSH 用户没有非交互 sudo 权限而未执行，需独立的维护权限及停机安排。恢复演练保留原始 postgres bootstrap 身份以兼容 PostgreSQL 18 的 GRANTED BY/ADMIN OPTION 语义，原始角色备份不含角色密码且保持不变。
