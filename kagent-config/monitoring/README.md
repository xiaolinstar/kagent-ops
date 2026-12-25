# 平台与业务监控

平台版本统一为 kube-prometheus-stack 91.5.0，版本和仓库见 chart.yaml，配置为 values-kagent-platform.yaml。安装入口是 just monitoring-platform <context>，本地包通过 MONITORING_CHART 或经过校验的 artifacts/helm 缓存选择。just cache-monitoring 准备固定版本缓存。

P1 腾讯云 party-helper / drinkzen 的预填配置位于 ../business/tencent.yaml。just monitoring-business <context> 创建健康探测、业务抓取、规则和面板。公网健康地址已预填，私网 metrics 端点待确认，默认禁用。

验收入口是 just check-platform <context>、just check-business <context> 及控制面转发后的 just smoke。check-business 在没有启用 metrics 时返回 2，表示业务指标尚未完成接入。

本轮实现和验证边界见 ../../docs/p0-p1-delivery-2026-12-06.md。旧 probes/、Beyla 和业务 rules 中的同集群 Service DNS 配置未纳入此跨服务器 profile。

本地 kind-kagent 初次安装默认 Grafana 账号/密码为 admin/admin，已有 Secret 在升级时保留。当前本地已将数据库密码及 Secret 同步为 admin/admin；其他 context 初次安装仍生成密码。

Grafana 的部署和默认面板均由 YAML/Helm 定义。面板通过带 grafana_dashboard 标签的 ConfigMap 自动加载，当前 19 个面板全部属于 provisioning，没有手工面板。应用数据存储与部署定义是两回事：grafana-pvc.yaml 创建独立的 kagent-grafana-data（1Gi）PVC，Helm values 将 /var/lib/grafana 挂载到该卷，保存 SQLite 数据库、偏好及后续手工面板。Recreate 策略避免两个 Grafana 进程同时写入数据库。PVC 独立于 Helm release 管理，不随 Helm 卸载自动删除；删除 PVC/整个 kind 集群仍会影响数据。

Alertmanager 暂不启用。同步关闭对应 Grafana 数据源和 Alertmanager 专属规则、PrometheusNotConnectedToAlertmanagers 告警；平台重启/OOM 等规则仍保留。Watchdog 是默认的持续心跳规则，不代表平台故障；规则评估遗漏等实际监控问题未被一并屏蔽。

访问：运行 just grafana（默认 context 为 default，可用 just grafana <context> 覆盖），然后打开 http://localhost:8081/，使用 admin/admin 登录。

2026-12-07 已完成存量数据迁移：迁移前导出 19 个面板并对停止写入的 SQLite 数据进行备份与完整性检查；新 PVC 恢复后，通过临时测试面板验证真实 Pod 替换仍保留数据库内容，测试面板随后删除。最终 19 个自动面板、0 个手工面板，Grafana 经 Prometheus 查询实际指标正常。备份及验收结果保存在 .local/grafana-migration-20261207/（不提交 Git）。

业务健康与私网指标分开验收：just check-business-health <context> 只检查健康探测；just check-business <context> 仍要求实际接入业务 metrics，未配置时返回 2。五个公网健康探测从运维集群执行，不改变业务服务配置。party-helper realtime 的内部 /metrics 已只读确认可用；drinkzen API 的 /metrics 当前返回 404，不得编造指标地址启用。
