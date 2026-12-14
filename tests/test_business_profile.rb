require 'yaml'
require 'tmpdir'
require 'open3'
require 'json'
root = File.expand_path('..', __dir__)
Dir.chdir(root)
profile = YAML.load_file('kagent-config/business/tencent.yaml')
Dir.mktmpdir do |directory|
  input = File.join(directory, 'profile.yaml')
  output = File.join(directory, 'rendered')
  render = lambda do |data|
    File.write(input, YAML.dump(data))
    Open3.capture3('ruby', 'scripts/render-business-monitoring.rb', input, output)
  end
  _, error, status = render.call(profile)
  abort error unless status.success?
  production = JSON.parse(File.read(File.join(output, 'expected.json')))
  abort 'Expected 5 production health targets and 3 metrics jobs' unless production['health_targets'].size == 5 && production['metrics_jobs'].size == 3
  # Keep coverage for health-only profiles used before credential handoff.
  profile['projects'].each { |project| project['metrics'] = {'enabled' => false, 'url' => nil} }
  _, error, status = render.call(profile)
  abort error unless status.success?
  expected = JSON.parse(File.read(File.join(output, 'expected.json')))
  abort 'Expected 5 health targets, no fabricated metrics' unless expected['health_targets'].size == 5 && expected['metrics_jobs'].empty?
  profile['projects'][0]['metrics'] = {'enabled' => true, 'url' => 'http://10.0.0.10:8080/metrics'}
  _, error, status = render.call(profile)
  abort error unless status.success?
  values = YAML.load_file(File.join(output, 'values.yaml'))
  jobs = values.dig('prometheus', 'prometheusSpec', 'additionalScrapeConfigs')
  abort 'Missing enabled metrics target' unless jobs.last['static_configs'][0]['targets'] == ['10.0.0.10:8080']
  profile['projects'][0]['metrics']['url'] = nil
  _, _, status = render.call(profile)
  abort 'Accepted enabled metrics without an endpoint' if status.success?

  local = YAML.load_file('kagent-config/business/local.yaml')
  _, error, status = render.call(local)
  abort error unless status.success?
  spec = YAML.load_file(File.join(output, 'values.yaml')).dig('prometheus', 'prometheusSpec')
  jobs = spec['additionalScrapeConfigs'].reject { |job| job['job_name'] == 'business-health' }
  abort 'Expected all three local metric endpoints' unless jobs.map { |job| job['job_name'] }.sort == %w[business-metrics-drinkzen-api business-metrics-party-helper-api business-metrics-party-helper-realtime]
  abort 'Missing distinct Secret mounts' unless spec['secrets'].sort == %w[drinkzen-api-metrics party-helper-api-metrics party-helper-realtime-metrics]
  abort 'Lost project/service labels or credentials file' unless jobs.all? { |job| job['static_configs'][0]['labels']['service'] && job.dig('authorization', 'credentials_file').start_with?('/etc/prometheus/secrets/') && job['follow_redirects'] == false }
  resources = YAML.load_stream(File.read(File.join(output, 'resources.yaml')))
  dashboard = JSON.parse(resources.find { |item| item.dig('metadata', 'name') == 'business-health-dashboard' }.fetch('data').fetch('business-health.json'))
  abort 'Dashboard lost mixed visualizations' unless %w[stat timeseries table piechart bargauge].all? { |type| dashboard['panels'].any? { |panel| panel['type'] == type } }
  dashboard['panels'].select { |panel| (4..8).include?(panel['id']) }.each do |panel|
    abort 'Business HTTP panel includes health probes' unless panel['targets'].all? { |target| target['expr'].include?('path!~"/healthz|/readyz|/metrics|/online/metrics"') }
  end
  p95 = dashboard['panels'].find { |panel| panel['id'] == 7 }['targets'][0]['expr']
  abort 'Idle traffic can be presented as a valid P95' unless p95.include?('and on (project, service)')
  endpoint = local['projects'][0]['metrics']['endpoints'][0]
  endpoint['bearer_token_secret']['key'] = '../token'
  _, _, status = render.call(local)
  abort 'Accepted credentials file path traversal' if status.success?
  endpoint['bearer_token_secret']['key'] = 'token'
  local['projects'][0]['metrics']['endpoints'] << endpoint.dup
  _, _, status = render.call(local)
  abort 'Accepted duplicate metric job names' if status.success?
  local['projects'][0]['metrics']['endpoints'] = []
  _, _, status = render.call(local)
  abort 'Accepted enabled metrics without targets' if status.success?
end
puts 'PASS: cloud compatibility, three local metric jobs, Secret mounts and invalid-input rejection'
