# Environment keys (L0–L3)

本仓对齐 [dev-standards env-management](https://github.com/xiaolinstar/dev-standards/blob/main/playbook/env-management.md)（ADR-0009 / ADR-0012）。

| 层 | 内容 | 真源 |
| --- | --- | --- |
| L0 | 键名模板 | 本目录 `github/*.env.example` |
| L2 | CD SSH | GitHub 仓库级 Secrets / Variables；本地编写于 `~/.config/xiaolinstar/kagent-ops/github/` |
| L3 | DeepSeek 等 | 集群 `kagent-deepseek-runtime` 等；**不**进 Actions |

## category

**platform** · 仓库级 · 前缀 `SERVER_*`（不用 GitHub Environment / `DEPLOY_*`）。

## 本地初始化与同步

```bash
# 1) 从 L0 复制到 ~/.config（仅一次；已有文件需 --force）
~/AgentProjects/dev-standards/scripts/sync.sh env init-github-env --project kagent-ops

# 2) 编辑（Agent 不应改 ~/.config）
$EDITOR ~/.config/xiaolinstar/kagent-ops/github/variables.env
$EDITOR ~/.config/xiaolinstar/kagent-ops/github/secrets.env

# 3) 推送到 GitHub
~/AgentProjects/dev-standards/scripts/sync.sh env sync-github --project kagent-ops --dry-run
~/AgentProjects/dev-standards/scripts/sync.sh env sync-github --project kagent-ops
```

键清单见 [github/variables.env.example](github/variables.env.example) 与 [github/secrets.env.example](github/secrets.env.example)。

SSH：**默认填 `SERVER_PASSWORD`**（与 xiaolin-gateway 相同）。使用密钥时再配 `SERVER_SSH_KEY_FILE`，并清空密码；`SERVER_SSH_KNOWN_HOSTS` 在密码模式下不需要。

部署说明见 [cloud-deployment.md](../cloud-deployment.md)。
