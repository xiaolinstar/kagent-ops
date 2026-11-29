# 镜像拉取架构：Mirror 优先

本仓**当前生效模式：Mirror 优先**（本地 `kind-kagent` 与云端 k3s 相同主策略）。  
本文是镜像与 Helm 制品通道的**架构真相源**；环境操作细节见文末附录链接。

相关质量门禁：`just check-mode` → `scripts/verify_image_pull_mode.rb`（仓库静态检查，不依赖集群）。

---

## 文首策略块

```text
当前生效：Mirror 优先（路径 A）
环境范围：kind-kagent 与云端 k3s 相同主策略

显式例外（允许 rewrite，且必须写进清单）：
  1) 制品通道 C — Helm OCI：oci://ghcr.nju.edu.cn/... 网络拉取为主；
                 artifacts/helm 仅离线 / CI 缓存 / 弱网兜底
  2) 路径 B     — atelet Image cache：Harness ADK 必须写 atelet 可达引用
                 （当前为 ghcr.nju.edu.cn + digest）

禁止（路径 A 业务清单）：
  - 把 Deployment/DaemonSet/WorkerPool/安装器 bundled 镜像改写成
    ghcr.nju.edu.cn / docker.1ms.run 等「加速结果 hostname」
  - 用现场 kubectl patch / use-image-mirrors.sh 替代节点 mirror 配置
  - 假设「节点配了 ghcr.io mirror」等于 Helm 或 ADK 已加速
```

运维新增镜像或排障时：**先确认通道（A / B / C），再改对应配置面**。不要在三条通道之间混用手法。

---

## 1. 为什么要分模式

国内网络下 `docker.io`、`ghcr.io` 常需加速。有两种互斥手法：

| 手法 | 镜像字符串（写在 YAML / Helm values） | 加速发生在 |
| --- | --- | --- |
| **Mirror** | 保留上游 hostname（`ghcr.io/...`、`docker.io/...` 或短名） | 节点 containerd / k3s `registries.yaml` |
| **Rewrite** | 直接写成镜像站 hostname（`ghcr.nju.edu.cn/...`、`docker.1ms.run/...`） | 字符串本身 |

混用的典型症状：

- YAML 已改成南大，kind 却只有 `certs.d/ghcr.io`，请求掉进 `_default` 代理失败  
- 以为配了 `registries.yaml` 的 `ghcr.io`，Helm / atelet 就会变快——实际不会  
- 重装后「又变回 ghcr.io」，因为加速写在 patch 脚本里而不是声明式配置  

因此本仓选定一种主模式，并用例外清单约束另外两条通道。

---

## 2. 三条拉取通道

```text
通道 A  containerd     谁：kubelet → 节点 containerd
                       对象：普通 Pod 镜像（控制面、PG、rustfs、atelet 自身、worker…）
                       配置：kind certs.d / k3s registries.yaml
                       Mirror：按镜像字符串里的 hostname 匹配

通道 B  atelet         谁：atelet 进程自建 Image cache（Substrate 业务逻辑）
                       对象：Harness.spec.workload.image（golang-adk）
                       配置：Harness CR + GODEBUG=http2client=0
                       Mirror：不读 certs.d / registries.yaml

通道 C  Helm OCI       谁：运维机 / 跳板机上的 Helm 或 kagent CLI
                       对象：Chart 包（非容器运行时镜像）
                       配置：kagent-install-config.yaml 的 repository，或本地 tgz
                       Mirror：不读节点 mirror；与 Docker daemon mirror 无关
```

| 通道 | 命名空间关系 | 吃节点 `ghcr.io`/`docker.io` mirror？ |
| --- | --- | --- |
| A | 任意（含 `kagent`、`ate-system`、`kube-system`） | **是** |
| B | ADK 由 `ate-system` 的 atelet 拉取；与 `kube-system` **平行**，不是其子组件 | **否** |
| C | 不在集群内拉取 | **否** |

`atelet` 自身有两层，不要混：

1. **DaemonSet 镜像**（`atelet:v…`）→ 通道 A，Mirror 下保留 `ghcr.io/...`  
2. **缓存的 golang-adk** → 通道 B，必须写可达完整引用（例外 rewrite）

`ctr` / `crictl` 预热只喂通道 A，喂不饱通道 B。

---

## 3. Mirror vs Rewrite

