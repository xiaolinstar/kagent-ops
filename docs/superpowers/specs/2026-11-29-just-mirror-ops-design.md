# Just 编排 + Mirror 收敛

**状态：** 已批准并实施中  
**相关：** [image-pull-architecture.md](../../image-pull-architecture.md)

## 决策

- 本仓 Mirror 优先（路径 A）；例外 B=Harness ADK 南大；例外 C=Helm OCI 南大网络为主。
- 运维入口用 `just`；scripts 仅保留薄封装。
- 删除路径 A rewrite（`use-image-mirrors.sh`）。
- 门禁为独立 `scripts/verify_image_pull_mode.rb`。

## 非目标

不上 Helmfile/OPA；不改 Agent 权限模型；本轮不做私有仓库同步。
