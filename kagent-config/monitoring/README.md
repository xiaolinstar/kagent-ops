# 监控配置

**现行试点：kagent 平台可观测性**（`values-kagent-platform.yaml` + `prometheus-rules/kagent-platform-pod-health.yaml`）。

业务 drinkzen / party-helper（`probes/`、Beyla、业务 rules/dashboards）**后置**，勿与平台试点一并安装。

入口：`just monitoring-platform <context>`。

Chart：默认尝试 `kube-prometheus-stack` **51.2.0**（官方 HTTP 仓）。国内若 GitHub Releases 超时，用本地包：

```bash
MONITORING_CHART=~/.cache/helm/repository/kube-prometheus-stack-91.5.0.tgz \
  just monitoring-platform "$KAGENT_CONTEXT"
```

WSL 试点（2026-12-02）已用上述 91.5.0 缓存包验收通过。