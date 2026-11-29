#!/usr/bin/env bash
# Optional offline/CI cache. Prefer: just cache-charts
# Online installs use NJU OCI directly (docs/image-pull-architecture.md).
set -euo pipefail
cd "$(dirname "$0")/.."
destination="${1:-artifacts/helm}"
mkdir -p "$destination"
# Chart list/version come from kagent-install-config.yaml (same as installer).
ruby -ryaml -e '
  config = YAML.load_file("kagent-install-config.yaml").fetch("install")
  [["kagent", %w[kagent kagent-crds]],
   ["substrate", %w[substrate substrate-crds]],
   ["podCertificate", %w[substrate-podcert]]].each do |component, charts|
    source = config.fetch(component)
    charts.each do |chart|
      puts [source.fetch("repository").sub(%r{/$}, "") + "/" + chart,
            source.fetch("version")].join("\t")
    end
  end
' | while IFS=$'\t' read -r repository version; do
  helm pull "$repository" --version "$version" --destination "$destination" >&2
  (
    cd "$destination"
    shasum -a 256 "${repository##*/}-$version.tgz"
  )
done > "$destination/SHA256SUMS.pending"
mv "$destination/SHA256SUMS.pending" "$destination/SHA256SUMS"
echo "Chart cache and SHA256SUMS saved in $destination"
