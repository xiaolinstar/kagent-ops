#!/usr/bin/env ruby
# Render an explicit business profile into an isolated output directory.
require 'yaml'
require 'uri'
require 'fileutils'
require 'json'
require_relative 'lib/business-dashboard'
profile = YAML.load_file(ARGV.fetch(0))
output = ARGV.fetch(1)
cluster = profile.fetch('cluster')
abort 'Invalid cluster label' unless cluster.match?(/\A[a-z0-9][a-z0-9-]*\z/)

def http_url(value)
  uri = URI.parse(value.to_s)
  abort "Expected HTTP(S) endpoint" unless %w[http https].include?(uri.scheme) && uri.host && !uri.userinfo && !uri.fragment && !uri.query
  uri
end

health = []
metrics_jobs = []
metric_secrets = []
project_names = []
profile.fetch('projects').each do |project|
  name = project.fetch('name')
  abort 'Invalid or duplicate project name' unless name.match?(/\A[a-z0-9][a-z0-9-]*\z/) && !project_names.include?(name)
  project_names << name
  project.fetch('health').each do |target|
    http_url(target.fetch('url'))
    health << {'targets' => [target.fetch('url')], 'labels' => {'project' => name, 'service' => target.fetch('name'), 'target_cluster' => cluster}}
  end
  metrics = project.fetch('metrics')
  next unless metrics.fetch('enabled')
  endpoints = metrics.key?('endpoints') ? metrics.fetch('endpoints') : [metrics]
  abort 'Enabled metrics require at least one endpoint' if endpoints.empty?
  endpoint_names = []
  endpoints.each do |endpoint|
    service = endpoint['name']
    if metrics.key?('endpoints')
      abort 'Invalid or duplicate metrics endpoint name' unless service.is_a?(String) && service.match?(/\A[a-z0-9][a-z0-9-]*\z/) && !endpoint_names.include?(service)
      endpoint_names << service
    end
    uri = http_url(endpoint.fetch('url'))
    labels = {'project' => name, 'target_cluster' => cluster}
    labels['service'] = service if service
    job = {'job_name' => "business-metrics-#{name}#{service ? "-#{service}" : ''}", 'scheme' => uri.scheme, 'metrics_path' => uri.path.empty? ? '/metrics' : uri.path,
                   'scrape_interval' => '30s', 'scrape_timeout' => '10s',
                   'follow_redirects' => false,
                   'static_configs' => [{'targets' => [uri.authority], 'labels' => labels}]}
    if (secret = endpoint['bearer_token_secret'])
      secret_name, key = secret.fetch('name'), secret.fetch('key')
      abort 'Invalid bearer Secret name or key' unless secret_name.match?(/\A[a-z0-9](?:[-a-z0-9]*[a-z0-9])?\z/) && key.match?(/\A[a-zA-Z0-9_-]+\z/)
      metric_secrets << secret_name
      job['authorization'] = {'type' => 'Bearer', 'credentials_file' => "/etc/prometheus/secrets/#{secret_name}/#{key}"}
    end
    metrics_jobs << job
  end
end
abort 'No health targets configured' if health.empty?
health_job = {'job_name' => 'business-health', 'metrics_path' => '/probe', 'params' => {'module' => ['http_health']},
              'scrape_interval' => '30s', 'scrape_timeout' => '10s', 'static_configs' => health,
              'relabel_configs' => [
                {'source_labels' => ['__address__'], 'target_label' => '__param_target'},
                {'source_labels' => ['__param_target'], 'target_label' => 'instance'},
                {'target_label' => '__address__', 'replacement' => 'business-blackbox.monitoring.svc:9115'}]}
