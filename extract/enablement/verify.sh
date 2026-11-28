set -euo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")/../.."
export PLOW_LGTM_WORKDIR
PLOW_LGTM_WORKDIR=$(mktemp -d /tmp/apparent-dev-plow-extract-proof-XXXXXX)
export PLOW_T3_PROVIDER_LOGS="$PLOW_LGTM_WORKDIR/provider"
export PLOW_T3_RETAIN_COMMAND=true
export COMPOSE_PARALLEL_LIMIT=1
mkdir "$PLOW_T3_PROVIDER_LOGS"
job=${PLOW_LGTM_WORKDIR##*-}
compose() { docker compose -p "plow-extract-${job,,}" "$@"; }
cleanup() {
  status=$?
  if (( status != 0 )); then
    compose logs alloy loki > "$PLOW_LGTM_WORKDIR/compose.log" 2>&1 || true
    printf 'Extract proof failed. Evidence: %s\n' "$PLOW_LGTM_WORKDIR" >&2
  fi
  compose down --volumes > "$PLOW_LGTM_WORKDIR/cleanup.log" 2>&1
}
trap cleanup EXIT
node collect/fixture.ts "$PLOW_LGTM_WORKDIR"
compose config -q
compose up --no-deps -d loki alloy
before=$(compose ps -q loki alloy)
compose up --no-deps -d loki alloy
[[ $(compose ps -q loki alloy) == "$before" ]]
loki=$(compose port loki 3100)
[[ "$loki" == 127.0.0.1:* ]]
PLOW_LOKI_ORIGIN="http://$loki" node --test extract/loki.test.ts extract/harness/import.integration.ts
