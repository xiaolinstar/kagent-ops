# kagent-ops：AI 运维基线配置仓

**kagent 1.0.1** 的部署/运维配置（非上游源码）。**一套业务配置**覆盖本地 kind 与云端/WSL k3s；环境差异见云端附录。

**先读：[概念与依赖](docs/overview.md)** · [文档索引](docs/README.md)

## 环境

| 环境 | 说明 |
| --- | --- |
| 本地 kind | `kind-kagent`；`just local-up` |
| 云端 / WSL k3s | 专用 context；[云端附录](docs/cloud-deployment.md)；`just cloud-install <ctx>` |

运维入口用 **just**（`just --list`）。脚本显式指定 context，不改 current-context。

## 唯一配置入口

- Helm：`kagent-config/helm/values.yaml`
- 安装器：`kagent-install-config.yaml`
- Agent / Harness：`kagent-config/crds/agents.yaml`、`harness.yaml`
- 版本：kagent **1.0.1**；Substrate / PodCertificate **1.0.1**
- gVisor：过渡强制 **`platform=ptrace`**（WSL/ECS systrap 不通；见 [上游待办](docs/todo-upstream-gvisor-platform.md)）
- DeepSeek：外部 Secret `kagent-deepseek-runtime`（`just ensure-secret`；values 不设 `apiKey`）
- 旧 API 清单：`kagent-config/legacy/`（禁止 apply）

## 本地 kind

```bash
just check-mode
just local-up
just verify
```

## 云端 / WSL k3s

```bash
export KAGENT_CLI=/绝对路径/kagent-linux-amd64   # 校验 deploy/cloud/cli.sha256
just wipe "$KAGENT_CONTEXT"                      # 干净重装前；默认备份 DeepSeek Secret
just ensure-secret "$KAGENT_CONTEXT"             # 有 Secret 则复用，无需再贴 Key
just cloud-install "$KAGENT_CONTEXT"
```

镜像加速、pause 补丁、gVisor 等见 [docs/cloud-deployment.md](docs/cloud-deployment.md)。

## 本阶段不做

业务集群 Kubernetes 诊断尚待接入。平台监控使用 `just monitoring-platform`；P1 腾讯云健康探测与私网指标配置使用 `just monitoring-business`，现场连通性仍需验收。

镜像拉取架构见 [image-pull-architecture.md](docs/image-pull-architecture.md)。

P0 基线收口及 P1 腾讯云业务预填配置、验收入口见 [本轮交付记录](docs/p0-p1-delivery-2026-12-06.md)。
