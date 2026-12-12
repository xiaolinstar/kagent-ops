# App-native dashboard shared by environment profiles; no dashboard edits in the UI.
def business_dashboard(cluster)
  datasource = {'type' => 'prometheus', 'uid' => 'prometheus'}
  selector = 'job=~"business-metrics-.*",path!~"/healthz|/readyz|/metrics|/online/metrics"'
  combine = lambda do |suffix, operation, window, extra = ''|
    "(#{operation}(party_helper_api_http_request#{suffix}{#{selector}#{extra}}[#{window}]) or #{operation}(drinkzen_http_request#{suffix}{#{selector}#{extra}}[#{window}]))"
  end
  requests = combine.call('s_total', 'rate', '5m')
  counts = combine.call('s_total', 'increase', '15m')
  errors = combine.call('s_total', 'increase', '15m', ',status_code=~"5.."')
  buckets = combine.call('_duration_seconds_bucket', 'rate', '5m')
  totals = "sum by (project, service) (#{counts})"
  ratio = "((sum by (project, service) (#{errors}) or (0 * #{totals})) / #{totals}) and (#{totals} > 0)"
  panels = []
  add = lambda do |id, title, type, x, y, w, h, expr, legend, unit = 'short', instant = false|
    panel = {'id' => id, 'title' => title, 'type' => type, 'datasource' => datasource,
      'gridPos' => {'x' => x, 'y' => y, 'w' => w, 'h' => h},
      'fieldConfig' => {'defaults' => {'unit' => unit, 'color' => {'mode' => 'palette-classic'}, 'noValue' => '暂无数据'}, 'overrides' => []},
      'targets' => [{'refId' => 'A', 'datasource' => datasource, 'expr' => expr, 'legendFormat' => legend, 'instant' => instant, 'range' => !instant}]}
    if type == 'timeseries'
      panel['fieldConfig']['defaults']['custom'] = {'drawStyle' => 'line', 'lineInterpolation' => 'smooth', 'lineWidth' => 2, 'fillOpacity' => 8, 'showPoints' => 'never', 'spanNulls' => false}
      panel['options'] = {'legend' => {'displayMode' => 'table', 'placement' => 'bottom', 'calcs' => ['lastNotNull']}, 'tooltip' => {'mode' => 'multi', 'sort' => 'desc'}}
    elsif type == 'stat'
      panel['options'] = {'reduceOptions' => {'calcs' => ['lastNotNull'], 'fields' => '', 'values' => false},
        'colorMode' => 'value', 'graphMode' => 'none', 'textMode' => 'value_and_name', 'wideLayout' => true}
    end
    panels << panel
    panel
  end
  panels << {'id' => 1, 'title' => '', 'type' => 'text', 'gridPos' => {'x' => 0, 'y' => 0, 'w' => 24, 'h' => 3},
    'options' => {'mode' => 'markdown', 'content' => "## 业务运行概览 · #{cluster}\n业务请求已排除健康探针；低流量时延迟可能为空。状态卡看当前值，趋势图看变化。"}}
  [
    [2, '接口健康', 0, 'probe_success{job="business-health"}'],
    [3, '指标采集', 6, 'up{job=~"business-metrics-.*"}']
  ].each do |id, title, x, expr|
    panel = add.call(id, title, 'stat', x, 3, 6, 5, expr, '{{project}}/{{service}}', 'short', true)
    panel['fieldConfig']['defaults'].merge!({'min' => 0, 'max' => 1, 'color' => {'mode' => 'thresholds'},
      'thresholds' => {'mode' => 'absolute', 'steps' => [{'color' => 'red', 'value' => nil}, {'color' => 'green', 'value' => 1}]},
      'mappings' => [{'type' => 'value', 'options' => {'0' => {'text' => '异常', 'color' => 'red'}, '1' => {'text' => '正常', 'color' => 'green'}}}]})
    panel['options']['colorMode'] = 'background_solid'
  end
  panel = add.call(4, '业务请求 · 近 15 分钟', 'stat', 12, 3, 6, 5, totals, '{{project}}/{{service}}', 'short', true)
  panel['fieldConfig']['defaults']['decimals'] = 0
  panel['description'] = '排除健康、就绪及指标端点。increase 是按采集间隔外推的估算请求数。'
  panel = add.call(5, '业务 5xx 比例 · 近 15 分钟', 'stat', 18, 3, 6, 5, ratio, '{{project}}/{{service}}', 'percentunit', true)
  panel['fieldConfig']['defaults'].merge!({'noValue' => '无业务请求', 'color' => {'mode' => 'thresholds'},
    'thresholds' => {'mode' => 'absolute', 'steps' => [{'color' => 'green', 'value' => nil}, {'color' => 'orange', 'value' => 0.01}, {'color' => 'red', 'value' => 0.05}]}})
  panel['description'] = '无请求时不显示为 0% 成功；颜色仅用于浏览，不代表已配置生产告警或 SLO。'
  add.call(6, '业务 QPS', 'timeseries', 0, 8, 12, 8, "sum by (project, service) (#{requests})", '{{project}}/{{service}}', 'reqps')
  panel = add.call(7, '业务 P95 延迟', 'timeseries', 12, 8, 12, 8, "histogram_quantile(0.95, sum by (le, project, service) (#{buckets})) and on (project, service) (sum by (project, service) (#{requests}) > 0)", '{{project}}/{{service}}', 's')
  panel['description'] = '使用最近 5 分钟直方图估算；无业务请求时没有有效 P95，不以探针延迟替代。'
  panel = add.call(8, '业务响应状态分布 · 近 15 分钟', 'piechart', 0, 16, 8, 8,
    "sum by (project, status_code) (#{counts}) > 0", '{{project}} · {{status_code}}', 'short', true)
  panel['options'] = {'pieType' => 'donut', 'displayLabels' => ['percent'],
    'legend' => {'displayMode' => 'table', 'placement' => 'bottom', 'values' => ['value', 'percent']},
    'reduceOptions' => {'calcs' => ['lastNotNull'], 'fields' => '', 'values' => false}}
  panel['description'] = '无请求时图形为空，避免把历史累计计数当作本次窗口流量。'
  panel = add.call(9, 'Realtime · 房间与连接', 'bargauge', 8, 16, 8, 8,
    '{job=~"business-metrics-.*",__name__=~"party_helper_online_rooms|party_helper_online_connections"}', '{{__name__}}', 'short', true)
  panel['fieldConfig']['defaults']['min'] = 0
  panel['fieldConfig']['overrides'] = [
    {'matcher' => {'id' => 'byName', 'options' => 'party_helper_online_rooms'}, 'properties' => [{'id' => 'displayName', 'value' => '房间'}]},
    {'matcher' => {'id' => 'byName', 'options' => 'party_helper_online_connections'}, 'properties' => [{'id' => 'displayName', 'value' => '连接'}]}
  ]
  panel['options'] = {'orientation' => 'horizontal', 'displayMode' => 'gradient', 'showUnfilled' => true,
    'reduceOptions' => {'calcs' => ['lastNotNull'], 'fields' => '', 'values' => false}}
  panel['description'] = '柱长自动缩放，只比较当前数量，不表示容量使用率。'
  panel = add.call(10, 'Realtime · 反馈队列', 'stat', 16, 16, 8, 8,
    '{job=~"business-metrics-.*",__name__=~"party_helper_online_feedback_pending|party_helper_online_feedback_quarantined"}', '{{__name__}}', 'short', true)
  panel['fieldConfig']['overrides'] = [
    {'matcher' => {'id' => 'byName', 'options' => 'party_helper_online_feedback_pending'}, 'properties' => [{'id' => 'displayName', 'value' => '待投递'}]},
    {'matcher' => {'id' => 'byName', 'options' => 'party_helper_online_feedback_quarantined'}, 'properties' => [{'id' => 'displayName', 'value' => '隔离'}]}
  ]
  panel = add.call(11, '采集详情 · 当前样本数', 'table', 0, 24, 12, 8,
    'scrape_samples_scraped{job=~"business-metrics-.*"}', '{{project}}/{{service}}', 'short', true)
  panel['targets'][0]['format'] = 'table'
  panel['transformations'] = [{'id' => 'organize', 'options' => {
    'excludeByName' => {'Time' => true, '__name__' => true, 'instance' => true, 'job' => true, 'target_cluster' => true},
    'indexByName' => {'project' => 0, 'service' => 1, 'Value' => 2},
    'renameByName' => {'project' => '项目', 'service' => '服务', 'Value' => '样本数'}}}]
  panel['options'] = {'showHeader' => true, 'cellHeight' => 'md', 'footer' => {'show' => false}}
  add.call(12, '进程常驻内存', 'timeseries', 12, 24, 12, 8,
    'process_resident_memory_bytes{job=~"business-metrics-.*"}', '{{project}}/{{service}}', 'bytes')
  panel = add.call(13, '探针请求 QPS · 与业务流量分开', 'timeseries', 0, 32, 12, 7,
    'sum by (project, service) (rate(party_helper_api_http_requests_total{job=~"business-metrics-.*",path=~"/healthz|/readyz"}[5m]) or rate(drinkzen_http_requests_total{job=~"business-metrics-.*",path=~"/healthz|/readyz"}[5m]))', '{{project}}/{{service}}', 'reqps')
  panel['description'] = '包含业务集群原有健康探针与本项目黑盒探针，不代表真实用户访问。'
  add.call(14, '指标抓取耗时', 'timeseries', 12, 32, 12, 7,
    'scrape_duration_seconds{job=~"business-metrics-.*"}', '{{project}}/{{service}}', 's')
  {'title' => "Business Health (#{cluster})", 'uid' => 'kagent-business-health', 'schemaVersion' => 39,
    'tags' => ['business', 'kagent-ops'], 'editable' => false, 'timezone' => 'browser',
    'refresh' => '30s', 'time' => {'from' => 'now-1h', 'to' => 'now'}, 'panels' => panels}
end
