#!/usr/bin/env bash
set -euo pipefail

owner="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
export PLOW_LOAD_COMPOSE="$owner/deploy/compose.yaml"
export GOMAXPROCS="${GOMAXPROCS:-2}"
job="$(mktemp -d /tmp/apparent-dev-plow-load-XXXXXX)"
export COMPOSE_PROJECT_NAME="plow-load-${job##*-}"
COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME,,}"
export PLOW_PG_ADMIN_FILE="$job/admin"
export PLOW_PG_WRITER_FILE="$job/writer"
export PLOW_PG_READER_FILE="$job/reader"

compose=(docker compose -f "$PLOW_LOAD_COMPOSE")
"${compose[@]}" config -q
if [[ ${1:-} == --push ]]; then exit 0; fi

umask 077
for file in "$PLOW_PG_ADMIN_FILE" "$PLOW_PG_WRITER_FILE" "$PLOW_PG_READER_FILE"; do
  od -An -N24 -tx1 /dev/urandom | tr -d ' \n' > "$file"
done

cleanup() {
  local result=$?
  trap - EXIT
  if (( result != 0 )); then
    "${compose[@]}" logs --no-color postgres > "$job/postgres.log" 2>&1 || true
    printf 'PostgreSQL candidate logs: %s/postgres.log\n' "$job" >&2
  fi
  "${compose[@]}" down --volumes > "$job/cleanup.log" 2>&1 || exit 1
  rm -f -- "$PLOW_PG_ADMIN_FILE" "$PLOW_PG_WRITER_FILE" "$PLOW_PG_READER_FILE" "$job/psql"
  exit "$result"
}
trap cleanup EXIT

"${compose[@]}" up -d --wait --wait-timeout 60 postgres
legacy="$job/legacy"
mkdir -p "$legacy/enablement/deploy" "$legacy/postgres/migrations"
cp "$owner/deploy/migrate.sh" "$legacy/enablement/deploy/"
cp "$owner/../postgres/migrations/001-publication.sql" "$legacy/postgres/migrations/"
export PLOW_LOAD_LEGACY_MIGRATE="$legacy/enablement/deploy/migrate.sh"
bash "$PLOW_LOAD_LEGACY_MIGRATE" -f "$PLOW_LOAD_COMPOSE"
PLOW_LOAD_TEST_CONTAINER="$("${compose[@]}" ps -q postgres)"
export PLOW_LOAD_TEST_CONTAINER
export PLOW_LOAD_DROP_LOG="$job/dropped-client.log"

cat > "$job/psql" <<'SHIM'
#!/usr/bin/env bash
set -euo pipefail
client=(docker exec -i -e PGPASSWORD -e PGUSER -e PGCLIENTENCODING
  "$PLOW_LOAD_TEST_CONTAINER" psql -h 127.0.0.1 -d plow)
if [[ ${PLOW_TEST_DROP_RECEIPT:-0} == 1 ]]; then
  "${client[@]}" "$@" > "$PLOW_LOAD_DROP_LOG" 2>&1
  exit 2
fi
exec "${client[@]}" "$@"
SHIM
chmod 700 "$job/psql"
export PATH="$job:$PATH"
node "$owner/../postgres/publication.integration.ts"
cp "$owner/../postgres/migrations/"00[2-5]-*.sql "$legacy/postgres/migrations/"
bash "$PLOW_LOAD_LEGACY_MIGRATE" --schema-only -f "$PLOW_LOAD_COMPOSE"
node "$owner/../postgres/thread-trace.integration.ts"
node "$owner/../postgres/overview.integration.ts"
node "$owner/../postgres/spend.integration.ts"
node "$owner/../postgres/time.integration.ts"