modules = {'modules' => {'http_health' => {'prober' => 'http', 'timeout' => '5s', 'http' => {'preferred_ip_protocol' => 'ip4', 'valid_status_codes' => [200, 204], 'follow_redirects' => false}}}}
metadata = {'name' => 'business-blackbox', 'namespace' => 'monitoring'}
labels = {'app.kubernetes.io/name' => 'business-blackbox'}
resources = [
  {'apiVersion' => 'v1', 'kind' => 'ConfigMap', 'metadata' => metadata, 'data' => {'blackbox.yaml' => YAML.dump(modules)}},
  {'apiVersion' => 'apps/v1', 'kind' => 'Deployment', 'metadata' => metadata,
   'spec' => {'replicas' => 1, 'selector' => {'matchLabels' => labels}, 'template' => {'metadata' => {'labels' => labels}, 'spec' => {
     'automountServiceAccountToken' => false,
     'securityContext' => {'runAsNonRoot' => true, 'runAsUser' => 65534, 'seccompProfile' => {'type' => 'RuntimeDefault'}},
     'containers' => [{'name' => 'blackbox', 'image' => profile.fetch('blackbox_image'), 'args' => ['--config.file=/config/blackbox.yaml'],
       'ports' => [{'name' => 'http', 'containerPort' => 9115}],
       'securityContext' => {'allowPrivilegeEscalation' => false, 'readOnlyRootFilesystem' => true, 'capabilities' => {'drop' => ['ALL']}},
       'resources' => {'requests' => {'cpu' => '20m', 'memory' => '32Mi'}, 'limits' => {'cpu' => '200m', 'memory' => '128Mi'}},
       'readinessProbe' => {'httpGet' => {'path' => '/-/healthy', 'port' => 'http'}},
       'volumeMounts' => [{'name' => 'config', 'mountPath' => '/config', 'readOnly' => true}]}],
     'volumes' => [{'name' => 'config', 'configMap' => {'name' => 'business-blackbox'}}]}}}},
  {'apiVersion' => 'v1', 'kind' => 'Service', 'metadata' => metadata, 'spec' => {'selector' => labels, 'ports' => [{'name' => 'http', 'port' => 9115, 'targetPort' => 'http'}]}},
  {'apiVersion' => 'monitoring.coreos.com/v1', 'kind' => 'PrometheusRule', 'metadata' => {'name' => 'business-health', 'namespace' => 'monitoring', 'labels' => {'release' => 'monitoring'}},
   'spec' => {'groups' => [{'name' => 'business-health', 'rules' => [
     {'alert' => 'BusinessHealthProbeFailed', 'expr' => 'probe_success{job="business-health"} == 0', 'for' => '2m', 'labels' => {'severity' => 'warning'},
      'annotations' => {'summary' => 'Health probe failed for {{ $labels.project }}/{{ $labels.service }}'}},
     {'alert' => 'BusinessProbeExporterUnavailable', 'expr' => 'up{job="business-health"} == 0', 'for' => '2m', 'labels' => {'severity' => 'warning'}}]}]}}
]
dashboard = business_dashboard(cluster)
resources << {'apiVersion' => 'v1', 'kind' => 'ConfigMap',
              'metadata' => {'name' => 'business-health-dashboard', 'namespace' => 'monitoring', 'labels' => {'grafana_dashboard' => '1'}},
              'data' => {'business-health.json' => JSON.generate(dashboard)}}
FileUtils.mkdir_p(output)
File.write(File.join(output, 'resources.yaml'), resources.map { |r| YAML.dump(r) }.join)
values = {'prometheus' => {'prometheusSpec' => {'additionalScrapeConfigs' => [health_job] + metrics_jobs}}}
values['prometheus']['prometheusSpec']['secrets'] = metric_secrets.uniq unless metric_secrets.empty?
File.write(File.join(output, 'values.yaml'), YAML.dump(values))
File.write(File.join(output, 'expected.json'), JSON.pretty_generate({'health_targets' => health.flat_map { |s| s['targets'] }, 'metrics_jobs' => metrics_jobs.map { |s| s['job_name'] }}))
puts "Rendered #{health.length} health endpoints and #{metrics_jobs.length} metrics jobs into #{output}"
