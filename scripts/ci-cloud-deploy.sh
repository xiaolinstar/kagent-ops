#!/usr/bin/env bash
# CI / SSH entry: checkout fixed SHA then just cloud-install.
# Prefer: just ci-cloud-deploy <sha> <context>
set -euo pipefail
cd "$(dirname "$0")/.."

sha="${1:?Usage: scripts/ci-cloud-deploy.sh <git-sha> <context>}"
context="${2:?Usage: scripts/ci-cloud-deploy.sh <git-sha> <context>}"
case "$context" in kind-kagent|docker-desktop)
  echo "Select the dedicated ECS/k3s context." >&2
  exit 1
  ;;
esac

if [[ -n "$(git status --porcelain)" ]]; then
  echo "Refusing deploy: working tree is dirty. Commit, stash, or clean on the host first." >&2
  git status --porcelain >&2
  exit 1
fi

git fetch origin
git rev-parse --verify "${sha}^{commit}" >/dev/null
git checkout --detach "$sha"

if [[ -z "${KAGENT_CLI:-}" || "${KAGENT_CLI}" != /* ]]; then
  export KAGENT_CLI="${HOME}/bin/kagent-linux-amd64"
fi
just cloud-install "$context"
