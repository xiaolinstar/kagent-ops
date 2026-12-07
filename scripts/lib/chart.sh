# Source after changing to the repository root. Emits a verified local archive or OCI ref.
select_chart() {
  local name="$1" version="$2" repository="$3" archive expected actual metadata
  for archive in "artifacts/helm/$name-$version.tgz" "./$name-$version.tgz"; do
    [[ -f "$archive" ]] || continue
    if [[ "$archive" == artifacts/helm/* ]]; then
      [[ -f artifacts/helm/SHA256SUMS ]] || { echo "Missing cache checksums" >&2; return 1; }
      expected="$(awk -v file="$name-$version.tgz" '$2 == file {print $1}' artifacts/helm/SHA256SUMS)"
    else
      expected="$(awk -v file="$name-$version.tgz" '$2 == file {print $1}' kagent-config/artifacts.sha256)"
    fi
    [[ "$expected" =~ ^[a-f0-9]{64}$ ]] || { echo "Missing checksum for $archive" >&2; return 1; }
    actual="$(shasum -a 256 "$archive" | awk '{print $1}')"
    [[ "$actual" == "$expected" ]] || { echo "Checksum mismatch: $archive" >&2; return 1; }
    metadata="$(helm show chart "$archive")" || return 1
    printf '%s' "$metadata" | ruby -ryaml -e 'x=YAML.load(STDIN.read); abort "Chart metadata mismatch" unless x["name"]==ARGV[0] && x["version"]==ARGV[1]' "$name" "$version" || return 1
    printf '%s\n' "$archive"
    return
  done
  printf '%s/%s\n' "${repository%/}" "$name"
}
