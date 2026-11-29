# 镜像源实测与配置

2026-11-29，在宿主机及 kind-kagent 节点测试。每个镜像获取 manifest，多架构索引选择 linux/arm64，下载最小镜像层并验证 SHA256。固定 digest 引用同时核对 manifest 的内容摘要。带标签镜像的测试验证返回内容一致性，未与上游另做签名比对。

| 镜像源 | 测试结果 |
| --- | --- |
| ghcr.nju.edu.cn | kagent controller、UI、tools、KMCP、Go ADK、Substrate API/controller/atelet/Worker/凭证/证书镜像均通过 |
| docker.m.daocloud.io | 宿主机 PostgreSQL/RustFS 通过，节点 PostgreSQL 通过，节点 RustFS 两次 DNS 超时，作为备用 |
| docker.1ms.run | PostgreSQL 与 RustFS 在两个位置均通过，作为默认 |
| docker.nju.edu.cn | PostgreSQL 请求在两个位置均返回 403 |
| mirror.gcr.io | kind 节点 PostgreSQL 通过，宿主机 TCP 超时 |

Docker Hub 替代源使用标准匿名 Bearer token 交换。首次 401 表示认证挑战，认证后的测试结果列于表中。并发测试中发生过 kind 节点解析 ghcr.nju.edu.cn、docker.m.daocloud.io 超时，GHCR 单独重试通过，DaoCloud 节点 RustFS 再次 DNS 超时。DNS 抖动需要在后续完整拉取时继续观察。

已更新共享 Helm values 的 controller/UI/tools/KMCP registry 与 Worker 镜像，均指向南京大学 GHCR 源。Harness 的 Go ADK 已使用该源并保持固定索引摘要。安装器 PostgreSQL 指向 docker.1ms.run，保留原 sha256。

> **历史试验：** 当时曾用 hostname rewrite 与 `use-image-mirrors.sh` 改写集群镜像。现行规范为 **Mirror 优先**（见 [image-pull-architecture.md](image-pull-architecture.md)），该脚本已移除；路径 A 应保留上游 hostname，由节点 mirror 加速。

本次只对每个镜像采样下载了一个小镜像层，尚未验证所有大镜像层的完整下载。镜像站 availability 应以实际部署时的结果为准。
