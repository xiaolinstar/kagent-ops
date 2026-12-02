# kagent 平台可观测性 + 只读 Agent 试用

**状态：** 已验收（WSL k3s `default`，2026-12-02）  
**日期：** 2026-12-02  
**相关：** [overview.md](../../overview.md)、[AGENT-CREATION-GUIDE.md](../../../AGENT-CREATION-GUIDE.md)、[monitoring/README.md](../../../kagent-config/monitoring/README.md)、[plan](../plans/2026-12-02-kagent-platform-observability.md)

**验收摘要：** Substrate + kagent 1.0.1、`platform=ptrace`；三 Agent Ready；平台 Prometheus 可查 `kube_pod_info{namespace="kagent"}`；CLI `invoke`（platform/metrics）通过。监控 Chart 因 GitHub Releases 不可达，本机试点使用缓存 `kube-prometheus-stack-91.5.0.tgz`（见 `MONITORING_CHART`）。业务 Probe 未装。

## 决策

采用路径 **A**：精简 Prometheus 栈（仅盯 kagent / ate-system）+ `kagent-tool-server` 内置 Prometheus 工具 + 2～3 个只读 Agent。业务 drinkzen / party-helper 监控后置。

1.0.1 不再捆绑 Grafana MCP；平台指标查询走 `prometheus_query_*` 等工具，直连集群内 Prometheus。不上外部 mcp-grafana。

## 非目标

- 不部署 Blackbox / Beyla / 业务 Probe / 业务 Dashboard
- 不引入 Grafana MCP；不启用 Alertmanager 外发
- 不上 `helm-agent`（含写操作）
- 不读取 Secret；不放开非只读工具
- 不改 gVisor / ptrace 基线
- 本试点默认不以 `wipe` 作为回滚手段

## 架构

```text
CLI/UI → Agents (sre-readonly | platform-readonly | metrics-readonly)
       → Harness sre-readonly → WorkerPool kagent-default
       → kagent-tool-server
            ├─ k8s (read-only) → namespaces: kagent, ate-system
            └─ prometheus_* → http://monitoring-kube-prometheus-prometheus.monitoring.svc:9090
Prometheus ← ServiceMonitor/scrape ← kagent-controller metrics
           ← kube-state-metrics ← Pods in kagent / ate-system
```

## 监控清单

在 `kagent-config/monitoring/` 增加平台 overlay（建议名 `values-kagent-platform.yaml`），与现有业务向 values 分离：

- 安装：kube-prometheus-stack 瘦身版（Prometheus + kube-state-metrics；Grafana 可选仅供人看）
- 保留现有「关控制面误报」类开关（kubeAPIServer / kubeControllerManager 等按集群）
- 不装：blackbox-exporter、Beyla、`probes/`、业务 PrometheusRule、业务 Dashboard
- 抓取：沿用/对齐 controller 的 metrics 端点；ServiceMonitor 标签需匹配 Prometheus selector（如 `release: monitoring`）
- 新增：面向 `kagent` / `ate-system` 的 Pod 健康规则；可选简易平台 Dashboard
- 文档：`monitoring/README.md` 与 RUNBOOK 标明「本阶段只部署平台 overlay」

试用环境：当前 WSL / ECS 的 k3s context（与现有安装一致）。清单进共用配置仓。

## kagent Helm 改动

文件：`kagent-config/helm/values.yaml`

- `controller.metrics.enabled: true`，配置 `serviceMonitor`（含 Prometheus SA binding，避免 secure metrics 403）
- `kagent-tools.tools.enabledTools: [k8s, prometheus]`，保留 `--read-only`
- `kagent-tools.rbac.namespaces: [kagent, ate-system]`，`allowSecrets: false`

## Agent 清单

形态统一为 1.0.1：`spec.template.inline` + `harnessRef: sre-readonly`（共用现有 `kagent-config/crds/harness.yaml`）。

| Agent | 职责 | 工具 |
| --- | --- | --- |
| `sre-readonly` | 保留；提示词改为可查平台 Prometheus；主责仍为 `kagent` NS | 现有 k8s 四件套 |
| `platform-readonly`（新） | `kagent` + `ate-system` 只读诊断 | 同上 k8s 工具 |
| `metrics-readonly`（新） | 平台指标 / PromQL；提示词写死 in-cluster Prometheus URL | `prometheus_query_tool`、`prometheus_query_range_tool`、`prometheus_label_names_tool`、`prometheus_targets_tool`、`prometheus_promql_tool`；可加少量 k8s get |

`kagent-config/crds/agents/` 下旧草稿（`AgentTemplate` + `harnessRef: kagent-go` + `kagent-grafana-mcp`）**禁止直接 apply**；文件头标注废弃或迁入新清单后归档。

## 启用顺序

1. 部署监控平台 overlay → Prometheus Ready  
2. Helm upgrade kagent（metrics + tools + namespaces）→ ServiceMonitor 有 target  
3. apply 更新后的 Agent 清单 → Ready  
4. 手工验收（见下）  
5. 更新 overview / CLAUDE：注明「平台监控已试点；业务监控仍未部署」

## 验收标准

1. `monitoring` 中 Prometheus Ready；controller 相关 target 至少部分 `up==1`；可查 `kagent` / `ate-system` 的 kube-state 序列  
2. metrics Service/ServiceMonitor 存在；tools 含 prometheus provider；RBAC 仅两 NS、只读、无 Secret  
3. 三个 Agent Ready，共用 `sre-readonly` Harness  
4. `platform-readonly` 能描述 `ate-system` Pod，并拒绝/说明无法写操作或读 Secret  
5. `metrics-readonly` 对 in-cluster Prometheus 执行平台相关 PromQL，返回真实数据  
6. 业务 NS 无新增 Probe/抓取；提示词不声称已接入业务监控或 Grafana MCP  

## 风险与缓解

| 风险 | 缓解 |
| --- | --- |
| controller metrics secure + 缺 metrics-reader → 403 | values 配齐 serviceMonitor 与 Prometheus SA binding |
| Prometheus 工具默认 localhost | Agent 提示词写死集群内 SVC URL |
| 扩 NS 后误诊业务 | 提示词限定平台组件；业务 Probe 不装 |
| 监控 Chart 国内拉取慢 | 沿用 download-sources；可预拉固定版本 |
| 多 Agent 共用 replicas=1 WorkerPool | 试用可接受；变慢再扩 replicas |
| 旧 agents/ 误 apply | 文件头标注勿用；以新清单为准 |

## 回滚

- 卸载监控 Helm release  
- 回退 kagent values 中 metrics / enabledTools / namespaces  
- 删除新建 Agent CR；`sre-readonly` 提示词可还原  
- 不以集群 wipe 作为本试点默认回滚  

## 后续（本设计范围外）

- drinkzen / party-helper：Probe + Beyla + 业务规则/Dashboard  
- 可选：自建 mcp-grafana 与 Grafana 深度工具  
- Alertmanager 通知渠道  
