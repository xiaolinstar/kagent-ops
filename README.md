# kagent-ops：AI 运维基线配置仓

仓库版本 **v0.11.0**，见 [VERSION](VERSION) 和 [发布记录](CHANGELOG.md)。上游 **kagent 1.0.1** 的部署/运维配置（非上游源码）；本地 kind 与云端/WSL k3s 共用平台配置，业务采集使用独立环境 profile。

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

## 业务观测与当前边界

平台监控使用 `just monitoring-platform`。本地 party-helper API/Realtime、DrinkZen API 指标已接入，使用 `just monitoring-local-business` 恢复采集；见 [本地采集说明](docs/local-business-metrics.md)。云端使用独立 `tencent.yaml` profile，当前五个业务 HTTPS 健康目标已验收，生产业务 metrics 仍待认证凭据交付和接入验收，不能复用本地地址或 Token。

业务集群 Kubernetes 诊断、日志、Grafana MCP 和通知继续后置。Agent 查询边界与改进顺序见 [指标审查](docs/metrics-audit-2026-12-12.md)。

镜像拉取架构见 [image-pull-architecture.md](docs/image-pull-architecture.md)。

P0 基线收口及 P1 腾讯云业务预填配置、验收入口见 [本轮交付记录](docs/p0-p1-delivery-2026-12-06.md)。
