import json
from pathlib import Path
import subprocess
import sys
import unittest

CHECKER = Path(__file__).resolve().parents[1] / 'scripts/check-agent-task.py'
URL = 'http://monitoring-kube-prometheus-prometheus.monitoring.svc:9090'
QUERY = 'count(kube_pod_info{namespace="kagent"})'

def part(kind, data):
    return {'metadata': {'kagent.dev/a2a/part-type': kind}, 'data': data}

def task(calls, error=False):
    parts = [part('function_call', dict(c, id=str(i))) for i, c in enumerate(calls)]
    parts += [part('function_response', {'id': str(i), 'response': {'isError': error, 'result': [{'value': [1, '5']}]}}) for i in range(len(calls))]
    return {'task': {'status': {'state': 'TASK_STATE_COMPLETED'}, 'artifacts': [{'parts': parts}]}}

class AgentTaskTest(unittest.TestCase):
    def check(self, data):
        return subprocess.run([sys.executable, str(CHECKER), 'metrics'], input=json.dumps(data), text=True, capture_output=True).returncode

    def test_valid_scoped_result(self):
        self.assertEqual(self.check(task([{'name': 'prometheus_query_tool', 'args': {'query': QUERY, 'prometheus_url': URL}}])), 0)

    def test_extra_bash_is_rejected(self):
        calls = [{'name': 'prometheus_query_tool', 'args': {'query': QUERY, 'prometheus_url': URL}}, {'name': 'bash', 'args': {'command': 'date'}}]
        self.assertNotEqual(self.check(task(calls)), 0)

    def test_extra_unscoped_query_is_rejected(self):
        calls = [{'name': 'prometheus_query_tool', 'args': {'query': q, 'prometheus_url': URL}} for q in (QUERY, 'count by(namespace)(kube_pod_info)')]
        self.assertNotEqual(self.check(task(calls)), 0)

    def test_failed_tool_is_rejected(self):
        self.assertNotEqual(self.check(task([{'name': 'prometheus_query_tool', 'args': {'query': QUERY, 'prometheus_url': URL}}], error=True)), 0)

if __name__ == '__main__':
    unittest.main()
