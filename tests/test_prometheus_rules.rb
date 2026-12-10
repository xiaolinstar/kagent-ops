# Test the actual production expression against live/deleted-Pod time series.
require 'yaml'
require 'tmpdir'
require 'open3'
require 'fileutils'
root = File.expand_path('..', __dir__)
rule = YAML.load_file(File.join(root, 'kagent-config/monitoring/prometheus-rules/kagent-platform-pod-health.yaml'))
expr = rule.fetch('spec').fetch('groups').flat_map { |g| g.fetch('rules') }.find { |r| r['alert'] == 'KagentPlatformPodRestartBurst' }.fetch('expr')
render = lambda do |dir|
  File.write(File.join(dir, 'rules.yaml'), YAML.dump(rule.fetch('spec')))
  tests = {
    'rule_files' => ['rules.yaml'], 'evaluation_interval' => '1m',
    'tests' => [{
      'interval' => '1m',
      'input_series' => [
        {'series' => 'kube_pod_container_status_restarts_total{namespace="kagent",pod="fixture",container="app"}', 'values' => '0 1 2 3 4 5 5 5 5 5 5 5 5 5 5 5'},
        {'series' => 'kube_pod_info{namespace="kagent",pod="fixture"}', 'values' => '1 1 1 1 1 1 1 1 1 1 1 stale _ _ _ _'}
      ],
      'promql_expr_test' => [
        {'expr' => expr, 'eval_time' => '2m', 'exp_samples' => []},
        {'expr' => expr, 'eval_time' => '10m', 'exp_samples' => [{'labels' => '{container="app",namespace="kagent",pod="fixture"}', 'value' => 5}]},
        {'expr' => expr, 'eval_time' => '12m', 'exp_samples' => []}
      ]
    }]
  }
  File.write(File.join(dir, 'test.yaml'), YAML.dump(tests))
end
if ARGV[0] == '--render-only'
  FileUtils.mkdir_p(ARGV.fetch(1))
  render.call(ARGV.fetch(1))
  puts 'Rendered Prometheus regression fixture (not executed)'
else
  Dir.mktmpdir('kagent-rule-test-') do |dir|
    render.call(dir)
    if ENV['PROMTOOL_DOCKER'] == '1'
      command = ['docker', 'run', '--rm', '--user', "#{Process.uid}:#{Process.gid}", '-v', "#{dir}:/rules:ro", '-w', '/rules', '--entrypoint', '/bin/promtool',
                 'quay.io/prometheus/prometheus:v3.14.0-distroless', 'test', 'rules', 'test.yaml']
    else
      command = [ENV.fetch('PROMTOOL', 'promtool'), 'test', 'rules', 'test.yaml']
    end
    out, err, status = Open3.capture3(*command, chdir: dir)
    print out
    warn err unless err.empty?
    abort 'Prometheus rule regression failed' unless status.success?
  end
end
