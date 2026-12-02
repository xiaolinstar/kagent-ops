# 创建 Agent（v1alpha3）

部署源（本地与云端相同）：

- Agent：`kagent-config/crds/agents.yaml`（现含 `sre-readonly`、`platform-readonly`、`metrics-readonly`）
- Harness：`kagent-config/crds/harness.yaml`（南大源 + 多架构 digest + `GODEBUG`）
- 总览：[docs/overview.md](docs/overview.md)

Harness 需要 substrate、workload 与一种运行时（当前 Go ADK）。`snapshotPolicy.location` 使用 `gs://ate-snapshots/kagent/`。

```bash
kubectl -n kagent get agents.api.kagent.dev,harnesses.api.kagent.dev
kubectl -n kagent describe agent sre-readonly
```

Ready 依赖模型/工具引用、Harness 兼容性与 **golden snapshot**（atelet 拉齐 workload 镜像）。CLI：先 `session create`，再 `invoke --session`。

`kagent-config/crds/agents/` 为草稿目录，**禁止 apply**；新增 Agent 须验收后并入 `agents.yaml` 再部署。
