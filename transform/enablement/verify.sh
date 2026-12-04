#!/usr/bin/env bash
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root"

scorecard() (
  local job
  job="$(mktemp -d /tmp/apparent-dev-plow-scorecard-XXXXXX)"
  trap 'rm -rf -- "$job"' EXIT
  node transform/advice-scorecard/build.ts "$job"
  node transform/enablement/advice-scorecard-proof.mjs "$job/advice-scorecard" "$job/session-advice-scorecard" "$job/git-envelope-scorecard" "$job/prediction-portfolio" "$job/spend-envelope-scorecard" "$job/inspection-batch-scorecard" "$job/run-timeline-scorecard"
)

if [[ ${1:-} == --advice-scorecard ]]; then
  scorecard
  exit
fi

npm run verify -- transform
scorecard
if [[ -n ${PLOW_TRANSFORM_BINARY:-} ]]; then
  node transform/enablement/spend-proof.mjs "$PLOW_TRANSFORM_BINARY"
fi
if [[ -n ${PLOW_THREAD_TRACE_MODULE:-} ]]; then
  node transform/enablement/time-anomaly-proof.mjs "$PLOW_THREAD_TRACE_MODULE"
fi
