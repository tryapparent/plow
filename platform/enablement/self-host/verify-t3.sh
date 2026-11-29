set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.."
job=$(mktemp -d /tmp/apparent-dev-plow-self-host-t3-XXXXXX)
suffix=${job##*-}
project=plow-self-host-t3-${suffix,,}
token="$job/t3-read-token"
(umask 077; printf '%s\n' synthetic-t3-token > "$token")
base() {
  COMPOSE_PROFILES= PLOW_T3_NETWORK_MODE=bridge PLOW_T3_SCOPE=fixture \
    PLOW_T3_ORIGIN=http://127.0.0.1:3138 PLOW_T3_READ_TOKEN_FILE="$token" \
    docker compose --env-file /dev/null -p "$project" -f compose.yaml "$@"
}
base config --services | awk '$0 == "t3-live" || $0 == "t3-backfill" {found=1} END {exit found}'
base --profile t3 --profile t3-backfill config --format json | jq -e --arg token "$token" '
  [.services["t3-live"], .services["t3-backfill"]] | all(.[];
    .volumes as $mounts |
    any($mounts[]; .target == "/run/plow-t3-bearer" and .source == $token and .read_only and .bind.create_host_path == false) and
    any($mounts[]; .target == "/state" and .source == "t3-state") and
    any($mounts[]; .target == "/spool" and .source == "spool"))
' >/dev/null
if [[ ${1:-} == --push ]]; then exit 0; fi

cat > "$job/fixture.mjs" <<'JS'
import { createServer } from "node:http";
import { createHash } from "node:crypto";
import { chownSync } from "node:fs";
chownSync("/fixture-token", 0, 0);
const thread = { id: "thread-active", title: "Synthetic T3 task", updatedAt: new Date().toISOString(),
  status: "running", activeRunId: "run-active", activityRunStatus: "running" };
const server = createServer((req, res) => {
  const path = req.url.split("?")[0];
  res.setHeader("Content-Type", "application/json");
  if (path === "/health") return res.end("{}");
  if (req.headers.authorization !== "Bearer synthetic-t3-token" ||
      req.headers["x-t3-orchestration-protocol"] !== "2") return res.writeHead(401).end("{}");
  if (req.method === "GET" && path === "/api/orchestration/shell") {
    return res.end(JSON.stringify({ schemaVersion: 2, threads: [thread] }));
  }
  if (req.method === "GET" && path === "/api/orchestration/threads/thread-active/bounded") {
    return res.end(JSON.stringify({ historyCursor: null, hasMoreHistory: false, snapshotSequence: 1,
      projection: { thread: { id: thread.id }, providerThreads: [], turnItems: [], runs: [] } }));
  }
  if (req.method === "POST" && path === "/api/auth/websocket-ticket") return res.end('{"ticket":"fixture-ticket"}');
  res.writeHead(404).end("{}");
});
server.on("upgrade", (req, socket) => {
  const url = new URL(req.url, "http://127.0.0.1");
  if (url.pathname !== "/ws" || url.searchParams.get("wsTicket") !== "fixture-ticket") return socket.destroy();
  const accept = createHash("sha1")
    .update(req.headers["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest("base64");
  socket.write("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + accept + "\r\n\r\n");
  socket.once("data", () => {
    const payload = Buffer.from('{"_tag":"Exit","requestId":"1","exit":{"_tag":"Success","value":{"threads":[]}}}');
    socket.write(Buffer.concat([Buffer.from([0x81, payload.length]), payload]));
    socket.once("data", () => socket.end());
  });
});
server.listen(3138, "127.0.0.1");
JS
cat > "$job/fixture.yaml" <<YAML
services:
  loki:
    ports: ["127.0.0.1:0:3100"]
  t3-fixture:
    image: plow-self-host-capture:local
    pull_policy: never
    entrypoint: [node, /fixture.mjs]
    healthcheck:
      test: [CMD, node, -e, "fetch('http://127.0.0.1:3138/health').then(r => { if (!r.ok) process.exit(1); }).catch(() => process.exit(1))"]
      interval: 1s
    volumes:
      - "$job/fixture.mjs:/fixture.mjs:ro"
      - "$token:/fixture-token"
  t3-live:
    network_mode: service:t3-fixture
  t3-backfill:
    network_mode: service:t3-fixture
YAML
compose() { base -f "$job/fixture.yaml" --profile t3 --profile t3-backfill "$@"; }
cleanup() {
  status=$?
  if (( status != 0 )); then
    compose logs > "$job/compose.log" 2>&1 || true
    printf 'T3 profile verification failed. Evidence: %s\n' "$job" >&2
  fi
  compose down --volumes > "$job/cleanup.log" 2>&1
}
trap cleanup EXIT

compose build t3-live
compose up -d --wait --wait-timeout 120 t3-fixture alloy
compose up -d --no-build --wait --wait-timeout 120 t3-live t3-backfill
loki=$(compose port loki 3100)
read_loki() {
  curl -fsSG --max-time 4 -H "X-Scope-OrgID: $1" \
    --data-urlencode "query=$2" "http://$loki/loki/api/v1/query_range"
}
for ((attempt=0; attempt<60; attempt++)); do
  if read_loki plow-fixture '{plow_source="t3_thread_observation"} | json | threadKey="fixture:thread-active"' > "$job/threads.json" &&
    jq -e 'any(.data.result[].values[][1] | fromjson;
      .kind == "t3_thread_observation" and .activeRunId == "run-active")' "$job/threads.json" >/dev/null &&
    read_loki plow-collection-health '{plow_source="collector_health"} | json | collector="t3" | scope="fixture"' > "$job/health.json" &&
    jq -e '[.data.result[].values[][1] | fromjson | select(.lastSuccessMs > 0) | .lane] | unique == ["backfill","live"]' "$job/health.json" >/dev/null; then
    printf 'T3 profile verification passed. Evidence: %s\n' "$job"
    exit 0
  fi
  sleep 2
done
printf 'T3 observations or successful collector reports did not reach Loki\n' >&2
exit 1
