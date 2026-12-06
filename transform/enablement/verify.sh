#!/usr/bin/env bash
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root"

npm run verify -- transform
node transform/enablement/fixtures/pr-cutover-proof.mjs
if [[ -n ${PLOW_TRANSFORM_BINARY:-} ]]; then
  node transform/enablement/spend-proof.mjs "$PLOW_TRANSFORM_BINARY"
fi
if [[ -n ${PLOW_THREAD_TRACE_MODULE:-} ]]; then
  node transform/enablement/time-anomaly-proof.mjs "$PLOW_THREAD_TRACE_MODULE"
  node transform/enablement/fixtures/codex-turn-trace-proof.mjs "$PLOW_THREAD_TRACE_MODULE"
fi
