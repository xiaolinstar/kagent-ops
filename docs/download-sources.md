# 国内云环境下载源与迁移

> **附录：** 服从 [image-pull-architecture.md](image-pull-architecture.md) 的 **Mirror 优先**。  
> 路径 A 加速靠节点 mirror，不靠把业务镜像改写成镜像站 hostname。本文记录可达性实测与迁移打包。

本项目使用共享的 kagent-install-config.yaml 管理安装器 Helm 仓库与版本，kagent-config/helm/values.yaml 管理平台镜像，kagent-config/crds/harness.yaml 管理 Agent 运行时镜像。2026-11-29 完成以下检查，测试位置为开发机，云服务器仍需复测。

## 已采用的入口

| 用途 | 通道 | 配置 | 验证 |
| --- | --- | --- | --- |
| kagent / CRD Chart | C | oci://ghcr.nju.edu.cn/kagent-dev/kagent/helm/ | 开发机再次 pull 成功（~1.3s/包）；与官方 GHCR digest 一致 |
| Substrate / CRD / PodCertificate Chart | C | oci://ghcr.nju.edu.cn/kagent-dev/substrate/helm/ | 同上 |
| 平台 GHCR 镜像（路径 A） | A | 清单保留 `ghcr.io`；节点 mirror → 南大等 | 见 kind / k3s 附录；registry-check 中的「改写 hostname」为历史试验，非现行规范 |
| ADK（路径 B） | B | Harness → ghcr.nju.edu.cn | atelet 不读节点 mirror |
| PostgreSQL / RustFS（路径 A） | A | 清单保留上游名；mirror → docker.1ms.run 等 | DaoCloud 为候选备用 endpoint |
| DeepSeek 模型 | — | https://api.deepseek.com/v1 | 先前无凭证请求返回 401，真实调用需携带模型配置验收 |

OCI repository 在安装器中填写目录，安装器会追加 chart 名称。Helm pull **不**经过 containerd 或 Docker daemon 的镜像加速配置。

**Helm 策略：** 在线以南大 OCI 网络为主；`artifacts/helm` 与根目录 tgz 仅离线/CI/弱网兜底（2026-11-29 开发机网络拉取已恢复可用）。

## 仍需关注的入口

| 来源 | 本次结果与处理 |
| --- | --- |
| prometheus-community.github.io/helm-charts | kube-prometheus-stack 51.2.0 下载超过 50 秒，本次未通过。仓库索引里的包还可能指向 GitHub Releases。监控部署前预先下载固定版本，记录校验和再转移到 ECS |
| grafana.github.io/helm-charts | beyla 1.16.11 完整 Chart 下载成功，渲染后镜像仍来自 docker.io，包含 grafana/beyla 和 grafana/beyla-k8s-cache |
| 监控容器 registry | 常见来源包括 Docker Hub、quay.io、registry.k8s.io。当前替换脚本仅覆盖 kagent、ate-system 和证书命名空间，monitoring 需按渲染后的镜像清单另行准备 |
| quay.io / cr.agentgateway.dev | registry 根路径返回 401，说明服务可达。未验证带认证的具体镜像或完整镜像层。agentgateway 保留独立来源 |
| registry.k8s.io | Kubernetes 自身、pause、CoreDNS、kube-proxy 等。k3s 的 registry 示例包含 k8s.m.daocloud.io，但该替代源尚未完成本次具体镜像下载验收 |
| GitHub Releases | kagent CLI、kind/k3s 等二进制及部分 Chart 发布资产。页面范围请求返回 206，真实发布资产仍需下载并核对上游 SHA256。现有 Linux CLI 摘要在 deploy/cloud/cli.sha256 |
| raw.githubusercontent.com | 本次请求连接被重置。避免在部署时依赖临时在线脚本，提前检查、缓存安装脚本及其实际下载目标 |
| get.k3s.io | 安装脚本请求返回 200，脚本后续下载 k3s 程序与镜像仍需单独检查 |
| dl.k8s.io / get.helm.sh | 本次小范围请求返回 206，尚未验证完整二进制包 |
| 操作系统包仓库 | ECS 发行版尚未确认。部署 kubectl、Helm、Ruby、容器运行时及系统依赖时使用该发行版适配的国内软件源 |
| apt / pip / npm 等运行时来源 | 当前首期使用预构建 ADK 镜像，未配置任务期安装软件。以后启用自定义运行时或技能时，检查其 Dockerfile、启动脚本和包管理器来源 |

监控 HTTP Chart 仓库目前保留官方地址。尚未验证可替代全部固定版本的国内公共 HTTP 仓库，避免用索引可访问推断包可下载。Chart 内的 dependencies.repository 仅在重新构建依赖时触发下载；完整发布包已经包含的子 Chart 可以直接渲染和安装。当前 kagent 包含 KMCP、tools、Grafana MCP、oauth2-proxy 子 Chart。修改 Chart 源也不会改写这些 Chart 内的 image 字段。

## 缓存和转移

执行以下命令，下载安装器基线所需五个 Chart 并生成 SHA256SUMS。该目录被 Git 忽略，迁移时单独复制。

```bash
just cache-charts
(cd artifacts/helm && shasum -a 256 -c SHA256SUMS)
```

缓存脚本从共享安装器配置读取 repository 与 version。仅在全部下载成功后替换校验清单。有 `artifacts/helm/SHA256SUMS` 时升级脚本可改用本地包；**无缓存时直接南大 OCI 即可**，不必先本地下载。

首次运行 alpha13 安装器仍会从配置仓库初始化 Substrate、CRD、证书与数据库。完整离线首装还需规划依赖初始化、镜像预热及证书和数据库引导步骤。

后续向火山引擎私有仓库同步镜像和 OCI Chart 时，分别修改镜像配置与安装器 repository。保留版本和内容校验和，并逐项复测私有仓库权限。公共镜像源和私有仓库的缓存覆盖可能随时间变化。

## 包校验说明

本次官方 GHCR 和南京大学 OCI 源的 kagent Chart OCI digest 相同。与根目录历史 Release tgz 的文件 SHA256 不同，解包比较仅有 Chart.lock 的 generated 时间不同。缓存保留其实际 SHA256，原有 artifacts.sha256 校验的根目录文件保持原版本。
