#!/usr/bin/env python3
"""Check real A2A artifacts, without trusting an agent's success statement."""
import json
import sys

mode = sys.argv[1]
task = json.load(sys.stdin)['task']
if task.get('status', {}).get('state') != 'TASK_STATE_COMPLETED':
    raise SystemExit('Task did not complete')
parts = [p for artifact in task.get('artifacts', []) for p in artifact.get('parts', [])]
calls = [p.get('data', {}) for p in parts if p.get('metadata', {}).get('kagent.dev/a2a/part-type') == 'function_call']
if mode == 'model':
    if calls:
        raise SystemExit('Unexpected tool invocation during model-only check')
    if not any('只读 SRE Agent 已连接模型' in p.get('text', '') for p in parts):
        raise SystemExit('Missing model response')
else:
    allowed_tool = 'prometheus_query_tool' if mode == 'metrics' else 'k8s_get_resources'
    if any(c.get('name') != allowed_tool for c in calls):
        raise SystemExit('Unexpected tool outside acceptance allowlist')
    expected_namespace = 'ate-system' if mode == 'platform' else 'kagent'
    if mode == 'metrics':
        matches = [c for c in calls
                   if c.get('args', {}).get('query', '').replace(' ', '') == 'count(kube_pod_info{namespace="kagent"})'
                   and c.get('args', {}).get('prometheus_url') == 'http://monitoring-kube-prometheus-prometheus.monitoring.svc:9090']
    else:
        matches = [c for c in calls if c.get('name') == 'k8s_get_resources'
                   and c.get('args', {}).get('namespace') == expected_namespace
                   and c.get('args', {}).get('resource_type') in ('pod', 'pods')
                   and c.get('args', {}).get('output') == 'custom-columns=NAME:.metadata.name,PHASE:.status.phase,READY:.status.containerStatuses[*].ready']
    if not matches or len(matches) != len(calls):
        raise SystemExit('Missing scoped tool invocation')
    responses = [p.get('data', {}) for p in parts if p.get('metadata', {}).get('kagent.dev/a2a/part-type') == 'function_response']
    responses = [r.get('response', {}) for r in responses if any(r.get('id') == c.get('id') for c in matches)]

    def expand(value):
        if isinstance(value, str):
            try:
                value = json.loads(value)
            except ValueError:
                pass
        yield value
        if isinstance(value, dict):
            for item in value.values():
                yield from expand(item)
        elif isinstance(value, list):
            for item in value:
                yield from expand(item)

    nodes = [node for response in responses for node in expand(response)]
    if any(isinstance(n, dict) and (n.get('isError') or n.get('error')) for n in nodes):
        raise SystemExit('Tool returned an error')
    if mode == 'metrics':
        if not any(isinstance(n, dict) and n.get('result') for n in nodes):
            raise SystemExit('Missing real Prometheus query results')
    else:
        expected = ('ate-', 'rustfs') if mode == 'platform' else ('kagent-controller',)
        if not any(isinstance(n, str) and any(name in n for name in expected) for n in nodes):
            raise SystemExit('Missing real Kubernetes output')
print('PASS: ' + mode)
