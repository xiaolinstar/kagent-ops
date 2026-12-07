# 本地 kind-kagent 升级至 1.0.1

## 范围与备份

仅操作 `kind-kagent` / `kagent-control-plane`，未切换默认 `docker-desktop` context，也未修改其业务工作负载。
按已批准的清理重装方案，从 kagent alpha13、Substrate 0.5.0-alpha2 升至 1.0.1。新数据库重新初始化，旧会话和快照未迁移至新库。

升级前将 Kubernetes 资源、CRD、模型 Secret、停止写入后的 PostgreSQL / RustFS 数据归档至 `.local/upgrade-1.0.1-20261206/`，数据归档通过 gzip 校验。凭证备份保存在 gitignored 目录，禁止提交。
旧 CLI 也保存在该目录。旧 atelet 缓存保留在节点 `/var/lib/ate/image-cache.alpha13-backup-20261206`。

## 版本与网络

- kagent CLI / Chart / CRD：1.0.1。
- Substrate / CRD / podcert / atelet：1.0.1；Worker 使用仓库固定摘要。
- kube-prometheus-stack：91.5.0。
- macOS arm64 CLI SHA256：`3df94240b78feac0af6ae1b8fe5c452a68daa72ed41ef0c500015ed03ca9e375`，与官方发布摘要匹配。

南京大学 Helm OCI 和 ADK 镜像源持续返回 502。本次 Chart 临时从官方 GHCR 获取并缓存于 `artifacts/helm/`，不改仓库默认源。
镜像通过节点 mirror / 官方回退及校验后的离线导入完成预热。已成功导出的离线镜像包在 `.local/downloads/oci*/images.tar`，这些缓存不进 Git。

ADK 由 atelet 自行下载，不读取 containerd 镜像缓存。当前本地 Harness 临时使用官方 GHCR，保留与南京大学引用完全相同的 1.0.1 index digest。
本地覆盖记录在 `.local/kagent-adk-image`；`scripts/local-up.sh` 会重用，也可通过 `KAGENT_ADK_IMAGE` 指定。覆盖必须保留仓库固定摘要。南京大学恢复后删除该文件，再运行 local-up 可回到仓库默认源。

## 兼容问题处理

- alpha13 atelet 缓存 layout v1 与 1.0.1 所需 v3 不兼容。在无旧 Actor 运行时将旧缓存改名保留，新版建立新缓存。
- Worker 应用 `platform=ptrace`，atelet 设置 `GODEBUG=http2client=0`。
- Substrate 1.0.1 已移除 `SandboxConfig.spec.pauseImage`，本地安装脚本依据 CRD schema 决定是否应用旧补丁。
- 修复 macOS Bash 3.2 在 `set -u` 下展开空数组失败的问题。
- 本机 `/usr/local/bin/python3` 无法运行；ptrace 与平台验收脚本支持原生 `/usr/bin/python3` 回退，或 `PYTHON_BIN` 覆盖。

## 验收记录

- 所有 Helm 发布均为 deployed；平台 Pod 已运行。
- 本地 UI `http://localhost:8080/` 返回 200。
- MCP 直接查询真实 Pod、读取日志、执行真实 Prometheus 查询通过。
- RBAC：仅可读 kagent / ate-system，拒绝 Secret、exec、写操作和其他业务 namespace。
- Prometheus 有两命名空间的 kube_pod_info，Controller 抓取 target 正常。
- sre-readonly / platform-readonly / metrics-readonly 全部 Ready，golden snapshot 构建完成；`scripts/verify-platform.sh kind-kagent` 返回 0。
- 随后用户明确授权外部模型验收，DeepSeek 模型回答及三个 Agent 的真实工具调用已通过；发现并处理内建 bash 越界问题，见 [model-acceptance-2026-12-07.md](model-acceptance-2026-12-07.md)。业务 P1 metrics 地址仍待补充。

已执行 Shell 语法检查、缓存选择回归、业务配置渲染回归和模拟 Prometheus 验收检查器测试。原始回执、备份和下载缓存保留在 Git 忽略目录。
