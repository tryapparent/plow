set -euo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")/../.."
npm run verify -- extract
if [[ ${1:-} == --push ]]; then exit 0; fi
export PLOW_LGTM_WORKDIR
PLOW_LGTM_WORKDIR=$(mktemp -d /tmp/apparent-dev-plow-extract-proof-XXXXXX)
export PLOW_T3_PROVIDER_LOGS="$PLOW_LGTM_WORKDIR/provider"
export PLOW_T3_RETAIN_COMMAND=true
export COMPOSE_PARALLEL_LIMIT=1
export PLOW_CAPTURE_IMAGE="plow-extract-capture-${PLOW_LGTM_WORKDIR##*-}:local"
PLOW_CAPTURE_IMAGE=${PLOW_CAPTURE_IMAGE,,}
export PLOW_CODEX_SCOPE=fixture-packaged
export PLOW_CODEX_SESSIONS="$PLOW_LGTM_WORKDIR/rollouts"
mkdir "$PLOW_CODEX_SESSIONS"
cp extract/enablement/fixtures/codex.jsonl "$PLOW_CODEX_SESSIONS/rollout-fixture.jsonl"
mkdir "$PLOW_T3_PROVIDER_LOGS"
job=${PLOW_LGTM_WORKDIR##*-}
compose() { docker compose -f platform/legacy/compose.yaml -p "plow-extract-${job,,}" "$@"; }
cleanup() {
  status=$?
  if (( status != 0 )); then
    compose logs alloy loki > "$PLOW_LGTM_WORKDIR/compose.log" 2>&1 || true
    printf 'Extract proof failed. Evidence: %s\n' "$PLOW_LGTM_WORKDIR" >&2
  fi
  compose down --volumes > "$PLOW_LGTM_WORKDIR/cleanup.log" 2>&1
  docker image rm "$PLOW_CAPTURE_IMAGE" >> "$PLOW_LGTM_WORKDIR/cleanup.log" 2>&1 || true
}
trap cleanup EXIT
node extract/enablement/fixtures/fixture.ts "$PLOW_LGTM_WORKDIR"
compose config -q
compose up --no-deps -d loki alloy
before=$(compose ps -q loki alloy)
compose up --no-deps -d loki alloy
[[ $(compose ps -q loki alloy) == "$before" ]]
loki=$(compose port loki 3100)
[[ "$loki" == 127.0.0.1:* ]]
PLOW_LOKI_ORIGIN="http://$loki" node --test extract/loki.test.ts extract/harness/import.integration.ts
compose build codex-backfill
compose run --rm -T --no-deps codex-backfill node extract/harness/codex/read.ts backfill --once < /dev/null
[[ -n $(find "$PLOW_LGTM_WORKDIR/spool/codex" -name 'fixture-packaged-backfill-v2-*.jsonl' -print -quit) ]]