| 维度 | Mirror（本仓选定） | Rewrite |
| --- | --- | --- |
| 路径 A 镜像字符串 | `ghcr.io/...`、`docker.io/...`、官方短名 | `ghcr.nju.edu.cn/...`、`docker.1ms.run/...` |
| 节点配置 | **必须**配 mirror（kind / k3s） | 可选；hostname 已是镜像站 |
| 通道 B（ADK） | 仍要单独可达引用（本仓用南大） | 同样要改 Harness |
| 通道 C（Helm） | 本仓用南大 OCI URL 或本地 tgz（不靠节点 mirror） | 同左或私有 OCI |
| 换私有仓库 | 多改 mirror endpoint，少改业务 YAML | 要改遍 values / CR / 安装器镜像字段 |
| 风险 | 依赖节点配置正确；kind 须避开坏 `_default` | 与「只配了旧 hostname 的 hosts」冲突；清单与上游 diff 大 |
| 适用 | 多环境共用一套业务清单（本仓目标） | 无 mirror 权限、或强制镜像站 hostname 的环境 |

本仓**不采用**「业务 YAML rewrite + 节点再配 mirror」的双轨作为规范。

---

## 4. 本仓选定：Mirror + 两条例外

### 4.1 路径 A（主）

- Helm values、安装器 bundled 镜像、Substrate 渲染出的控制面镜像：保留上游 registry hostname  
- 本地：`docs/kind-registry-mirror.md`（`docker.io`、`ghcr.io` 的 `certs.d`，绕过 `_default`）  
- 云端：`deploy/cloud/registries.yaml.example` → `/etc/rancher/k3s/registries.yaml`  

### 4.2 例外 C：Helm OCI（2026-11-29 开发机实测）

| 源 | 五个基线 Chart | 单包大约 | 与缓存 SHA256 |
| --- | --- | --- | --- |
| `oci://ghcr.nju.edu.cn/...` | 成功 | ~1.2–1.3s | 一致 |
| `oci://ghcr.io/...` | 成功 | ~2.0–2.5s | 一致 |

结论：

- **在线主路径：** `kagent-install-config.yaml` / 升级脚本使用 `oci://ghcr.nju.edu.cn/...`  
- **本地 tgz / `artifacts/helm`：** 离线迁移、CI 缓存、弱网兜底——**不是**健康网络下的架构必选项  
- 历史「网络一直失败才本地下载」视为当时 workaround；云端 ECS 仍应复测并记入实测文档  

### 4.3 例外 B：Harness ADK

- 权威清单：`kagent-config/crds/harness.yaml`  
- 使用南大 GHCR + 多架构 digest；并为 atelet 设置 `GODEBUG=http2client=0`  
- `kagent-config/crds/agents/` 下未纳入首期的 Harness 不得默认当生产引用  

### 4.4 运维入口与门禁

- 入口：根目录 `Justfile`（`brew install just` → `just --list`）  
- 门禁：`just check-mode` → `scripts/verify_image_pull_mode.rb`  
- 路径 A rewrite 助手已移除；安装脚本不再改写镜像 hostname  
- 历史镜像站抽样见 `docs/registry-check-*.md`（实测附录，不是模式切换依据）

---

## 5. 本地 kind（路径 A）

Kind / Docker Desktop 会注入 `_default` → `kind-registry-mirror`。该代理对 ghcr OCI 不稳定。

规范要求：

1. 为 **`docker.io`**、**`ghcr.io`** 建立 `certs.d/<hostname>/hosts.toml`（具体目录优先于 `_default`）  
2. 路径 A 镜像字符串保持这两个上游 hostname（或 Docker Hub 短名），以便命中上述目录  
3. **不要**把路径 A 改成 `ghcr.nju.edu.cn` / `docker.1ms.run` 却不建对应 `certs.d`（且与 Mirror 规范冲突）  

操作与恢复命令：[kind-registry-mirror.md](kind-registry-mirror.md)。

---

## 6. 云端 k3s（路径 A）

与本地同一 Mirror 主策略，仅配置形态不同：

```bash
sudo cp deploy/cloud/registries.yaml.example /etc/rancher/k3s/registries.yaml
sudo systemctl restart k3s
```

`mirrors` 键是**原 registry hostname**（`docker.io`、`ghcr.io`、`registry.k8s.io`…），endpoint 才是国内源。  
装机步骤见 [cloud-deployment.md](cloud-deployment.md)。通道 B/C 仍按本文例外，不靠该文件。

