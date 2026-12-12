# 本地指标与 Agent 观测链路审查（2026-12-12）

范围：`kind-kagent` 的运维组件与其采集的 `local-business` 指标。只读查询最近 15 分钟，没有操作业务集群资源，也没有将业务指标发送给外部推理服务。原始统计摘要保存在忽略目录 `.local/business-audit.json`，以下为本次采样结论，不是长期可用性保证。

## 观测事实

| 项目 | 本次结果 | 能说明什么 |
| --- | --- | --- |
| 3 个业务 target | 最近 15 分钟 `min_over_time(up[15m])=1` | 窗口内已存储的抓取结果均成功，不能证明采样之间绝无故障 |
| 2 个 API 健康探针 | 最近 15 分钟 `probe_success` 最小值为 1 | 已配置健康入口可用，不代表所有业务功能正常 |
| 抓取开销 | 本次抓取约 17–37ms，样本数 7/58/91 | 当前采集规模很小，没有观察到明显抓取压力 |
| API 请求 | party-helper 约 150、DrinkZen 约 300 次增量，均来自 `/healthz`、`/readyz` | 本地没有实际业务请求增量；计数由 Prometheus 外推，不是精确访问审计 |
| HTTP 错误 | 未观察到该窗口的 5xx 增量，已有 404 序列增量为 0 | 没有这类指标证据，不等于真实负载下不会出错 |
| API 进程 RSS | party-helper 约 67MiB，DrinkZen 约 105MiB | 仅进程内存，无法推出容器、节点或数据库容量余量 |
| Realtime | 房间、连接、待投递、隔离反馈均为 0 | 当前空闲，尚不能验收并发连接或反馈负载表现 |
| 当前告警 | 仅 Watchdog 为 firing | Watchdog 是常驻链路探针，不按业务故障解释；Alertmanager 仍停用 |

## 发现与处理顺序

| 优先级 | 问题与影响 | 本次处理或后续工作 |
| --- | --- | --- |
| P1，已修复 | HTTP QPS/P95 混入健康探针，容易误判为真实业务流量与延迟 | 面板和 Agent 提示词统一排除健康/就绪/指标端点，探针流量独立展示；无业务流量时错误率/P95 不显示成健康结论 |
| P1，待补 | Kubernetes 只读 RBAC 约束 Kubernetes API；不能代替 Prometheus 数据范围授权。仓库未配置面向各 Agent 的 URL/PromQL 强制范围校验与查询预算 | 在 MCP 或只读查询代理层固定后端，限制 job/cluster、时间范围、step、超时、最大返回序列/数据点与并发。PromQL 范围校验需正确解析表达式，不能只做字符串检查 |
| P1，待补 | 工具调用记录不等于完整的查询审计制度 | 对 Agent/session、PromQL、起止时间、耗时、返回规模与错误生成可关联的结构化记录；记录摘要，避免无限保留原始序列 |
| P1，待补 | 当前业务规则主要覆盖健康探针失败；尚无完整的指标采集中断、业务错误率、业务延迟和积压规则 | 先补采集失败/序列缺失，再在实际业务流量出现后定义错误率、延迟、积压条件。低请求量和无数据须单独处理。规则可先只在 Prometheus 评估，通知继续后置 |
| P2 | 本地采集依赖回环端口转发和 Docker Desktop 网关，Pod/本机重启可能中断 | 本地通过恢复命令重连；云端使用独立 HTTPS profile。暂不把本地通道做成生产方案 |
| P2 | 原先全为折线图，当前值与趋势混在一起 | 已改为 14 个面板：说明、状态卡、QPS/P95 趋势、状态分布环形图、Realtime 条形图、样本明细表与资源趋势；配置持久化在仓库 |

目前只能发现采集中断、健康入口失败、已暴露 HTTP 指标的错误/延迟变化、Realtime 积压以及进程资源变化。尚不足以定位 SQL 慢查询、数据库连接池、外部依赖、容器限流、主机磁盘或具体异常堆栈；缺少的业务指标需由业务项目交付，本项目不代改。日志按用户要求后置。

## Prometheus 与 Grafana MCP 的定位

当前链路是 `Agent → 已声明的 Prometheus MCP 工具 → 集群内 Prometheus HTTP API`；模型通过受控工具获取数据，不是给模型直接开放数据库连接。这与 `用户 → Grafana → 同一 Prometheus` 并行，适合目前单套指标平台，查询路径短且不依赖面板是否存在。

Grafana MCP 的价值在于搜索面板、复用面板查询语义、生成链接，以及后续跨数据源导航；它不是必须经过的指标存储层。建议保留现有 Prometheus MCP 作为指标查询入口，今后有面板上下文需求再以只读方式补充 Grafana MCP，并明确工具白名单和专用服务账号权限，不复用管理员登录。不要把面板访问权限误认为指标/标签隔离。

无论走哪条路径，查询预算、数据范围和审计都需要实际执行层控制。Prometheus 官方安全模型说明，HTTP 查询访问通常可读取库内时间序列，复杂查询也可能消耗过多资源；经 Grafana 代理不会自动消除这些问题。参考 [Prometheus 安全模型](https://prometheus.io/docs/operating/security/)、[Grafana MCP 能力与权限](https://grafana.com/docs/grafana/latest/ai-tools/mcp/introduction/)、[只读模式与工具范围](https://grafana.com/docs/grafana/latest/ai-tools/mcp/configure/enable-and-disable-tools/)。

本次验证：新 Grafana 面板已被 sidecar 加载，全部 13 个数据面板 PromQL 请求成功，业务请求增量为 0 时错误率为空。浏览器预览工具连接超时，未完成截图级视觉验收。未执行外部模型业务指标推理验收，未启用 Grafana MCP、Alertmanager 或日志组件。
