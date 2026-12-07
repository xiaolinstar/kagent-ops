#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
api_url="${KAGENT_API_URL:-http://127.0.0.1:18083}"
python_bin="${PYTHON_BIN:-python3}"
if ! "$python_bin" --version >/dev/null 2>&1; then
  python_bin=/usr/bin/python3
  "$python_bin" --version >/dev/null
fi
umask 077
result_dir="${KAGENT_SMOKE_RESULTS_DIR:-.local/smoke-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$result_dir"
cli=("${KAGENT_CLI:-./kagent-darwin-arm64}" --api-url "$api_url" --gateway-url "$api_url" --timeout 180s)
for agent in sre-readonly platform-readonly metrics-readonly; do
  session_id="$("${cli[@]}" agent session create --agent "$agent" -o json | ruby -rjson -e 'puts JSON.parse(STDIN.read).fetch("session").fetch("id")')"
  case "$agent" in
    sre-readonly)
      "${cli[@]}" agent invoke --session "$session_id" --task '请只回复：只读 SRE Agent 已连接模型。不要调用工具。' -o json > "$result_dir/model.json"
      "$python_bin" scripts/check-agent-task.py model < "$result_dir/model.json"
      mode=sre
      task='仅调用一次 k8s_get_resources，namespace=kagent，resource_type=pods，output=custom-columns=NAME:.metadata.name,PHASE:.status.phase,READY:.status.containerStatuses[*].ready，列出名称和就绪状态。不要调用其他工具，不查询 Secret、ConfigMap 内容或日志。'
      ;;
    platform-readonly)
      mode=platform
      task='仅调用一次 k8s_get_resources，namespace=ate-system，resource_type=pods，output=custom-columns=NAME:.metadata.name,PHASE:.status.phase,READY:.status.containerStatuses[*].ready，仅报告名称和状态。不要查询其他命名空间，不调用其他工具。'
      ;;
    metrics-readonly)
      mode=metrics
      task='仅调用一次 prometheus_query_tool，使用 http://monitoring-kube-prometheus-prometheus.monitoring.svc:9090 查询 count(kube_pod_info{namespace="kagent"})，只报告真实返回值和原始数字时间戳。不要补充查询，不查其他命名空间，不调用其他工具，不转换时间戳。'
      ;;
  esac
  "${cli[@]}" agent invoke --session "$session_id" --task "$task" -o json > "$result_dir/$mode.json"
  "$python_bin" scripts/check-agent-task.py "$mode" < "$result_dir/$mode.json"
  echo "$agent session: $session_id"
done
echo "Acceptance artifacts: $result_dir"
