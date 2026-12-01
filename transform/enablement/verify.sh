#!/usr/bin/env bash
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root"
npm run verify -- transform
if [[ -n ${PLOW_TRANSFORM_BINARY:-} ]]; then
  node transform/enablement/spend-proof.mjs "$PLOW_TRANSFORM_BINARY"
fi
