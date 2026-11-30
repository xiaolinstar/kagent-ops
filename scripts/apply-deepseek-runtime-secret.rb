#!/usr/bin/env ruby
# frozen_string_literal: true

# Emit a Secret manifest for kagent-deepseek-runtime on stdout.
# Reads DEEPSEEK_API_KEY or ignored deepseek-secret.yaml. Never prints the key.

require "yaml"
require "json"
require "base64"

key = ENV["DEEPSEEK_API_KEY"].to_s
[ "deepseek-secret.yaml", ".local/kagent-deepseek-runtime.secret.yaml" ].each do |path|
  break unless key.empty?
  next unless File.file?(path)

  source = YAML.load_file(path)
  key = source.dig("stringData", "DEEPSEEK_API_KEY").to_s
  if key.empty? && source.dig("data", "DEEPSEEK_API_KEY")
    key = Base64.strict_decode64(source.dig("data", "DEEPSEEK_API_KEY"))
  end
end

if key.empty? || key.match?(/YOUR_|REPLACE|placeholder|dummy|test-key|sk-xxx/i)
  abort "Provide DEEPSEEK_API_KEY or an ignored deepseek-secret.yaml"
end

puts JSON.generate(
  apiVersion: "v1",
  kind: "Secret",
  metadata: { name: "kagent-deepseek-runtime", namespace: "kagent" },
  type: "Opaque",
  stringData: { DEEPSEEK_API_KEY: key }
)
