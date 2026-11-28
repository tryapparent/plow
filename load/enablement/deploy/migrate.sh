#!/usr/bin/env bash
set -euo pipefail

deploy_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
schema_only=false
if [[ ${1:-} == --schema-only ]]; then
  schema_only=true
  shift
fi
if (( $# == 0 )); then
  set -- -f "$deploy_dir/compose.yaml"
fi

{
  cat <<'SQL'
BEGIN;
SET LOCAL client_min_messages = warning;
SELECT pg_advisory_xact_lock(661821, 1);
CREATE SCHEMA IF NOT EXISTS plow_migrations;
REVOKE ALL ON SCHEMA plow_migrations FROM PUBLIC;
CREATE TABLE IF NOT EXISTS plow_migrations.applied (name text PRIMARY KEY);
SQL
  for path in "$deploy_dir/../../postgres/migrations/"*.sql; do
    test -f "$path" || exit 1
    name="${path##*/}"
    case "$name" in
      *[!a-z0-9.-]*|"") exit 1 ;;
    esac
    printf 'SELECT NOT EXISTS (SELECT FROM plow_migrations.applied WHERE name = \047%s\047) AS pending\\gset\n' "$name"
    printf '\\if :pending\n'
    cat "$path" || exit 1
    printf '\nINSERT INTO plow_migrations.applied VALUES (\047%s\047);\n\\endif\n' "$name"
  done
  if [[ $schema_only == false ]]; then
    cat <<'SQL'
\getenv writer_password PLOW_WRITER_PASSWORD
\getenv reader_password PLOW_READER_PASSWORD
ALTER ROLE plow_ingest PASSWORD :'writer_password';
ALTER ROLE plow_dashboard PASSWORD :'reader_password';
REVOKE CONNECT, TEMPORARY ON DATABASE plow FROM PUBLIC;
GRANT CONNECT ON DATABASE plow TO plow_writer, plow_reader;
SQL
  fi
  printf 'COMMIT;\n'
} | docker compose "$@" exec -T postgres sh -eu -c '
  PGPASSWORD="$(cat /run/secrets/plow_pg_admin)"
  export PGPASSWORD
  if [ "$1" = false ]; then
    PLOW_WRITER_PASSWORD="$(cat /run/secrets/plow_pg_writer)"
    PLOW_READER_PASSWORD="$(cat /run/secrets/plow_pg_reader)"
    test -n "$PLOW_WRITER_PASSWORD"
    test -n "$PLOW_READER_PASSWORD"
    export PLOW_WRITER_PASSWORD PLOW_READER_PASSWORD
  fi
  exec psql -X -qAtw -v ON_ERROR_STOP=1 -v VERBOSITY=sqlstate -h 127.0.0.1 -U postgres -d plow
' migrate "$schema_only"
