set -euo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")/../.."
npm run verify -- extract
if [[ ${1:-} == --push ]]; then exit 0; fi
bash extract/readers/t3/enablement/replay-runs.sh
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
cp extract/enablement/fixtures/codex-usage.jsonl "$PLOW_CODEX_SESSIONS/rollout-usage.jsonl"
node --input-type=module - "$PLOW_CODEX_SESSIONS/rollout-usage.jsonl" <<'JS'
import { readFileSync, writeFileSync } from "node:fs";
import { longCommandFixtures } from "./extract/enablement/fixtures/command-labels.mjs";
import { responseFixtures } from "./extract/enablement/fixtures/assistant-responses.mjs";
const file = process.argv[2];
const rollout = readFileSync(file, "utf8").trimEnd().split("\n");
const beforeUsage = rollout.findIndex(line => JSON.parse(line).payload.type === "token_count");
if (beforeUsage < 0) throw Error("Missing fixture usage");
rollout.splice(beforeUsage, 0, ...longCommandFixtures());
const recentAt = new Date(Date.now() - 3_600_000).toISOString();
const recent = (type, payload) => JSON.stringify({ timestamp: recentAt, type, payload });
const recentCall = (call_id) => recent("response_item", {
  type: "function_call", name: "functions.exec_command", call_id, arguments: JSON.stringify({ cmd: "git status" }),
});
const pushResult = JSON.stringify({ type: "response_item", payload: {
    type: "custom_tool_call_output", call_id: "fixture-push-log-read", output: [
      { type: "input_text", text: "Script completed\nWall time 0.1 seconds\nOutput:\n" },
      { type: "input_text", text: "pre-push: verifying extract at " + "b".repeat(40) + "\nPRIVATE_FIXTURE" },
    ],
  } });
