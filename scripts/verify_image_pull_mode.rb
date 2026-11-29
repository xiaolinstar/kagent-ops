#!/usr/bin/env ruby
# frozen_string_literal: true

# Static gate for docs/image-pull-architecture.md (Mirror-first).
# Usage: ruby scripts/verify_image_pull_mode.rb
# Does not talk to the cluster.

require "yaml"

ROOT = File.expand_path("..", __dir__)
Dir.chdir(ROOT)

MODE_FILE = "kagent-config/image-pull-mode.yaml"

def walk(node, &block)
  case node
  when Hash then node.each { |k, v| walk(k, &block); walk(v, &block) }
  when Array then node.each { |v| walk(v, &block) }
  when String then block.call(node)
  end
end

def hosts_in(text, names)
  names.select { |h| text.include?(h) }
end

abort "missing #{MODE_FILE}" unless File.file?(MODE_FILE)

cfg = YAML.load_file(MODE_FILE)
abort "unsupported mode: #{cfg['mode'].inspect} (only mirror is gated)" unless cfg["mode"] == "mirror"

forbidden = Array(cfg["pathAForbiddenHostnames"])
helm_host = cfg.dig("exceptions", "helmOciRepository") or abort "exceptions.helmOciRepository missing"
adk_host = cfg.dig("exceptions", "harnessAdkRegistry") or abort "exceptions.harnessAdkRegistry missing"

errors = []

# --- Path A: Helm values ---
values_path = "kagent-config/helm/values.yaml"
values = YAML.load_file(values_path)
walk(values) do |s|
  hit = hosts_in(s, forbidden)
  errors << "#{values_path}: path A embeds #{hit.join(', ')}: #{s}" unless hit.empty?
end
if values.key?("registry") && values["registry"] != "ghcr.io"
  errors << "#{values_path}: registry must be ghcr.io or omitted, got #{values['registry'].inspect}"
end

# --- Path A: bundled Postgres ---
install_path = "kagent-install-config.yaml"
install = YAML.load_file(install_path).fetch("install")
pg = install.fetch("bundledPostgresImage")
pg_hits = hosts_in(pg, forbidden)
errors << "#{install_path}: bundledPostgresImage embeds #{pg_hits.join(', ')}: #{pg}" unless pg_hits.empty?
unless pg.start_with?("postgres:", "docker.io/")
  errors << "#{install_path}: bundledPostgresImage should be postgres:… or docker.io/…, got #{pg}"
end

# --- Exception C: Helm repositories ---
%w[kagent substrate podCertificate].each do |comp|
  repo = install.fetch(comp).fetch("repository")
  unless repo.include?(helm_host)
    errors << "#{install_path}: install.#{comp}.repository must use #{helm_host}, got #{repo}"
  end
end

# --- Exception B: Harness ADK ---
harness_path = "kagent-config/crds/harness.yaml"
adk = YAML.load_file(harness_path).dig("spec", "workload", "image").to_s
errors << "#{harness_path}: workload.image must use #{adk_host}, got #{adk}" unless adk.include?(adk_host)
errors << "#{harness_path}: workload.image still on ghcr.io (atelet ignores node mirrors)" if adk.include?("ghcr.io/")

# --- Install entrypoints: no path-A rewrite helper ---
%w[scripts/local-up.sh scripts/cloud-install.sh].each do |script|
  text = File.read(script)
  if text.match?(%r{use-image-mirrors})
    errors << "#{script}: must not invoke use-image-mirrors under Mirror mode"
  end
  if text.match?(%r{oci://ghcr\.io/kagent-dev/}) && !text.match?(%r{oci://#{Regexp.escape(helm_host)}/})
    errors << "#{script}: chart OCI should use #{helm_host}"
  end
end

helper = "scripts/use-image-mirrors.sh"
errors << "#{helper}: remove under Mirror mode" if File.file?(helper)

if errors.empty?
  puts "MODE: mirror"
  puts "PASS: path A values / bundled Postgres"
  puts "PASS: exception C helm repositories"
  puts "PASS: exception B harness ADK"
  puts "PASS: install scripts"
  exit 0
end

errors.each { |e| warn "FAIL: #{e}" }
warn "See docs/image-pull-architecture.md"
exit 1
