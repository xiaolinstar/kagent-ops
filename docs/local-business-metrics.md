# 本地业务指标采集

2026-12-12 在 macOS Docker Desktop 验收。业务位于 `docker-desktop`，Prometheus/Grafana 位于 `kind-kagent/monitoring`。本项目只配置运维侧采集，不修改业务代码、Deployment、Service、来源白名单或业务 Secret。

配置：[local.yaml](../kagent-config/business/local.yaml)。原云端 [tencent.yaml](../kagent-config/business/tencent.yaml) 保持独立；本地 profile 限定 `monitoring_context: kind-kagent`，安装脚本拒绝应用到其他 context。

## 启动与恢复

```bash
just monitoring-local-business
just check-business kind-kagent kagent-config/business/local.yaml
```

第一条命令读取业务 Deployment 的 Secret 引用，仅取三个指标专用 Token 键，在内存中同步为运维集群的独立 Secret，然后建立本项目管理的三个回环端口转发，安装采集配置。不会复制数据库、Admin 等其他键，不会改业务资源或 current-context。需要本机具备读取业务指标 Token 和管理运维集群的权限；凭据值不会打印、写入配置文件或提交 Git。

| 服务 | 本项目回环转发 | 指标路径 | 运维 Secret / 键 |
| --- | --- | --- | --- |
| party-helper API | `127.0.0.1:18121` → `party-helper-api:8000` | `/metrics` | `party-helper-api-metrics/token` |
| party-helper Realtime | `127.0.0.1:18124` → `party-helper-realtime:8080` | `/online/metrics` | `party-helper-realtime-metrics/token` |
| DrinkZen API | `127.0.0.1:18111` → `drinkzen-api:18011` | `/metrics` | `drinkzen-api-metrics/token` |

Prometheus 使用 Docker Desktop 主机网关 `192.168.65.254` 访问上述回环转发；这是本机已实测的地址，不适用于普通 Linux 云服务器。当前 kind 节点解析 `host.docker.internal` 超时，因此此 profile 使用网关地址。迁移 Docker 网络后需重新确认。三个本机监听均绑定 `127.0.0.1`，不开放局域网端口。DrinkZen 通过已有 port-forward 访问，应用看到的回环来源已被业务项目允许，无需扩展其白名单。

采集周期 30 秒、超时 10 秒、不跟随重定向；使用 Bearer 认证，凭据从 `/etc/prometheus/secrets/<Secret>/token` 文件读取。此 HTTP 链路仅用于本地联调；云端应使用业务交付的 HTTPS 地址和对应凭据，不能复用本地 Token 或网关地址。当前服务为单副本；扩容后需逐实例发现采集，不能把 Service 抓取当作全副本合计。

端口转发是本机后台进程，状态与日志位于忽略目录 `.local/business-monitoring/`。本机、Docker 重启或业务 Pod 更换后，转发可能断开；重新运行 `just monitoring-local-business` 会重建失效进程并重新同步指标 Token。已存活的本项目转发会复用，其他项目已有的 180xx 转发保持原样。Token 轮换后也运行此命令，再检查 `up=1`。不包含开机自启或自动守护。

```bash
# 只停止本项目拥有的三个转发；采集配置和数据仍保留，targets 会变为 down。
just monitoring-local-business-stop
```

## 查看与验收

```bash
just grafana kind-kagent
# http://127.0.0.1:31080 ，本地账号 admin/admin
```

Grafana 的 `Business Health (local-business)` 使用状态卡、趋势图、环形图、条形图及明细表，共 14 个面板（含说明）。展示健康探针、采集状态和样本数、业务 API QPS/P95/状态分布、Realtime 房间/连接与反馈数，以及进程内存。面板由仓库渲染为 ConfigMap，Grafana sidecar 自动加载，无需手动创建。

业务 HTTP 指标排除 `/healthz`、`/readyz`、`/metrics`、`/online/metrics`；探针请求另画趋势。无业务请求时，错误率和 P95 显示无有效数据，不能用 0% 或探针延迟冒充业务表现。15 分钟请求增量由 Prometheus 外推，可能不是整数；进程内存也不代表容器/主机内存。Explore 选择 Prometheus，检查：

```promql
up{job=~"business-metrics-.*"}
scrape_samples_scraped{job=~"business-metrics-.*"}
sum by (project, service) (rate(party_helper_api_http_requests_total{job=~"business-metrics-.*",path!~"/healthz|/readyz|/metrics|/online/metrics"}[5m]))
sum by (project, service) (rate(drinkzen_http_requests_total{job=~"business-metrics-.*",path!~"/healthz|/readyz|/metrics|/online/metrics"}[5m]))
party_helper_online_rooms{project="party-helper"}
```

`metrics-readonly` Agent 已具备 Prometheus 即时/区间查询、target 和标签工具，可查询上述业务 job；它直接查询 Prometheus，不通过 Grafana。`sre-readonly`、`platform-readonly` 仍负责运维平台 Kubernetes 诊断，未获得业务集群权限。使用外部模型会将查询结果用于模型推理；此前只授权的平台数据验收不等于已完成业务指标推理验收。

首次验收三个任务均为 `up=1`，单次抓取样本分别为 API 91、Realtime 7、DrinkZen API 58；指标名称包含 `party_helper_api_*`、`party_helper_online_*`、`drinkzen_*`。样本数量会随路由活动变化，不能当作固定阈值。两个 `/healthz` 探针的 `probe_success=1`。原平台监控与只读权限通过 `verify-platform.sh` 检查；这不包含把业务指标发送给外部模型的验收。
