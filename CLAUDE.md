# 项目协作说明

本仓库是 kagent 的部署和运维配置仓库，不是上游源码。概念与依赖总览见 `docs/overview.md`。

- 操作边界：本项目仅管理 kagent、运维侧可观测组件与采集配置。不得直接修改或干预 drinkzen、party-helper 等业务项目及其主机授权、部署、网络或应用代码；业务侧前置要求应列举或生成交接提示词，由对应项目执行。本项目不再通过业务机 SSH 实施采集通道。

- 当前基线：kagent/CRD/CLI **1.0.1**，Substrate/PodCertificate **1.0.1**。
- gVisor 过渡基线：安装后强制 **`platform=ptrace`**（WSL/ECS 上 systrap 假 OOM；无需 `/dev/kvm`）。见 `docs/todo-upstream-gvisor-platform.md`；`just gvisor-ptrace` 可重打补丁。上游修好 systrap 后改回默认。
- 本地目标 context：kind-kagent；云端 / 本机 WSL 为独立 k3s context，见 `docs/cloud-deployment.md` 与 `deploy/cloud/`（仅环境附录）。
- docker-desktop 是独立集群；本地操作必须显式指定 context，不修改 current-context。
- 运维入口：根目录 `Justfile`（`just --list` / `just local-up` / `just cloud-install <ctx>` / `just wipe <ctx>`）；权限：`just check-readonly`；镜像模式：`just check-mode`（Mirror 优先，见 `docs/image-pull-architecture.md`）。
- **共用配置：** `kagent-config/helm/values.yaml`、`kagent-install-config.yaml`、`kagent-config/crds/agents.yaml`、`kagent-config/crds/harness.yaml`（多架构 Harness）。
- default-model-config 由 Helm 生成，避免另建同名清单。
- DeepSeek：外部 Secret `kagent-deepseek-runtime`；values **不设** `apiKey`；`just ensure-secret` 优先复用集群已有 Secret。
- sre-readonly 仅诊断 `kagent` 命名空间；不接入写操作或跨集群权限。
- 旧 API 清单：`kagent-config/legacy/`（禁止 apply）；旧文档已移除，需要时查 git 历史。
- 平台监控试点：`just monitoring-platform <ctx>`（GitHub 拉 Chart 失败时设 `MONITORING_CHART=` 本地 tgz）；业务 `kagent-config/monitoring/probes/` 等后置，勿与只读基线混用。
- 试用 Agent：`sre-readonly`、`platform-readonly`、`metrics-readonly`（共用 `harness.yaml`）；旧 `crds/agents/*` 草稿禁止 apply。
- Secret 不得打印、写入报告或提交；不要用强制覆盖/删除 Secret 解决 Helm 冲突。
- 更新使用完整基线 values 与 `--reset-values`（Helm 4 加 `--server-side=false`）；真实凭证仅在 `kagent-deepseek-runtime`。
- 以带日期实测与 overview 为准；控制面仅回环 port-forward；DeepSeek 出公网。
- 镜像三通道：A containerd（Mirror，清单保留 ghcr.io/docker.io）、B atelet（Harness 可达引用）、C Helm OCI（南大 repository）；勿对路径 A 做 hostname rewrite。
- atelet 的 pause 需可达引用（见 `deploy/cloud/sandboxconfig-pause.patch.yaml`）；节点 mirror 不加速通道 B。
