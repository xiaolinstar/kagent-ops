# 待办：上游 gVisor platform / systrap 问题

状态：**待办（上游）** / ops 过渡：**`platform=ptrace`**（WSL + ECS 上 systrap 均假 OOM；先跑通，等 Ubuntu/gVisor/kagent·Substrate 修好后再回 systrap）

## 背景摘要

- 现象：Agent `Ready=False`，`GoldenActorCrashed`；worker FATAL `creating process: out of memory`；主机内存充足。
- 本机验证：与 Substrate 同版本 `runsc release-20261102.0`  
  - `--platform=systrap` → 失败（假 OOM）  
  - `--platform=ptrace` → 成功；ops 补丁后 Agent Ready=True（WSL 实测）  
  - `--platform=kvm` → 成功（需 `/dev/kvm`，非 ECS 基线）  
- 环境对照：  
  - WSL2 + k3s：systrap 失败；ptrace 已跑通  
  - 云 Ubuntu 24.04 + k3s：systrap 失败（ECS 用同 ptrace 路径试跑）  
  - macOS：systrap 可成功  

## 上游已有线索（勿重复开同类 Bug）

- [agent-substrate/substrate#4163](https://github.com/agent-substrate/substrate/issues/4163)：WSL2 mirrored 下 systrap seccomp notify `EBUSY`，被误报成 OOM；建议透出真实错误、可配置 platform、文档说明。  
- 相关：[#3612](https://github.com/agent-substrate/substrate/issues/3612)（透出 sandbox 退出原因）

## 建议贡献路径

1. 在 **#4163** 下评论：附完整测试报告（环境矩阵、`runsc` 三平台、kagent/Substrate 1.0.1、kvm + `ate.dev/kvm` 后 Ready）。  
2. 云主机再跑一遍 `grep Seccomp /proc/1/status` + 主机 `runsc` 冒烟，确认是否同一根因。  
3. 与维护者确认后，向 **substrate** 提 Feature：WorkerPool/SandboxConfig 可配置 `runsc --platform`（kvm/systrap/ptrace）。  
4. kagent 侧最多补 debug/install 文档链接；业务仓不宜硬编码平台。

## 本仓库策略

- **过渡基线：** `cloud-install` 调用 `scripts/apply-gvisor-platform-ptrace.sh`（`deploy/cloud/ateworker-runsc-flags-ptrace.json`）；`values` **不**请求 `ate.dev/kvm`。  
- **ECS：** 拉本分支后 `just cloud-install <ctx>`；勿用改 WSL 网络 / 强制 kvm 当云方案。  
- **可选：** `just gvisor-ptrace`（补丁被 reconcile 冲掉后重打）；`just gvisor-kvm`（仅有 `/dev/kvm`）。  
- **上游修好 systrap 后：** 去掉 ptrace 强制，恢复默认。

**限制：** Deployment 补丁可能被 ate-controller reconcile 冲掉；冲掉后重跑 `just gvisor-ptrace`。

## 自检命令

```bash
./scripts/smoke-gvisor-host.sh                     # 需 sudo；对比 systrap/kvm
kubectl -n kagent get agent sre-readonly
kubectl -n kagent logs deploy/kagent-default --tail=50 | grep 'Platform:'   # 期望 ptrace
```
