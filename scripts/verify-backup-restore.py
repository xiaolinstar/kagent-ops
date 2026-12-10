#!/usr/bin/env python3
"""Verify platform PostgreSQL logical backups in an isolated, disposable database."""
import argparse
import datetime
import json
import os
from pathlib import Path
import subprocess
import uuid

parser = argparse.ArgumentParser()
parser.add_argument('context')
args = parser.parse_args()
if args.context in ('docker-desktop', 'kind-kagent') or args.context.startswith('-'):
    parser.error('Select the dedicated cloud context')
os.umask(0o077)
stamp = datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%d-%H%M%S')
work = Path('.local/recovery') / stamp
work.mkdir(parents=True)
namespace = 'kagent-recovery-' + stamp.lower()
admin = 'postgres'
restore_db = 'recovery_check_db'
k = ['kubectl', '--context', args.context]

def run(cmd, **kwargs):
    return subprocess.run(cmd, check=True, **kwargs)

def source(command):
    return k + ['-n', 'kagent', 'exec', 'deploy/kagent-postgresql', '-c', 'postgresql', '--'] + command

def target(command, stdin=False):
    return k + ['-n', namespace, 'exec'] + (['-i'] if stdin else []) + ['postgres-restore', '--'] + command

def dump(command, name):
    p = work / name
    with p.open('wb') as out, (work / (name + '.log')).open('wb') as err:
        run(command, stdout=out, stderr=err)
    return p

# No source writes, role passwords, or credentials are printed or copied into reports.
databases = subprocess.check_output(source(['psql', '-XAt', '-U', 'postgres', '-d', 'postgres', '-c',
    "SELECT datname FROM pg_database WHERE NOT datistemplate ORDER BY datname"])).decode().splitlines()
globals_file = dump(source(['pg_dumpall', '-U', 'postgres', '--globals-only', '--no-role-passwords']), 'roles.sql')
# Preserve PostgreSQL's original bootstrap-superuser identity for PG18
# GRANTED BY semantics. Only its duplicate CREATE ROLE is omitted on replay;
# ALTER ROLE and every original grant are retained in the restore copy.
roles_restore = work / 'roles-restore.sql'
roles_lines = globals_file.read_text().splitlines()
if 'CREATE ROLE postgres;' not in roles_lines:
    raise RuntimeError('Expected source bootstrap role postgres')
roles_restore.write_text('\n'.join(line for line in roles_lines if line != 'CREATE ROLE postgres;') + '\n')
if restore_db in databases:
    raise RuntimeError('Restore control database must not overlap a source database')
backups = []
for index, database in enumerate(databases):
    path = dump(source(['pg_dump', '-U', 'postgres', '-d', database, '--create', '--clean', '--if-exists']), 'database-' + str(index) + '.sql')
    backups.append((database, path))
print('PASS: logical backups saved privately at ' + str(work), flush=True)
created = False
try:
    run(k + ['create', 'namespace', namespace], stdout=subprocess.DEVNULL)
    created = True
    network = {'apiVersion': 'networking.k8s.io/v1', 'kind': 'NetworkPolicy', 'metadata': {'name': 'isolated', 'namespace': namespace},
               'spec': {'podSelector': {}, 'policyTypes': ['Ingress', 'Egress'], 'ingress': [], 'egress': []}}
    run(k + ['apply', '-f', '-'], input=json.dumps(network).encode(), stdout=subprocess.DEVNULL)
    pod = {'apiVersion': 'v1', 'kind': 'Pod', 'metadata': {'name': 'postgres-restore', 'namespace': namespace}, 'spec': {
        'automountServiceAccountToken': False, 'restartPolicy': 'Never', 'terminationGracePeriodSeconds': 5,
        'containers': [{'name': 'postgres', 'image': 'postgres:18-alpine@sha256:9a8afca54e7861fd90fab5fdf4c42477a6b1cb7d293595148e674e0a3181de15',
            'env': [{'name': 'POSTGRES_USER', 'value': admin}, {'name': 'POSTGRES_DB', 'value': restore_db},
                    {'name': 'POSTGRES_PASSWORD', 'value': uuid.uuid4().hex}],
            'resources': {'requests': {'cpu': '50m', 'memory': '128Mi'}, 'limits': {'cpu': '1', 'memory': '512Mi'}},
            'readinessProbe': {'exec': {'command': ['pg_isready', '-U', admin, '-d', restore_db]}, 'initialDelaySeconds': 2, 'periodSeconds': 2},
            'volumeMounts': [{'name': 'data', 'mountPath': '/var/lib/postgresql'}]}],
        'volumes': [{'name': 'data', 'emptyDir': {}}]}}
    run(k + ['apply', '-f', '-'], input=json.dumps(pod).encode(), stdout=subprocess.DEVNULL)
    run(k + ['-n', namespace, 'wait', '--for=condition=Ready', 'pod/postgres-restore', '--timeout=180s'])
    for path in [roles_restore] + [p for _, p in backups]:
        with path.open('rb') as data, (work / 'restore.log').open('ab') as log:
            run(target(['psql', '-X', '-v', 'ON_ERROR_STOP=1', '-U', admin, '-d', restore_db], True), stdin=data, stdout=log, stderr=log)
    checked_tables = 0
    for database, path in backups:
        expected = {}
        table = None
        for line in path.read_text().splitlines():
            if table is not None:
                if line == r'\.':
                    table = None
                else:
                    expected[table] += 1
            elif line.startswith('COPY ') and line.endswith(' FROM stdin;'):
                table = line[5:].split(' (', 1)[0]
                expected[table] = 0
        for table, count in expected.items():
            actual = int(subprocess.check_output(target(['psql', '-XAt', '-U', 'postgres', '-d', database, '-c', 'SELECT count(*) FROM ' + table])).decode().strip())
            if actual != count:
                raise RuntimeError('Restored table count differs from backup')
            checked_tables += 1
    if checked_tables == 0:
        raise RuntimeError('No application tables verified')
    report = {'status': 'passed', 'source_context': args.context, 'databases': len(backups), 'copy_tables_verified': checked_tables,
              'backup_path': str(work), 'isolated_namespace': namespace, 'scope': 'PostgreSQL logical data and roles only; no full-cluster or RustFS restore'}
    (work / 'report.json').write_text(json.dumps(report, indent=2))
    print('PASS: isolated restore verified ' + str(checked_tables) + ' tables across ' + str(len(backups)) + ' databases', flush=True)
finally:
    if created:
        run(k + ['delete', 'namespace', namespace, '--wait=true', '--timeout=180s'])