---

## 7. 新增镜像检查单

1. **判断通道**  
   - 普通 Pod / initContainer / Job 镜像 → A  
   - Harness `workload.image` → B  
   - Chart 仓库地址 → C  
2. **通道 A（Mirror）**  
   - 清单写上游 hostname + digest（如有）  
   - 确认 kind `certs.d` 或 k3s `registries.yaml` 已覆盖该 hostname  
   - 新 hostname（如 `quay.io`、`cr.agentgateway.dev`）要先加 mirror 或预热策略，再进基线  
3. **通道 B**  
   - 只改 Harness；验证 atelet 日志 `Image cache`；需要时保留 `GODEBUG=http2client=0`  
4. **通道 C**  
   - 优先南大 OCI；迁移场景再 `cache-helm-charts.sh`  
5. **跑门禁**  
   - `just check-mode`  

---

## 8. 排障树

| 现象 | 先查通道 | 常见原因 |
| --- | --- | --- |
| Pod `ImagePullBackOff` | A | 节点无对应 hostname 的 mirror；kind 掉进 `_default`；短名未按 Docker Hub 规则解析 |
| `helm pull` / 安装器拉 Chart 失败 | C | 运维机到南大/GHCR 网络；误以为 registries.yaml 会代理 Helm |
| Agent 非 Ready，atelet 报 cache/下载错误 | B | Harness 仍是 atelet 不可达的 `ghcr.io`；HTTP/2 未关；与 containerd 是否已有镜像无关 |
| 重装后镜像又变上游 | A 债 | 曾用 rewrite patch；应靠 mirror，而不是再跑改写脚本 |

区分三层网络：宿主机、kind/k3s 节点、沙箱内。宿主机能拉 GHCR ≠ 节点 containerd 能拉 ≠ atelet 能拉。

---

## 9. 迁移与可迁移性

| 目标 | Mirror 优先下的做法 |
| --- | --- |
| 开发机 → ECS | 业务 YAML 尽量不动；复制/重做节点 mirror；Helm 用南大 OCI 或携带 `artifacts/helm`；Harness 保持可达 ADK |
| 公共镜像站 → 私有仓库 | **优先**只改 mirror endpoint / 企业拉取凭证；业务清单仍写 `ghcr.io`/`docker.io` |
| 强制私有 hostname | 视为**切换为 Rewrite 模式**：必须改文首「当前生效」、改门禁规则，并全量改 values/CR |

离线包：`./scripts/cache-helm-charts.sh` 生成 `artifacts/helm`（gitignore）；校验 `SHA256SUMS`。这是迁移工具，不是 Mirror 模式的在线前提。

---

## 10. 质量门禁：有没有必要？

**有必要做轻量门禁；不必一上来上重 CI 矩阵。**

| 级别 | 做什么 | 建议 |
| --- | --- | --- |
| **轻量（已提供）** | 静态检查：路径 A 清单不得出现镜像站 hostname；例外 B/C 形态正确；安装入口不调用路径 A rewrite 脚本 | **要**——成本低，能挡住再次混用 |
| 中量 | `local-up` / `cloud-install` 前执行同上；PR / pre-commit 可选挂上 | 收敛技术债后建议挂上 |
| 重 | 集群内抽样 pull、对比 digest、多 region | 验收/迁移时手工或另稿，不挡日常文档 |

门禁**不能**替代节点 mirror 是否配好，只保证「仓库声明的模式」和「清单写法」一致。

```bash
just check-mode
# 或：ruby scripts/verify_image_pull_mode.rb
```

---

## 11. 与现有文档的关系

| 文档 | 角色 |
| --- | --- |
| **本文** | 模式选定、通道模型、禁止混用、检查单、门禁说明 |
| [overview.md](overview.md) | 概念入口；链到本文 |
| [kind-registry-mirror.md](kind-registry-mirror.md) | Mirror · 路径 A · kind 操作附录 |
| [cloud-deployment.md](cloud-deployment.md) | 云端装机附录（含 registries） |
| [download-sources.md](download-sources.md) | 国内源与迁移实测附录（服从本文策略） |
| [registry-check-*.md](registry-check-2026-11-29.md) | 镜像站抽样实测；**不是**模式切换依据 |

阅读顺序：overview → **本文** → 按环境读 kind 或 cloud 附录 → 需要时再读 download-sources。
