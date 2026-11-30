# 项目协作说明

本仓库是 kagent 的部署和运维配置仓库，不是上游源码。概念与依赖总览见 `docs/overview.md`。

- 当前基线：kagent/CRD/CLI **1.0.1**，Substrate/PodCertificate **1.0.1**。
- Linux k3s（WSL/云）：gVisor 使用 **`runsc --platform=kvm`**（`scripts/apply-gvisor-platform-kvm.sh`，需 `/dev/kvm`）；默认 systrap 会 golden 失败。上游跟进见 `docs/todo-upstream-gvisor-platform.md`。
- 本地目标 context：kind-kagent；云端 / 本机 WSL 为独立 k3s context，见 `docs/cloud-deployment.md` 与 `deploy/cloud/`（仅环境附录）。
- docker-desktop 是独立集群；本地操作必须显式指定 context，不修改 current-context。
- 运维入口：根目录 `Justfile`（`just --list` / `just local-up` / `just cloud-install <ctx>` / `just wipe <ctx>`）；权限：`just check-readonly`；镜像模式：`just check-mode`（Mirror 优先，见 `docs/image-pull-architecture.md`）。
- **共用配置：** `kagent-config/helm/values.yaml`、`kagent-install-config.yaml`、`kagent-config/crds/agents.yaml`、`kagent-config/crds/harness.yaml`（多架构 Harness）。
- default-model-config 由 Helm 生成，避免另建同名清单。
- DeepSeek：外部 Secret `kagent-deepseek-runtime`；values **不设** `apiKey`；`just ensure-secret` 优先复用集群已有 Secret。
- sre-readonly 仅诊断 `kagent` 命名空间；不接入写操作或跨集群权限。
- 旧 API 清单：`kagent-config/legacy/`（禁止 apply）；旧文档已移除，需要时查 git 历史；监控目录本阶段未部署。
- Secret 不得打印、写入报告或提交；不要用强制覆盖/删除 Secret 解决 Helm 冲突。
- 更新使用完整基线 values 与 `--reset-values`（Helm 4 加 `--server-side=false`）；真实凭证仅在 `kagent-deepseek-runtime`。
- 以带日期实测与 overview 为准；控制面仅回环 port-forward；DeepSeek 出公网。
- 镜像三通道：A containerd（Mirror，清单保留 ghcr.io/docker.io）、B atelet（Harness 可达引用）、C Helm OCI（南大 repository）；勿对路径 A 做 hostname rewrite。
- atelet 的 pause 需可达引用（见 `deploy/cloud/sandboxconfig-pause.patch.yaml`）；节点 mirror 不加速通道 B。
