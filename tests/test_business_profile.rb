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
end
puts 'PASS: business profile rendering and missing-endpoint rejection'
