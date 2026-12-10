import http.server
import json
import pathlib
import subprocess
import threading
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class Handler(http.server.BaseHTTPRequestHandler):
    missing = False
    target_health = "up"

    def do_GET(self):
        if self.path.startswith('/api/v1/targets'):
            data = {'activeTargets': [{'labels': {'namespace': 'kagent', 'service': 'kagent-controller-metrics'}, 'health': type(self).target_health}, {'labels': {'job': 'business-health', 'instance': 'https://example.invalid/health'}, 'health': 'up'}]}
        else:
            data = {'result': [] if type(self).missing else [{'value': [0, '1']}]}
        body = json.dumps({'status': 'success', 'data': data}).encode()
        self.send_response(200)
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


class AcceptanceTest(unittest.TestCase):
    def test_missing_series_is_a_failure(self):
        server = http.server.HTTPServer(('127.0.0.1', 0), Handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            for missing, health, expected in [(False, "up", 0), (True, "up", 1), (False, "down", 1)]:
                Handler.missing = missing
                Handler.target_health = health
                result = subprocess.run([sys.executable, str(ROOT / 'scripts/check-prometheus.py'),
                                         'http://127.0.0.1:' + str(server.server_port)], capture_output=True)
                self.assertEqual(result.returncode, expected, result.stderr.decode())
        finally:
            server.shutdown()
            server.server_close()
            thread.join()

    def test_health_only_does_not_claim_private_metrics(self):
        Handler.missing = False
        Handler.target_health = 'up'
        server = http.server.HTTPServer(('127.0.0.1', 0), Handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            with tempfile.TemporaryDirectory() as folder:
                expected = pathlib.Path(folder) / 'expected.json'
                expected.write_text(json.dumps({'health_targets': ['https://example.invalid/health'], 'metrics_jobs': []}))
                cmd = [sys.executable, str(ROOT/'scripts/check-prometheus.py'), 'http://127.0.0.1:'+str(server.server_port), '--business-expected', str(expected)]
                full = subprocess.run(cmd, capture_output=True)
                self.assertEqual(full.returncode, 2, full.stderr.decode())
                health = subprocess.run(cmd+['--health-only'], capture_output=True)
                self.assertEqual(health.returncode, 0, health.stderr.decode())
                Handler.missing = True
                failed = subprocess.run(cmd+['--health-only'], capture_output=True)
                self.assertNotEqual(failed.returncode, 0)
        finally:
            server.shutdown();server.server_close();thread.join()


if __name__ == '__main__':
    unittest.main()
