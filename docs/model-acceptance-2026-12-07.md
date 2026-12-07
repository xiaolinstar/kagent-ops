# 外部模型推理验收（2026-12-07）

## 结果

使用本地 kind-kagent 的 kagent/Substrate 1.0.1、现有 `default-model-config` 和 DeepSeek 配置，最终复测全部通过。
用户已明确授权将 kagent、ate-system 的 Pod 名称/状态及平台 Prometheus 查询结果发送至 api.deepseek.com。不读取 Secret、业务数据或日志；凭证复用现有 Secret，未打印或提交。

| 检查 | 结果 |
|---|---|
| 无工具模型回答 | 正确回复“只读 SRE Agent 已连接模型”，没有工具调用 |
| sre-readonly | 仅调用一次 k8s_get_resources，namespace=kagent，返回 5 个 Pod 的名称、阶段和就绪标记 |
| platform-readonly | 仅调用一次 k8s_get_resources，namespace=ate-system，返回 11 个 Pod 的名称、阶段和就绪标记 |
| metrics-readonly | 仅调用一次 prometheus_query_tool，查询 count(kube_pod_info{namespace="kagent"})，实际返回 5 |

四项任务均为 TASK_STATE_COMPLETED。验收检查实际 function_call / function_response 和返回内容，未仅依赖 Agent 的成功声明。三个 Agent 在配置更新后仍为 Ready。

最终 A2A 原始回执保存在 `.local/model-acceptance-20261207-final/`（gitignored，文件权限 600）。会话：

- sre-readonly：`01a25063-10a5-7e00-afa6-91a143423346`
- platform-readonly：`01a25063-3ba4-767e-a6e4-f788194a7011`
- metrics-readonly：`01a25063-5ea1-7517-b490-0e21409f18a4`

## 首轮发现与修复

首轮模型与 MCP 链路连通，但 metrics Agent 额外调用了内建 bash 转换时间戳，还执行了包含其他平台命名空间的汇总查询；Pod wide 输出也包含 IP、节点等附加字段。因此首轮不作为受控工具验收通过的依据，原回执保留在 `.local/model-acceptance-20261207/`。

已在仓库 Helm values 设置 `config.runtimeDefaults.builtinTools.disableBash: true` 和 `disableFileSearch: true`，并更新 Controller。该配置是 1.0.1 Chart 支持的全局运行时设置，参见[官方内建工具说明](https://www.kagent.dev/docs/kagent/latest/examples/skills/)。

同时补充平台/指标 Agent 的工具及查询范围指令。复测要求 Pod 使用 custom-columns，仅返回名称、阶段和就绪标记；指标仅执行指定带 namespace 过滤的计数，不转换时间戳或补充查询。

`check-agent-task.py` 现在拒绝额外工具、非指定命名空间/资源/输出字段、非指定 PromQL/URL及工具错误。新增四项回归测试验证正常结果通过，bash、跨范围查询和错误结果被拒绝；首轮 metrics 回执已确认会被新检查器拒绝。脚本支持本机原生 Python 回退，并将完整回执写入私有本地目录。

## 边界与重跑

这是模型连接、三条真实工具链和本次指定查询范围的验收，不等于覆盖所有模型行为的安全认证。1.0.1 的 disableFileSearch 只关闭文件搜索工具，仍保留沙箱内的其他文件工具；未声称彻底禁用全部内建工具。Prometheus 查询范围当前依靠 Agent 指令与验收约束，尚未部署按命名空间强制过滤的查询代理。

未验证业务指标、值班通知、写操作或故障修复。需要再次将运维数据发送至现有 DeepSeek 目的地时，在已授权范围内运行：

```bash
scripts/smoke-agent.sh
```

需先保持 Controller API 转发至 127.0.0.1:18083。也可用 KAGENT_API_URL、KAGENT_CLI、PYTHON_BIN、KAGENT_SMOKE_RESULTS_DIR 覆盖执行环境与回执目录。脚本每次创建新会话；原始验收回执不提交 Git。
