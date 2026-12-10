#!/usr/bin/env bash
# Offline checks when matching chart caches exist; otherwise fetch pinned public charts.
set -euo pipefail
root="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$root"
python_bin="${PYTHON_BIN:-python3}"
"$python_bin" --version >/dev/null 2>&1 || python_bin=/usr/bin/python3
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
for executable in helm ruby git just; do command -v "$executable" >/dev/null; done
git diff --check
while IFS= read -r file; do bash -n "$file"; done < <(git ls-files '*.sh')
while IFS= read -r file; do ruby -c "$file" >/dev/null; done < <(git ls-files '*.rb')
ruby scripts/verify_image_pull_mode.rb
just --list >/dev/null
"$python_bin" -m unittest discover -s tests -p 'test_*.py'
bash tests/test_chart_selection.sh
ruby tests/test_business_profile.rb
if [[ -f tests/test_prometheus_rules.rb ]]; then
  if [[ "${PROMTOOL_DOCKER:-}" == 1 ]] || command -v "${PROMTOOL:-promtool}" >/dev/null 2>&1; then
    ruby tests/test_prometheus_rules.rb
  else
    echo 'NOTE: promtool unavailable locally; CI executes the real Prometheus regression in Docker.'
  fi
fi
ruby scripts/render-business-monitoring.rb kagent-config/business/tencent.yaml "$work/business"

# Validation runs on GitHub-hosted runners; use official public chart sources.
# Runtime registry/mirror settings in the target manifests remain unchanged.
version="$(ruby -ryaml -e 'puts YAML.load_file("kagent-install-config.yaml").dig("install","kagent","version")')"
monitor_version="$(ruby -ryaml -e 'puts YAML.load_file("kagent-config/monitoring/chart.yaml").fetch("version")')"
fetch_chart() {
  local name="$1" version="$2" repository="$3" cached="artifacts/helm/$1-$2.tgz"
  if [[ -f "$cached" ]]; then
    source scripts/lib/chart.sh
    select_chart "$name" "$version" "$repository"
  else
    case "$repository" in
      oci://*) helm pull "${repository%/}/$name" --version "$version" --destination "$work" >&2 ;;
      *) helm pull "$name" --repo "$repository" --version "$version" --destination "$work" >&2 ;;
    esac
    helm show chart "$work/$name-$version.tgz" | ruby -ryaml -e 'x=YAML.load(STDIN.read); abort "Chart identity mismatch" unless x["name"]==ARGV[0] && x["version"]==ARGV[1]' "$name" "$version"
    echo "$work/$name-$version.tgz"
  fi
}
kagent_chart="$(fetch_chart kagent "$version" oci://ghcr.io/kagent-dev/kagent/helm)"
monitor_chart="$(fetch_chart kube-prometheus-stack "$monitor_version" https://prometheus-community.github.io/helm-charts)"
helm template kagent "$kagent_chart" -n kagent --kube-version 1.37.0 --api-versions monitoring.coreos.com/v1 \
  -f kagent-config/helm/values.yaml > "$work/kagent.yaml"
helm template monitoring "$monitor_chart" -n monitoring --kube-version 1.37.0 --api-versions monitoring.coreos.com/v1 \
  -f kagent-config/monitoring/values-kagent-platform.yaml -f "$work/business/values.yaml" > "$work/monitoring.yaml"
ruby -ryaml -e 'ARGV.each{|p| YAML.load_stream(File.read(p))}; puts "PASS: pinned platform, monitoring and business manifests rendered"' \
  "$work/kagent.yaml" "$work/monitoring.yaml" "$work/business/resources.yaml" kagent-config/monitoring/grafana-pvc.yaml
