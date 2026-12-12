#!/usr/bin/env python3
"""Ops-owned loopback forwards and metric-key-only Secret sync. No business writes."""
import base64
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parent.parent
STATE = ROOT / '.local' / 'business-monitoring'
SOURCE = 'docker-desktop'
DESTINATION = 'kind-kagent'
SERVICES = (
    ('party-helper', 'party-helper-api', 18121, 8000, 'METRICS_TOKEN'),
    ('party-helper', 'party-helper-realtime', 18124, 8080, 'METRICS_TOKEN'),
    ('drinkzen', 'drinkzen-api', 18111, 18011, 'DRINKZEN_METRICS_TOKEN'),
)


def kube(context, *args, **kwargs):
    return subprocess.run(['kubectl', '--context', context, *args],
                          check=True, capture_output=True, **kwargs).stdout


def forward_command(namespace, service, local, remote):
    return ['kubectl', '--context', SOURCE, '-n', namespace, 'port-forward',
            '--address', '127.0.0.1', 'service/' + service, f'{local}:{remote}']


def owns_process(pid, command):
    result = subprocess.run(['ps', '-p', str(pid), '-o', 'args='], capture_output=True, text=True)
    return result.returncode == 0 and result.stdout.strip() == ' '.join(command)


def stop():
    for namespace, service, local, remote, _ in SERVICES:
        pidfile = STATE / (service + '.pid')
        if pidfile.exists():
            pid = int(pidfile.read_text())
            if owns_process(pid, forward_command(namespace, service, local, remote)):
                os.kill(pid, signal.SIGTERM)
            pidfile.unlink()
    print('Stopped only the three ops-owned metric port-forwards; scrape jobs now remain configured but unavailable.')


def metric_token(namespace, service, key):
    deployment = json.loads(kube(SOURCE, '-n', namespace, 'get', 'deployment', service, '-o', 'json'))
    # Inspect references, then request ONLY the agreed metric key. Never copy the app Secret.
    matches = []
    for container in deployment['spec']['template']['spec']['containers']:
        for reference in container.get('envFrom', []):
            name = reference.get('secretRef', {}).get('name')
            if name:
                value = kube(SOURCE, '-n', namespace, 'get', 'secret', name,
                             '-o', 'jsonpath={.data.' + key + '}').decode().strip()
                if value:
                    matches.append(value)
        for env in container.get('env', []):
            if env['name'] == key:
                ref = env.get('valueFrom', {}).get('secretKeyRef')
                if not ref:
                    raise ValueError(f'{service}: metric token must use a Secret reference')
                matches.append(kube(SOURCE, '-n', namespace, 'get', 'secret', ref['name'],
                                    '-o', 'jsonpath={.data.' + ref['key'] + '}').decode().strip())
    if len(set(matches)) != 1:
        raise ValueError(f'{service}: expected exactly one distinct {key} Secret value')
    encoded = matches[-1]
    token = base64.b64decode(encoded, validate=True)
    if len(token) < 32 or any(c in token for c in (b'\r', b'\n')):
        raise ValueError(f'{service}: invalid metric token format')
    return encoded


def start():
    # Validate every source before changing anything in the ops cluster.
    tokens = {service: metric_token(ns, service, key) for ns, service, _, _, key in SERVICES}
    kube(DESTINATION, 'get', 'namespace', 'monitoring')
    for service, token in tokens.items():
        secret = {'apiVersion': 'v1', 'kind': 'Secret', 'type': 'Opaque',
                  'metadata': {'namespace': 'monitoring', 'name': service + '-metrics',
                               'labels': {'app.kubernetes.io/managed-by': 'kagent-ops'}},
                  'data': {'token': token}}
        # Server-side apply avoids storing a second credential copy in last-applied annotations.
        kube(DESTINATION, 'apply', '--server-side', '--field-manager=kagent-ops-metrics',
             '-f', '-', input=json.dumps(secret).encode())
    for namespace, service, local, remote, _ in SERVICES:
        command = forward_command(namespace, service, local, remote)
        pidfile = STATE / (service + '.pid')
        if pidfile.exists() and owns_process(int(pidfile.read_text()), command):
            print(f'{service}: existing ops forward on 127.0.0.1:{local}')
            continue
        logfile = STATE / (service + '.log')
        with logfile.open('w') as log:
            process = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=log,
                                       stderr=subprocess.STDOUT, start_new_session=True)
        pidfile.write_text(str(process.pid))
        for _ in range(50):
            if process.poll() is not None:
                raise RuntimeError(f'{service}: port-forward failed; see {logfile}')
            if 'Forwarding from' in logfile.read_text():
                break
            time.sleep(0.1)
        else:
            raise RuntimeError(f'{service}: port-forward startup timed out; see {logfile}')
        print(f'{service}: ops forward on 127.0.0.1:{local}')
    print('Synced only three metric token keys to kind-kagent/monitoring; no business resources changed.')


if __name__ == '__main__':
    os.umask(0o077)
    STATE.mkdir(parents=True, exist_ok=True)
    try:
        if sys.argv[1:] == ['start']:
            start()
        elif sys.argv[1:] == ['stop']:
            stop()
        else:
            raise ValueError('Usage: local-business-monitoring.py start|stop')
    except subprocess.CalledProcessError as error:
        # Do not print command output: credential sync commands may carry Secret data.
        sys.exit(f'kubectl failed (exit {error.returncode}); check local contexts, service references and permissions.')
    except (ValueError, RuntimeError) as error:
        sys.exit(str(error))
