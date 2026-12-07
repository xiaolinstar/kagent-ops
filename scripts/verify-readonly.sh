#!/usr/bin/env bash
set -euo pipefail
context="${KAGENT_CONTEXT:-kind-kagent}"
identity=system:serviceaccount:kagent:kagent-tools
check() {
  local expected="$1" actual
  shift
  actual="$(kubectl --context "$context" auth can-i "$@" --as="$identity" 2>/dev/null || true)"
  if [[ "$actual" != "$expected" ]]; then
    echo "FAIL: expected $expected, got $actual: $*" >&2
    exit 1
  fi
  echo "PASS: $* => $actual"
}
for namespace in kagent ate-system; do
  check yes get pods -n "$namespace"
  check yes get pods --subresource=log -n "$namespace"
  check no create pods -n "$namespace"
  check no delete pods -n "$namespace"
  check no patch deployments.apps -n "$namespace"
  check no create pods --subresource=exec -n "$namespace"
  check no get secrets -n "$namespace"
  check no list secrets -n "$namespace"
  check no create rolebindings.rbac.authorization.k8s.io -n "$namespace"
done
for namespace in default kube-system drinkzen party-helper; do
  check no get pods -n "$namespace"
done
