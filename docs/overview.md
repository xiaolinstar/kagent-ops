# 概念、依赖与阅读地图

本仓库是 **kagent 运维配置仓**（非上游源码）。现行基线：kagent / CLI **1.0.1**，Substrate / PodCertificate **1.0.1**。gVisor 过渡为 **`platform=ptrace`**（WSL/ECS 上 systrap 假 OOM；见 [todo-upstream-gvisor-platform](todo-upstream-gvisor-platform.md)），上游修好后改回 systrap。

**一套业务配置，两处环境附录：** Agent / Harness / Helm / 安装器版本钉扎共用；仅集群形态、CLI 二进制、镜像加速方式因环境而异。

## 建议阅读顺序

1. 本文  
2. [镜像拉取架构（Mirror 优先）](image-pull-architecture.md) — **当前模式真相源**  
3. [架构](architecture.md)  
4. 根目录 [README.md](../README.md)（本地）  
5. [云端部署](cloud-deployment.md)（ECS / k3s 环境附录；含 GitHub Actions）  
6. [阶段 1 验收](stage1-acceptance-2026-10-26.md)  
7. [GitHub Actions 云端部署设计](superpowers/specs/2026-12-09-github-actions-cloud-deploy-design.md)  
8. 改 Agent：[development.md](development.md)、[AGENT-CREATION-GUIDE.md](../AGENT-CREATION-GUIDE.md)

协作红线：[CLAUDE.md](../CLAUDE.md)。**平台监控试点**：`just monitoring-platform <ctx>`（`kagent`/`ate-system`）；业务 drinkzen/party-helper 监控仍后置。

## 核心概念

```text
你（浏览器 / CLI）→ 仅 127.0.0.1 port-forward（insecure）
  → kagent：controller / ui / tools / PG / ModelConfig(Helm)
  → Agent sre-readonly + Harness sre-readonly（同一份清单）
  → ate-system：atelet / WorkerPool+gVisor / rustfs
  → DeepSeek ← Secret kagent-deepseek-runtime
```

| 名词 | 含义 |
| --- | --- |
| **Agent** | 提示词与工具白名单（`sre-readonly` / `platform-readonly` / `metrics-readonly`） |
| **Harness** | 运行时镜像、WorkerPool、快照位置、`GODEBUG` |
| **atelet** | 自建 Image cache 拉 ADK、打 golden snapshot |
| **只读边界** | 仅诊断 `kagent` 命名空间 |

## 通用配置入口（唯一）

| 用途 | 路径 |
| --- | --- |
| Helm | `kagent-config/helm/values.yaml` |
| 安装器 | `kagent-install-config.yaml`（本地与云端共用） |
| Agent | `kagent-config/crds/agents.yaml` |
| Harness | `kagent-config/crds/harness.yaml`（南大源 + **多架构** digest `d3b1151d...` + `GODEBUG`） |
| Secret | `kagent-deepseek-runtime`（外部；`just ensure-secret`；Helm 不设 `apiKey`） |
| 入口 | 根目录 `Justfile`（`just --list`）；薄脚本在 `scripts/` |

`kagent-config/crds/agents/` 下其它 Agent 未纳入首期。

## 拉镜像：Mirror 优先 + 三条通道

**当前生效：Mirror 优先**（本地与云端相同）。完整对比、例外与门禁见 [image-pull-architecture.md](image-pull-architecture.md)。

| 通道 | 谁拉 | 怎么配 | 典型对象 |
| --- | --- | --- | --- |
| **A. containerd** | kubelet | 清单保留 `ghcr.io`/`docker.io`；kind：[kind-registry-mirror.md](kind-registry-mirror.md)；k3s：`deploy/cloud/registries.yaml.example` | pause、postgres、rustfs、控制面、worker、atelet 自身 |
| **B. atelet** | atelet Image cache | Harness `workload.image`（可达引用，当前南大）+ `GODEBUG=http2client=0` | **golang-adk** |
| **C. Helm OCI** | 运维机 Helm/CLI | 南大 `oci://` 网络为主；`artifacts/helm` 仅离线/缓存 | Chart 包 |

`ctr` 只喂 A，不喂 B。节点 mirror **不**加速 B/C。模式声明：`kagent-config/image-pull-mode.yaml`；检查：`just check-mode`。

## 环境差异（附录，不是第二套业务）

| 项 | 本地 kind | 云端 k3s |
| --- | --- | --- |
| Context | `kind-kagent` | 专用 ECS context（非 kind/docker-desktop） |
| 节点架构 | 多为 arm64 | 多为 amd64（Harness 多架构兼容两者） |
| CLI | `kagent-darwin-arm64`（gitignore） | `kagent-linux-*` + `deploy/cloud/cli.sha256` |
| gVisor | 环境已通 | 须自装 runsc + RuntimeClass `gvisor` |
| 镜像加速（路径 A） | kind `certs.d` hosts.toml（Mirror） | `/etc/rancher/k3s/registries.yaml`（Mirror） |
| 模型 / Secret | 同一约定 | 同一约定 |
