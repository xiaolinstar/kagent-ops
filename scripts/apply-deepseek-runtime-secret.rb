#!/usr/bin/env ruby
# frozen_string_literal: true

# Emit a Secret manifest for kagent-deepseek-runtime on stdout.
# Reads DEEPSEEK_API_KEY or ignored deepseek-secret.yaml. Never prints the key.

require "yaml"
require "json"
require "base64"

key = ENV["DEEPSEEK_API_KEY"].to_s
if key.empty? && File.file?("deepseek-secret.yaml")
  source = YAML.load_file("deepseek-secret.yaml")
  key = source.dig("stringData", "DEEPSEEK_API_KEY") ||
        Base64.strict_decode64(source.fetch("data").fetch("DEEPSEEK_API_KEY"))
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
