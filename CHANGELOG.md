# Changelog

## v0.11.0 — 2026-12-12

本版本是 kagent-ops 配置仓库版本；上游 kagent、CLI、CRD、Substrate、PodCertificate 继续固定为 1.0.1，监控 Chart 继续固定为 91.5.0。

- 增加独立本地业务采集 profile：party-helper API / Realtime、DrinkZen API；支持同项目多个指标端点及基于 Secret 文件的 Bearer 认证。
- 增加本地回环采集连接的启动、恢复和停止入口，仅同步三个指标 Token 键，不修改业务应用或部署。
- 业务 Grafana 改为状态卡、趋势图、环形图、条形图与表格；排除健康探针对业务 QPS/P95 的干扰，无请求时不显示虚假的错误率或延迟。
- metrics-readonly Agent 同步业务统计口径，要求列出查询依据及无数据局限；环境专用 profile 增加 context 校验。
- 增加独立仓库版本文件、发布记录、本地使用与审查说明。

验收：本地三个指标任务 up=1、两个健康探针成功，全部 13 个数据面板查询通过；仓库回归与固定版本 Helm 渲染通过。生产部署以对应 GitHub Actions 的 check/deploy 结果及云端发布记录为准。

生产范围：更新运维平台配置、Agent 和业务面板，复用服务器已有采集 profile；不会安装本地端口转发或复制本地指标 Token。现有云端 profile 的业务 metrics 保持未启用，五个 HTTPS 健康探测继续使用。生产业务 metrics 需独立完成 URL/凭据交付与 up=1 验收。本版本不表示已完成生产业务指标接入、查询服务端范围/预算/审计控制或外部模型业务指标验收；日志、Grafana MCP、Alertmanager 通知继续后置。

发布入口：推送 main 后执行 cloud-deploy 工作流，检查通过才部署。回退可手动调度同一工作流，git_sha 指定此前成功部署的 `cd8806c426502555e4a1845ee2226fc1d828be1f`；context 使用云端 default。回退不清除 PVC、Secret 或数据。

## v0.10.1 — 历史标签

历史发布包含可观测性治理与 Pod 健康告警，详见 Git 标签说明。此前标签曾与上游版本一致；自 v0.11.0 起，仓库版本由根目录 VERSION 独立管理，不用于选择上游组件版本。
