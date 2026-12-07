#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
destination="${1:-artifacts/helm}"
mkdir -p "$destination"
name="$(ruby -ryaml -e 'puts YAML.load_file(ARGV[0]).fetch("name")' kagent-config/monitoring/chart.yaml)"
version="$(ruby -ryaml -e 'puts YAML.load_file(ARGV[0]).fetch("version")' kagent-config/monitoring/chart.yaml)"
repository="$(ruby -ryaml -e 'puts YAML.load_file(ARGV[0]).fetch("repository")' kagent-config/monitoring/chart.yaml)"
helm pull "$name" --repo "$repository" --version "$version" --destination "$destination"
archive="$name-$version.tgz"
checksum="$(cd "$destination" && shasum -a 256 "$archive")"
if [[ -f "$destination/SHA256SUMS" ]]; then
  awk -v file="$archive" '$2 != file' "$destination/SHA256SUMS" > "$destination/SHA256SUMS.pending"
else
  : > "$destination/SHA256SUMS.pending"
fi
printf '%s\n' "$checksum" >> "$destination/SHA256SUMS.pending"
mv "$destination/SHA256SUMS.pending" "$destination/SHA256SUMS"