const fixtureResult = JSON.stringify({ type: "response_item", payload: {
  type: "custom_tool_call_output", call_id: "fixture-dashboard-cleanup", output: [
    { type: "input_text", text: "Script completed\nWall time 0.1 seconds\nOutput:\n" },
    { type: "input_text", text: JSON.stringify({chunk_id:"abcd",output:[
      " Network plow-runtime-55zih4_default Error Error response from daemon: all predefined address pools have been fully subnetted",
      "Dashboard fixture cleanup failed for plow-runtime-55zih4. See /tmp/apparent-dev-plow-runtime-55Zih4/cleanup.log",
      "PRIVATE_FIXTURE",
    ].join("\n")}) },
  ],
} });
rollout.push(
  recent("session_meta", { id: "fixture-replay-turn" }),
  recent("turn_context", { turn_id: "fixture-retained-turn" }),
  ...responseFixtures(recent),
  recentCall("fixture-replayed-call"),
  recent("response_item", { type: "function_call_output", call_id: "fixture-replayed-call", output: "synthetic" }),
  recent("response_item", { type: "function_call", name: "wait", call_id: "fixture-replayed-wait",
    arguments: JSON.stringify({ cell_id: "g1:7", yield_time_ms: 1000 }) }),
  recent("response_item", { type: "function_call_output", call_id: "fixture-replayed-wait",
    output: "Script running with cell ID g1:7\nWall time 1.0 seconds\nOutput:\nPRIVATE_FIXTURE" }),
  recent("session_meta", { id: "fixture-replay-no-turn" }),
  recentCall("fixture-no-turn-call"),
  pushResult,
  fixtureResult,
);
writeFileSync(file, rollout.join("\n") + "\n");
JS
mkdir "$PLOW_T3_PROVIDER_LOGS"
job=${PLOW_LGTM_WORKDIR##*-}
compose() { docker compose -f platform/legacy/compose.yaml -p "plow-extract-${job,,}" "$@"; }
cleanup() {
  status=$?
  if (( status != 0 )); then
    compose logs alloy loki > "$PLOW_LGTM_WORKDIR/compose.log" 2>&1 || true
    printf 'Extract proof failed. Evidence: %s\n' "$PLOW_LGTM_WORKDIR" >&2
  fi
  compose --profile capture-codex down --volumes > "$PLOW_LGTM_WORKDIR/cleanup.log" 2>&1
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
PLOW_LOKI_ORIGIN="http://$loki" node --test extract/loki.test.ts extract/enablement/loki-density.integration.ts extract/harness/import.integration.ts
compose build codex-backfill
compose run --rm -T --no-deps codex-backfill node extract/harness/codex/read.ts backfill --once < /dev/null
[[ -n $(find "$PLOW_LGTM_WORKDIR/spool/codex" -name 'fixture-packaged-backfill-v2-*.jsonl' -print -quit) ]]
compose run --rm -T --no-deps codex-backfill node --input-type=module -e '
  import { readFileSync, writeFileSync } from "node:fs";
  const file = "/state/codex-fixture-packaged-backfill.json";
  const state = JSON.parse(readFileSync(file, "utf8"));
  const [path, mark] = Object.entries(state.paths).find(([path]) => path.endsWith("/rollout-usage.jsonl"));
  if (!mark.done || !mark.projectionRevision) throw Error("The initial capture did not complete");
  delete mark.projectionRevision;
  state.retries ??= {};
  state.retries[path] = Date.now();
  state.count = 0;
  writeFileSync(file, JSON.stringify(state));
' < /dev/null
node --input-type=module - "$PLOW_CODEX_SESSIONS" <<'JS'
import { utimesSync, writeFileSync } from "node:fs";
import { join } from "node:path";
const root = process.argv[2];
const older = new Date(Date.now() - 8 * 86400000);
for (let index = 0; index < 8; index++) {
  const file = join(root, `rollout-pending-${index}.jsonl`);
  const row = { timestamp: "2025-06-03T12:00:11.000Z", type: "session_meta", payload: { id: `pending-${index}` } };
  writeFileSync(file, JSON.stringify(row) + "\n");
  utimesSync(file, older, older);
}
JS
compose run --rm -T --no-deps codex-backfill node extract/harness/codex/read.ts backfill --once < /dev/null
projection_receipt() {
  compose run --rm -T --no-deps codex-backfill node --input-type=module -e '
    import { readFileSync } from "node:fs";
    const state = JSON.parse(readFileSync("/state/codex-fixture-packaged-backfill.json", "utf8"));
    const mark = Object.entries(state.paths).find(([path]) => path.endsWith("/rollout-usage.jsonl"))[1];
    if (!mark.done || !mark.projectionRevision || state.count !== 5)
      throw Error("Expected five replay receipts");
    const olderScanned = Object.keys(state.paths).filter(path => path.includes("/rollout-pending-")).length;
    if (olderScanned < 7) throw Error("Archive scan stalled during replay");
    console.log(JSON.stringify({ revision: mark.projectionRevision, records: state.count }));
  ' < /dev/null
}
replayed=$(projection_receipt)
compose run --rm -T --no-deps codex-backfill node extract/harness/codex/read.ts backfill --once < /dev/null
[[ $(projection_receipt) == "$replayed" ]]
PLOW_LOKI_ORIGIN="http://$loki" node --input-type=module <<'JS'
import assert from "node:assert/strict";
import { setTimeout as delay } from "node:timers/promises";
import { readCodexActions, readCodexUsage, readTraceSource } from "./extract/loki.ts";

const endpoint = { origin: process.env.PLOW_LOKI_ORIGIN, tenant: "plow-fixture" };
const timestamp = BigInt(Date.parse("2025-06-03T12:00:13.000Z")) * 1_000_000n;
const window = { startNs: String(timestamp - 1n), endNs: String(timestamp + 1n) };
let result;
for (let attempt = 0; attempt < 30; attempt++) {
  result = await readCodexUsage(window, endpoint);
  if (result.evidence.length) break;
  await delay(500);
}
assert.equal(result.partial, false);
assert.equal(result.evidence.length, 1);
const [{ record, reference }] = result.evidence;
assert.equal(reference.timestampNs, String(timestamp));
assert.equal(record.model, "gpt-5.2");
assert.equal(record.last.cached_input_tokens, 100);
assert.equal(record.cumulative.total_tokens, 425);
assert.doesNotMatch(JSON.stringify(record), /PRIVATE_FIXTURE/);
const { readThreadTraceHours } = await import("./extract/loki.ts");
const now = BigInt(Date.now()) * 1_000_000n;
const recent = {startNs:String(now-7_200_000_000_000n),endNs:String(now)};
const waits = [];
for await (const hour of readThreadTraceHours(recent,endpoint)) {
  waits.push(...hour.evidence.map(({record})=>record).filter(row=>row.callId==="fixture-replayed-wait"));
}
for (const [kind, field] of [["function_call","waitRequest"],["function_call_output","waitResult"]]) {
  const values = waits.filter(row=>row.kind===kind);
  assert.ok(values.length);
  assert.equal(new Set(values.map(row=>row.eventId)).size,1);
  assert.ok(values.every(row=>row[field]==="cell|g1:7"));
}
assert.doesNotMatch(JSON.stringify(waits), /PRIVATE_FIXTURE/);
await verifyResponses(await readTraceSource(recent, endpoint, responseSelector));
import { verifyCommandLabels } from "./extract/enablement/fixtures/command-labels.mjs";
import { verifyResponses, responseSelector } from "./extract/enablement/fixtures/assistant-responses.mjs";
const callsWindow = {startNs:String(timestamp-1_000_000_000n),endNs:String(timestamp)};
const actions = await readCodexActions(callsWindow, endpoint);
assert.equal(actions.partial, false);
const action = actions.evidence.find(row => row.record.callId === "fixture-usage-call");
assert.ok(action);
assert.equal(record.turnId, "fixture-turn");
assert.equal(action.record.turnId, record.turnId);
assert.equal(action.record.sessionId, record.sessionId);
assert.equal(action.record.toolName, "exec");
assert.equal(action.record.toolInput, "apply_patch (arguments omitted)");
const trace = await readTraceSource(callsWindow, endpoint, '{plow_source="codex_history"}', true);
assert.equal(trace.partial, false);
verifyCommandLabels(trace.evidence, record.turnId);
for (const callId of ["fixture-dead-branch", "fixture-dynamic-patch"]) {
  const excluded = actions.evidence.find(row => row.record.callId === callId);
  assert.ok(excluded);
  assert.equal(excluded.record.toolInput, undefined);
}
assert.doesNotMatch(JSON.stringify(action.record), /PRIVATE_FIXTURE/);
const pushResult = await readTraceSource({
  startNs: String(BigInt(Date.now() - 3_600_000) * 1_000_000n), endNs: String(BigInt(Date.now()) * 1_000_000n),
}, endpoint, '{plow_source="codex_history"} | json receipt_kind="kind" | receipt_kind="codex_push_result"');
assert.equal(pushResult.partial, false);
assert.equal(pushResult.evidence.length, 1);
const [receipt] = pushResult.evidence;
assert.equal(receipt.record.callId, "fixture-push-log-read");
assert.equal(receipt.record.timestampMs, undefined);
assert.equal(receipt.record.outcome, null);
assert.deepEqual(receipt.record.observations, [{ kind: "verification_scope_start", block: 1, line: 1, scope: "extract", head: "b".repeat(40) }]);
assert.match(receipt.reference.lineSha256, /^[0-9a-f]{64}$/);
assert.doesNotMatch(JSON.stringify(receipt.record), /PRIVATE_FIXTURE/);
const fixtureResults = await readTraceSource(recent, endpoint, '{plow_source="codex_history"} | json receipt_kind="kind" | receipt_kind="codex_fixture_result"');
assert.equal(fixtureResults.partial, false);
assert.equal(fixtureResults.evidence.length, 1);
const [fixtureReceipt] = fixtureResults.evidence;
assert.equal(fixtureReceipt.record.callId, "fixture-dashboard-cleanup");
assert.equal(fixtureReceipt.record.timestampMs, undefined);
assert.deepEqual(fixtureReceipt.record.observations, [
  {kind:"docker_address_pool_exhausted",block:1,line:1,project:"plow-runtime-55zih4"},
  {kind:"dashboard_fixture_cleanup_failed",block:1,line:2,project:"plow-runtime-55zih4"},
]);
assert.match(fixtureReceipt.reference.lineSha256, /^[0-9a-f]{64}$/);
assert.doesNotMatch(JSON.stringify(fixtureReceipt.record), /PRIVATE_FIXTURE|cleanup[.]log|\/tmp\//);
console.log("Packaged Codex usage and its action reached Loki with source clocks, turn IDs and counters");
JS
node --input-type=module - "$PLOW_CODEX_SESSIONS" <<'JS'
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
const root = process.argv[2];
const source = readFileSync(join(root, "rollout-usage.jsonl"), "utf8").trimEnd().split("\n").map(line => JSON.parse(line));
const [metadata, turn] = source;
metadata.payload.id = "fixture-multi-chunk";
const usage = source.find(row => row.payload.type === "token_count");
usage.timestamp = "2025-06-03T12:00:20.000Z";
const filler = JSON.stringify({ timestamp: "2025-06-03T12:00:19.000Z", type: "event_msg",
  payload: { type: "fixture_padding", text: "x".repeat(60 * 1024) } }) + "\n";
writeFileSync(join(root, "rollout-multi-chunk.jsonl"),
  [metadata, turn].map(row => JSON.stringify(row) + "\n").join("") + filler.repeat(160) + JSON.stringify(usage) + "\n");
JS
compose up -d --no-deps --no-build codex-backfill
deadline=$((SECONDS + 18))
completed=false
while (( SECONDS < deadline )); do
  if compose exec -T codex-backfill node --input-type=module -e '
    import { readFileSync } from "node:fs";
    const state = JSON.parse(readFileSync("/state/codex-fixture-packaged-backfill.json", "utf8"));
    const mark = state.paths["/input/sessions/rollout-multi-chunk.jsonl"];
    process.exitCode = mark?.done && mark.offset > 8 * 1024 * 1024 ? 0 : 1;
  ' < /dev/null; then
    completed=true
    break
  fi
  sleep 1
done
[[ $completed == true ]]
PLOW_LOKI_ORIGIN="http://$loki" node --input-type=module <<'JS'
import assert from "node:assert/strict";
import { setTimeout as delay } from "node:timers/promises";
import { readCodexUsage } from "./extract/loki.ts";
const endpoint = { origin: process.env.PLOW_LOKI_ORIGIN, tenant: "plow-fixture" };
const stamp = BigInt(Date.parse("2025-06-03T12:00:20.000Z")) * 1_000_000n;
const window = { startNs: String(stamp), endNs: String(stamp + 1n) };
let capture;
for (let attempt = 0; attempt < 30; attempt++) {
  capture = await readCodexUsage(window, endpoint);
  if (capture.evidence.length > 0) break;
  await delay(500);
}
assert.equal(capture.partial, false);
assert.equal(capture.evidence.length, 1);
assert.equal(capture.evidence[0].record.sessionId, "fixture-multi-chunk");
console.log("Packaged Codex backfill resumed a recent multi-chunk rollout before the idle poll interval");
JS
