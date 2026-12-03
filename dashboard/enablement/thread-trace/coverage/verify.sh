gap_time=$((start - 4 * 3600000 + 30000))
jq -n --arg ns "${gap_time}000000" '{streams:[{stream:{plow_source:"codex_history",fixture:"malformed"},
  values:[[$ns,"PRIVATE_SYNTHETIC_MALFORMED_RECORD"]]}]}' > "$job/coverage-evidence.json"
curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-coverage-fixture' -H 'Content-Type: application/json' \
  --data-binary @"$job/coverage-evidence.json" "http://$loki/loki/api/v1/push"
compose exec -T plow-etl node --input-type=module - "$start" "$cutoff" "$gap_time" <<'JS'
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { readThreadTraceHours } from "./extract/loki.ts";

const [start, cutoffMs, gapTime] = process.argv.slice(2).map(Number);
const ns = ms => String(BigInt(ms) * 1_000_000n);
const endpoint = { origin: process.env.PLOW_ETL_LOKI_ORIGIN, tenant: process.env.PLOW_ETL_LOKI_TENANT };
const header = { windowStartMs: cutoffMs - 48 * 3_600_000, cutoffMs, observedMs: cutoffMs };
const hours = [];
for await (const hour of readThreadTraceHours({ startNs: ns(start), endNs: ns(cutoffMs) }, endpoint)) hours.push(hour);
assert.equal(hours.length, 2);
assert.ok(hours[0].evidence.some(({record}) => record.callId === "call-local" && record.kind === "function_call"));
assert.ok(hours[1].evidence.some(({record}) => record.callId === "call-local" && record.kind === "function_call_output"));
const run = (input, ...args) => spawnSync(process.execPath, ["transform/cli/main.ts", ...args], { input, encoding: "utf8" });
const [gap] = await Array.fromAsync(readThreadTraceHours({ startNs: ns(gapTime - 1000), endNs: ns(gapTime + 1000) },
  { ...endpoint, tenant: "plow-coverage-fixture" }));
assert.equal(gap.partial, true);
assert.equal(gap.ciPartial, false);
assert.equal(gap.t3Partial, false);
assert.deepEqual(gap.diagnostics, [{ source: "codex_calls", reason: "invalid_record", fromMs: gapTime - 1000, toMs: gapTime + 1000 }]);
const preparedGap = run(JSON.stringify({ mode: "transform-thread-traces", ...header, ...gap }));
assert.equal(preparedGap.status, 0, preparedGap.stderr);
assert.deepEqual(JSON.parse(preparedGap.stdout).diagnostics, { inputAvailable: true, inputGaps: gap.diagnostics, revisionConflicts: 0 });
const legacy = run(JSON.stringify({ mode: "transform-thread-traces", ...header, partial: true, evidence: [] }));
assert.equal(legacy.status, 0, legacy.stderr);
assert.deepEqual(JSON.parse(legacy.stdout).diagnostics, { inputAvailable: false, inputGaps: [], revisionConflicts: 0 });
const batch = run(JSON.stringify({ mode: "transform-thread-traces", ...header,
  partial: hours.some(hour => hour.partial), ciPartial: hours.some(hour => hour.ciPartial),
  t3Partial: hours.some(hour => hour.t3Partial), diagnostics: hours.flatMap(hour => hour.diagnostics),
  evidence: hours.flatMap(hour => hour.evidence) }));
assert.equal(batch.status, 0, batch.stderr);
const frames = [header, ...hours].map(frame => JSON.stringify(frame)).join("\n") + "\n";
const stream = run(frames + '{"complete":true}\n', "--thread-trace-stream");
assert.equal(stream.status, 0, stream.stderr);
assert.equal(stream.stdout, batch.stdout);
const transformOnly = JSON.parse(stream.stdout);
assert.equal(transformOnly.partial, true);
assert.equal(transformOnly.ciPartial, true);
assert.deepEqual(transformOnly.diagnostics, { inputAvailable: true, inputGaps: [], revisionConflicts: 2 });
const incomplete = run(frames, "--thread-trace-stream");
assert.equal(incomplete.status, 1, incomplete.stderr);
assert.equal(incomplete.stdout, "");
assert.match(incomplete.stderr, /Incomplete thread evidence stream/);
JS

