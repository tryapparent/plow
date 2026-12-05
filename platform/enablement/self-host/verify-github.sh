set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.."
job=$(mktemp -d /tmp/apparent-dev-plow-self-host-github-XXXXXX)
suffix=${job##*-}
project=plow-self-host-github-${suffix,,}
mkdir -m 700 "$job/credentials"
base() {
  COMPOSE_PROFILES= PLOW_GITHUB_ACTIONS_SINCE_BY_ALIAS= PLOW_GITHUB_REPOSITORIES=demo=example/demo PLOW_GITHUB_ACTIONS_SINCE=2025-06-01T00:00:00Z \
    PLOW_GITHUB_CREDENTIAL_DIR="$job/credentials" \
    docker compose --env-file /dev/null -p "$project" -f compose.yaml "$@"
}
base config --services | awk '$0 == "github-collector" {found=1} END {exit found}'
base --profile github config --format json | jq -e '
  .services["github-collector"].volumes as $mounts |
  any($mounts[]; .target == "/run/secrets" and .read_only and .bind.create_host_path == false) and
  any($mounts[]; .target == "/spool" and .source == "spool")
' >/dev/null
if [[ ${1:-} == --push ]]; then exit 0; fi

cat > "$job/fixture.mjs" <<'JS'
import { createServer } from "node:http";
import { chownSync, writeFileSync } from "node:fs";

const token = "synthetic-plow-token";
chownSync("/credentials", 0, 0);
writeFileSync("/credentials/github-read-demo", token + "\n", { mode: 0o600 });
const timestamp = new Date(Date.now() - 60_000).toISOString();
const sha = "a".repeat(40);
createServer((request, response) => {
  const path = request.url.split("?")[0];
  response.setHeader("Content-Type", "application/json");
  if (path === "/health") return response.end("{}");
  if (request.headers.authorization !== "Bearer " + token || request.method !== "GET") {
    response.writeHead(401).end("{}");
  } else if (path === "/repos/example/demo/pulls") {
    const merged = {
      number: 37, state: "closed", created_at: timestamp, updated_at: timestamp, merged_at: timestamp,
      head: { sha }, base: { repo: { full_name: "example/demo" } },
    };
    response.end(JSON.stringify([
      merged,
      { ...merged, number: 38, state: "open", merged_at: null },
      { ...merged, number: 39, merged_at: null },
    ]));
  } else if (path === "/repos/example/demo/actions/runs") {
    response.end('{"total_count":0,"workflow_runs":[]}');
  } else {
    response.writeHead(404).end("{}");
  }
}).listen(3137, "127.0.0.1");
JS
cat > "$job/fixture.yaml" <<YAML
services:
  loki:
    ports: ["127.0.0.1:0:3100"]
  github-fixture:
    image: plow-self-host-github:local
    pull_policy: never
    entrypoint: [node, /fixture.mjs]
    healthcheck:
      test: [CMD, node, -e, "fetch('http://127.0.0.1:3137/health').then(r => { if (!r.ok) process.exit(1); }).catch(() => process.exit(1))"]
      interval: 1s
    volumes:
      - "$job/fixture.mjs:/fixture.mjs:ro"
      - "$job/credentials:/credentials"
  github-collector:
    network_mode: service:github-fixture
    environment:
      PLOW_GITHUB_ORIGIN: http://127.0.0.1:3137
      PLOW_GITHUB_WORKFLOW_LOGS: "0"
YAML
compose() { base -f "$job/fixture.yaml" --profile github "$@"; }
cleanup() {
  status=$?
  if (( status != 0 )); then
    compose logs > "$job/compose.log" 2>&1 || true
    printf 'GitHub profile verification failed. Evidence: %s\n' "$job" >&2
  fi
  compose down --volumes > "$job/cleanup.log" 2>&1
}
trap cleanup EXIT

compose build github-collector
compose up -d --wait --wait-timeout 120 github-fixture alloy
compose up -d --no-build --wait --wait-timeout 120 github-collector
loki=$(compose port loki 3100)
for ((attempt=0; attempt<60; attempt++)); do
  if curl -fsSG --max-time 4 -H 'X-Scope-OrgID: plow-fixture' \
    --data-urlencode 'query={plow_source="github_history"} | json | kind="github_pr"' \
    "http://$loki/loki/api/v1/query_range" > "$job/github.json" &&
    jq -e '[.data.result[].values[][1] | fromjson] | length > 0
      and all(.[]; .repository == "example/demo" and .prNumber == "37" and .status == "merged"
        and .timestampMs == .mergedMs)' "$job/github.json" >/dev/null; then
    break
  fi
  sleep 2
done
if (( attempt == 60 )); then
  printf 'Expected only the authenticated GitHub fixture merge in Loki\n' >&2
  exit 1
fi
printf 'GitHub profile verification passed. Evidence: %s\n' "$job"
