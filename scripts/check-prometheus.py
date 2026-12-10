#!/usr/bin/env python3
"""Validate platform telemetry, optionally the targets of a rendered business profile."""
import argparse
import json
import urllib.parse
import urllib.request

parser = argparse.ArgumentParser()
parser.add_argument('url')
parser.add_argument('--business-expected')
parser.add_argument('--health-only', action='store_true')
args = parser.parse_args()
if args.health_only and not args.business_expected:
    parser.error('--health-only requires --business-expected')

def request(path, params=None):
    suffix = '?' + urllib.parse.urlencode(params) if params else ''
    with urllib.request.urlopen(args.url.rstrip('/') + path + suffix, timeout=15) as response:
        data = json.load(response)
    if data.get('status') != 'success':
        raise RuntimeError('Prometheus API returned an error')
    return data['data']

def query(expression):
    result = request('/api/v1/query', {'query': expression})['result']
    if not result or not any(float(row['value'][1]) > 0 for row in result):
        raise RuntimeError('Missing positive series for ' + expression)

for namespace in ('kagent', 'ate-system'):
    query('count(kube_pod_info{namespace="' + namespace + '"})')
targets = request('/api/v1/targets')['activeTargets']
controller = [t for t in targets if t.get('labels', {}).get('namespace') == 'kagent'
              and 'controller' in t.get('labels', {}).get('service', '')]
if not controller or any(t['health'] != 'up' for t in controller):
    raise RuntimeError('Controller metrics target is missing or unhealthy')
print('PASS: namespace series and controller metrics targets')

if args.business_expected:
    with open(args.business_expected) as source:
        expected = json.load(source)
    for endpoint in expected['health_targets']:
        matches = [t for t in targets if t.get('labels', {}).get('job') == 'business-health'
                   and t.get('labels', {}).get('instance') == endpoint]
        if len(matches) != 1 or matches[0]['health'] != 'up':
            raise RuntimeError('Missing or unhealthy probe scrape: ' + endpoint)
        query('probe_success{job="business-health",instance=' + json.dumps(endpoint) + '}')
    if args.health_only:
        print('PASS: business health targets (private metrics not included)')
        raise SystemExit(0)
    for job in expected['metrics_jobs']:
        matches = [t for t in targets if t.get('labels', {}).get('job') == job]
        if not matches or any(t['health'] != 'up' for t in matches):
            raise RuntimeError('Missing or unhealthy metrics target: ' + job)
        query('scrape_samples_scraped{job=' + json.dumps(job) + '}')
    print('PASS: business health and configured metrics targets')
    if not expected['metrics_jobs']:
        print('PENDING: business metrics endpoints are not configured')
        raise SystemExit(2)