publish_trace_coverage_fixture() {
  coverage_cutoff=$((cutoff + 1))
  curl -fsS --max-time 10 -H 'X-Scope-OrgID: plow-fixture' -H 'Content-Type: application/json' \
    --data-binary @"$job/coverage-evidence.json" "http://$loki/loki/api/v1/push"
  compose restart plow-etl
  jq -n --argjson cutoff "$coverage_cutoff" '{cutoffMs:$cutoff}' > "$job/coverage-roll.json"
  for publication in coverage-published coverage-replayed; do
    curl -fsS --max-time 80 --json @"$job/coverage-roll.json" \
      "http://$restate/PlowThreadTraces/roll" > "$job/$publication.json"
  done
  diff -u "$job/coverage-published.json" "$job/coverage-replayed.json"
  [[ $(db "SELECT cutoff_ms, partial, ci_partial, unlinked_codex,
                  diagnostics->>'inputAvailable', diagnostics->>'revisionConflicts',
                  diagnostics#>>'{inputGaps,0,source}', diagnostics#>>'{inputGaps,0,reason}',
                  diagnostics#>>'{inputGaps,0,fromMs}', diagnostics#>>'{inputGaps,0,toMs}'
           FROM plow_read.thread_trace_publication") == \
     "$coverage_cutoff|t|t|1|true|2|codex_calls|invalid_record|$((gap_time / 3600000 * 3600000))|$(((gap_time / 3600000 + 1) * 3600000))" ]]
}

verify_trace_coverage_lookup() {
  jq -e --argjson cutoff "$coverage_cutoff" '
    .results.A.frames[0].data.values as $v | $v[2][0] == $cutoff
    and ($v[4][0] | type) == "number"
    and ($v[3][0] | fromjson | .inputGaps[0].source == "codex_calls" and .revisionConflicts == 2)
  ' "$job/first.json" > "$job/lookup-coverage-check.json"
  api "$origin/api/dashboards/uid/plow-health" > "$job/health-dashboard.json"
  jq --arg from "$start" --arg to "$cutoff" '
    {from:$from,to:$to,queries:[.dashboard.panels[] | select(.id==16 or .id==18) | .targets[0]]}
    | .queries[1].refId = "B"
  ' "$job/health-dashboard.json" > "$job/health-coverage-query.json"
  api --json @"$job/health-coverage-query.json" "$origin/api/ds/query" > "$job/health-coverage-result.json"
  local published_ms
  published_ms=$(jq -er '.results.A.frames[0].data.values[4][0]' "$job/first.json")
  jq -e --argjson cutoff "$coverage_cutoff" --argjson published "$published_ms" '
    .results.A.frames[0].data.values as $outputs
    | .results.B.frames[0].data.values as $gaps
    | $outputs[3][2] == $cutoff and $outputs[4][2] == $published
      and $outputs[7][2] and $outputs[8][2] and $outputs[9][2] == 1
      and $gaps[0] == ["Codex calls","CI coverage","Codex linkage","Transform"]
      and $gaps[1] == ["Invalid source record","CI evidence is partial","1 unlinked Codex call","2 revision conflicts excluded"]
      and all($gaps[4][]; . == $cutoff) and all($gaps[5][]; . == $published)
      and (tostring | contains("PRIVATE_SYNTHETIC_MALFORMED_RECORD") | not)
  ' "$job/health-coverage-result.json" > /dev/null
  export PLOW_MCP_TOKEN_FILE="$job/mcp-token"
  printf '%s\n' "$token" > "$PLOW_MCP_TOKEN_FILE"
  chmod 444 "$PLOW_MCP_TOKEN_FILE"
  compose build grafana-etl-mcp
  PLOW_MCP_COMPOSE_SERVICE=grafana-etl-mcp PLOW_MCP_VERIFY_DASHBOARD_UID=plow-health \
    node dashboard/enablement/grafana-mcp.ts "$job/health-coverage-query.json" "$job/health-coverage-result.json" \
    "$job/health-coverage-mcp.json" --ignore-query-stats -p "$project" -f platform/compose.yaml
}
