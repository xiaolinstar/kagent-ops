#!/usr/bin/env bash
# Deprecated alias — use apply-gvisor-platform-kvm.sh
exec "$(cd "$(dirname "$0")" && pwd)/apply-gvisor-platform-kvm.sh" "$@"
