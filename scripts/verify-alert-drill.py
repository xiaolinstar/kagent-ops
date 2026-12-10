#!/usr/bin/env python3
"""Trigger and resolve real platform rules using only bounded disposable Pods."""
import argparse,datetime,json,os,pathlib,re,subprocess,time,urllib.request
p=argparse.ArgumentParser();p.add_argument('context');args=p.parse_args()
if args.context in ('kind-kagent','docker-desktop') or args.context.startswith('-'):p.error('Select the dedicated cloud context')
os.umask(0o077);work=pathlib.Path('.local/alert-drill')/datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%d-%H%M%S');work.mkdir(parents=True)
k=['kubectl','--context',args.context]; names=['ops-drill-oom','ops-drill-restarts']; created=[];forward=None;log=None

def run(cmd,**kwargs):return subprocess.run(cmd,check=True,**kwargs)
def get(url):
 with urllib.request.urlopen(url,timeout=15) as r:return json.load(r)['data']
try:
 # Avoid overwriting unrelated objects left by a separate operator.
 for name in names:
  x=subprocess.run(k+['-n','kagent','get','pod',name,'--ignore-not-found','-o','name'],capture_output=True,text=True,check=True)
  if x.stdout.strip():raise RuntimeError('Drill Pod already exists: '+name)
 for name in names:
  oom=name.endswith('oom')
  command=['python3','-c','import time; time.sleep(4); data=bytearray(128*1024*1024); time.sleep(30)'] if oom else ['python3','-c','import time; time.sleep(2); raise SystemExit(1)']
  pod={'apiVersion':'v1','kind':'Pod','metadata':{'name':name,'namespace':'kagent','labels':{'app.kubernetes.io/name':'ops-alert-drill'}},'spec':{'automountServiceAccountToken':False,'restartPolicy':'Always','terminationGracePeriodSeconds':1,'securityContext':{'runAsNonRoot':True,'runAsUser':65534,'seccompProfile':{'type':'RuntimeDefault'}},'containers':[{'name':'drill','image':'quay.io/kiwigrid/k8s-sidecar:2.11.2','command':command,'resources':{'requests':{'cpu':'5m','memory':'8Mi'},'limits':{'cpu':'100m','memory':'32Mi' if oom else '64Mi'}},'securityContext':{'allowPrivilegeEscalation':False,'readOnlyRootFilesystem':True,'capabilities':{'drop':['ALL']}}}]}}
  run(k+['apply','-f','-'],input=json.dumps(pod).encode(),stdout=subprocess.DEVNULL);created.append(name)
 log=(work/'forward.log').open('w');forward=subprocess.Popen(k+['-n','monitoring','port-forward','svc/monitoring-kube-prometheus-prometheus',':9090','--address','127.0.0.1'],stdout=log,stderr=subprocess.STDOUT)
 for _ in range(50):
  m=re.search(r'Forwarding from 127.0.0.1:(\d+)',(work/'forward.log').read_text())
  if m:break
  time.sleep(.2)
 else:raise RuntimeError('Prometheus forward not ready')
 base='http://127.0.0.1:'+m.group(1)+'/api/v1/';seen={};start=time.monotonic()
 expected={'KagentPlatformPodOOMKilled':names[0],'KagentPlatformPodRestartBurst':names[1]}
 while time.monotonic()-start<780:
  alerts=get(base+'alerts')['alerts']
  for alert in alerts:
   labels=alert.get('labels',{});name=labels.get('alertname')
   if name in expected and labels.get('pod')==expected[name] and alert.get('state')=='firing':
    if name not in seen:print('PASS: real rule firing',name,flush=True)
    seen[name]=True
  if len(seen)==len(expected):break
  time.sleep(10)
 else:raise RuntimeError('Actual platform rule did not fire: '+str(set(expected)-set(seen)))
 for name in created:run(k+['-n','kagent','delete','pod',name,'--wait=true','--timeout=60s'],stdout=subprocess.DEVNULL)
 created.clear()
 for _ in range(36):
  alerts=get(base+'alerts')['alerts'];remaining=[a for a in alerts if a.get('labels',{}).get('pod') in names]
  if not remaining:break
  time.sleep(10)
 else:raise RuntimeError('Drill alert did not resolve after test Pod cleanup')
 report={'status':'passed','triggered':sorted(seen),'resolved':True,'workload_scope':'only disposable ops-drill-* Pods in kagent','alertmanager':'unchanged/disabled'}
 (work/'report.json').write_text(json.dumps(report,indent=2));print('PASS: both production rules fired and resolved; test Pods cleaned',flush=True)
finally:
 for name in created:subprocess.run(k+['-n','kagent','delete','pod',name,'--wait=false'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
 if forward:
  forward.terminate()
  try:forward.wait(timeout=5)
  except subprocess.TimeoutExpired:forward.kill();forward.wait()
 if log:log.close()
