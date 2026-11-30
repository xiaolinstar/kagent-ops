# 待办：上游 gVisor platform / systrap 问题

状态：**待办**（本迭代先用运维侧 `platform=kvm` 让 Linux k3s 跑起来；上游贡献单独开一轮）

## 背景摘要

- 现象：Agent `Ready=False`，`GoldenActorCrashed`；worker FATAL `creating process: out of memory`；主机内存充足。
- 本机验证：与 Substrate 同版本 `runsc release-20261102.0`  
  - `--platform=systrap` → 失败（同上文）  
  - `--platform=kvm` → 成功；打补丁后 Agent Ready=True  
- 环境对照（实测/计划写进报告）：  
  - WSL2 + k3s：失败（systrap）  
  - 云 Ubuntu 24.04 + k3s：失败（systrap，待补 Seccomp 诊断）  
  - macOS：可成功  

## 上游已有线索（勿重复开同类 Bug）

- [agent-substrate/substrate#4163](https://github.com/agent-substrate/substrate/issues/4163)：WSL2 mirrored 下 systrap seccomp notify `EBUSY`，被误报成 OOM；建议透出真实错误、可配置 platform、文档说明。  
- 相关：[#3612](https://github.com/agent-substrate/substrate/issues/3612)（透出 sandbox 退出原因）

## 建议贡献路径

1. 在 **#4163** 下评论：附完整测试报告（环境矩阵、`runsc` 三平台、kagent/Substrate 1.0.1、kvm + `ate.dev/kvm` 后 Ready）。  
2. 云主机再跑一遍 `grep Seccomp /proc/1/status` + 主机 `runsc` 冒烟，确认是否同一根因。  
3. 与维护者确认后，向 **substrate** 提 Feature：WorkerPool/SandboxConfig 可配置 `runsc --platform`（kvm/systrap/ptrace）。  
4. kagent 侧最多补 debug/install 文档链接；业务仓不宜硬编码平台。

## 本仓库临时方案（ops 迭代）

- `deploy/cloud/ateworker-runsc-flags-kvm.json`：`globalFlags` 含 `--platform=kvm`  
- `scripts/apply-gvisor-platform-kvm.sh`：ConfigMap 挂到 `/var/run/ko/internal_flags.json` + 申请 `ate.dev/kvm`  
- `just cloud-install` 在 Helm 之后自动调用（节点无 `/dev/kvm` 则跳过并告警）  
- `kagent-config/helm/values.yaml`：`substrateWorkerPool.template.resources` 请求 `ate.dev/kvm`

**限制：** Deployment 补丁可能被 ate-controller reconcile 冲掉；冲掉后重跑 `./scripts/apply-gvisor-platform-kvm.sh`。上游支持正式配置后删除此 workaround。

## 自检命令

```bash
./scripts/smoke-gvisor-host.sh          # 需 sudo；看 systrap vs kvm
./scripts/apply-gvisor-platform-kvm.sh
kubectl -n kagent get agent sre-readonly
kubectl -n kagent logs deploy/kagent-default --tail=50 | grep 'Platform:'
```
