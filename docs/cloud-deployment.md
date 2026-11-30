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

### gVisor：`platform=kvm`（本迭代 ops 基线）

Linux k3s（WSL / 云 Ubuntu）上默认 **systrap** 常导致 Agent `GoldenActorCrashed`（worker 误报 `creating process: out of memory`）。本仓库在节点有 `/dev/kvm` 时，由 `cloud-install` 调用 `scripts/apply-gvisor-platform-kvm.sh` 强制 `runsc --platform=kvm`，并申请 `ate.dev/kvm`。

```bash
ls -l /dev/kvm                    # 云主机需嵌套虚拟化或裸金属
./scripts/smoke-gvisor-host.sh    # 可选：sudo 对比 systrap vs kvm
```

上游可配置 platform 的跟进见 [todo-upstream-gvisor-platform.md](todo-upstream-gvisor-platform.md)。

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
