window_at=$(( (fork_cutoff / 3600000 - 1) * 3600000 - 300000 ))
window_cutoff=$((fork_cutoff + 1))
node --input-type=module - "$PLOW_CODEX_SESSIONS" "$window_at" <<'JS'
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { rolloutLines } from "./extract/enablement/fixtures/codex-fork.mjs";

const [root, base] = process.argv.slice(2);
const event = (ms, type, payload) => ({ timestamp: new Date(Number(base) + ms).toISOString(), type, payload });
const tool = (name, args = {}) => ({ name, arguments: JSON.stringify(args) });
const shell = cmd => tool("exec_command", { cmd });
const poll = tool("write_stdin", { chars: "", session_id: 123 });
const edit = tool("apply_patch");
const verify = shell("node --test fixture.mjs");
const inspect = shell("git status");
const watch = tool("mcp__t3_code__watch_pull_request");
const wrapped = input => ({ name: "functions.exec", input });

function rollout(id, requests, shift = 0) {
  const at = (ms, type, payload) => event(ms + shift, type, payload);
  const events = [
    at(-1000, "session_meta", { id, model_provider: "openai" }),
    at(-900, "turn_context", { turn_id: id + "-turn", model: "gpt-6.2-sol" }),
  ];
  let cumulative = 0;
  for (const [offset, tools, advance = 150] of requests) {
    for (const [index, call] of tools.entries()) {
      const call_id = id + "-" + offset + "-" + index;
      events.push(at(offset + index, "response_item", {
        type: call.input ? "custom_tool_call" : "function_call", ...call, call_id,
      }));
      events.push(at(offset + index + 10, "response_item", { type: "function_call_output", call_id, output: "fixture" }));
    }
    cumulative += advance;
    events.push(at(offset + 20, "event_msg", { type: "token_count", info: {
      last_usage_includes_reasoning: true,
      last_token_usage: { input_tokens: 125, cached_input_tokens: 100, cache_write_input_tokens: 0,
        output_tokens: 25, reasoning_output_tokens: 18, total_tokens: 150 },
      total_token_usage: { total_tokens: cumulative },
    } }));
  }
  writeFileSync(join(root, "rollout-" + id + ".jsonl"), rolloutLines(events));
}

const inWindow = (start, calls) => calls.map((call, index) => [start + index * 100, call ? [call] : []]);
rollout("window-a", [
  [100, [edit, edit, edit]],
  [200, [poll]],
  [300, [wrapped('text(await tools.write_stdin({session_id: 123, chars: ""}))')]],
  [400, [watch]],
  [450, [], 0],
  [300000, [wrapped('text(await Promise.all([tools.exec_command({cmd:"rg fixture"}), tools.mcp__t3_code__pull_request_read({})]))')]],
  [300100, [shell("git push")]],
  ...inWindow(600000, [poll,poll,poll,poll,verify,verify,verify,verify,null]),
  ...inWindow(900000, [poll,poll,poll,poll,verify,verify,inspect,inspect]),
  ...inWindow(1200000, [poll,poll,poll,poll,poll,verify,verify,verify]),
]);
rollout("window-b", [[100, [edit]], [200, []], [300, []]]);
rollout("window-c", [[100, [watch]], [200, []]]);
rollout("window-d", [[100, [shell("node --test fixture.mjs")]], [200, []]]);
rollout("window-e", [[100, [tool("mcp__t3_code__pull_request_create")]]]);
rollout("window-f", [[100, [tool("update_plan")]]]);
rollout("window-g", [[100, [tool("send_message_to_user_async")]]]);
rollout("window-h", [[100, [shell("cat fixture && git status")]], [200, []], [300, [], 300], [400, []]]);
rollout("window-ci", [[100, [shell("gh run view 123")]]]);
rollout("window-runtime", [[100, [shell("docker logs fixture")]]]);
rollout("window-web", [[100, [tool("web__run")]]]);
rollout("window-mixed-investigation", inWindow(100, [poll,poll,inspect,shell("docker logs fixture")]));
rollout("window-sed-edit", [[100, [shell("sed -E -i.bak 's/before/after/' fixture")]]]);
rollout("window-sed-read", [[100, [shell("sed -n '1p' fixture")]]]);
rollout("window-operation-history", [[100, [inspect]]], -86400000);
JS
compose run --rm -T --no-deps codex-backfill sh -ec '
  node extract/harness/codex/read.ts backfill --once >&2
  node extract/harness/codex/read.ts backfill --once >&2
  exec cat /spool/codex/*.jsonl
' < /dev/null | jq -s '
  map(select(.sessionId | strings | startswith("window-")) | del(.chunkId)) as $rows |
  {streams:["initial","replay"] | map({
    stream:{plow_source:"codex_history",fixture:("window-"+.)},
    values:[$rows[]|[(.timestampMs|tostring)+"000000",tojson]]|sort_by(.[0])
  })}' > "$job/window-evidence.json"
jq -e '[.streams[0].values[][1]|fromjson|.nestedOperations|strings]|any(contains("pull_request_read"))' "$job/window-evidence.json"
loki_http loki/api/v1/push --json @"$job/window-evidence.json"

baseline=$(postgres "SELECT totals->>'estimatedUsdNano' FROM plow_read.spend_latest")
baseline_unknown=$(postgres "SELECT totals->>'unattributedRequests' FROM plow_read.spend_latest")
baseline_wait=$(postgres "SELECT coalesce(sum((a.totals->>'estimatedUsdNano')::bigint),0)
  FROM plow_read.spend_by_activity a JOIN plow_read.spend_latest s USING(cutoff_ms) WHERE a.activity='Wait'")
baseline_implement=$(postgres "SELECT totals->>'implementationUsdNano' FROM plow_read.spend_latest")
hour_cost() {
  postgres "SELECT hourly->>'estimatedUsdNano' FROM plow_read.spend_by_hour h JOIN plow_read.spend_latest s USING(cutoff_ms)
    WHERE hour_ms=$((window_at+300000))"
}
baseline_hour=$(hour_cost)
invoke PlowSpend/roll "$(jq -nc --argjson cutoff "$window_cutoff" '{cutoffMs:$cutoff}')" spend-windows > "$job/spend-windows.json"
[[ $(postgres "SELECT totals->>'estimatedUsdNano' FROM plow_read.spend_latest") == $((baseline + 54 * 310000)) ]]
[[ $(postgres "SELECT totals->>'unattributedRequests' FROM plow_read.spend_latest") == $((baseline_unknown + 6)) ]]
[[ $(postgres "SELECT count(*) FROM plow_read.spend_receipts WHERE session_id='window-a' AND status='repeated' AND source_action IS NULL") == 1 ]]
[[ $(postgres "SELECT count(*) FROM plow_read.spend_receipts WHERE session_id='window-a' AND timestamp_ms=$((window_at+120)) AND source_action IS NULL") == 1 ]]
[[ $(hour_cost) == $((baseline_hour + 8370000)) ]]
[[ $(postgres "SELECT totals->>'implementationUsdNano' FROM plow_read.spend_latest") == $((baseline_implement + 1240000)) ]]
[[ $(postgres "SELECT count(*) FROM plow_read.spend_receipts WHERE session_id='window-operation-history'") == 0 ]]
[[ $(postgres "SELECT concat_ws('|', event.session_id,event.estimated_usd_nano,event.source_action->>'invocationId',
       bounds.cutoff_ms-bounds.window_start_ms)
     FROM plow_read.operation_spend_receipts event JOIN plow_read.operation_spend_publication bounds USING (cutoff_ms)
     WHERE event.session_id='window-operation-history' AND event.status='estimated'") == 'window-operation-history|310000|window-operation-history-100-0|172800000' ]]

window_sql=$(cat <<'SQL'
SELECT activity AS "Activity", (a.totals->>'estimatedUsdNano')::double precision / 1000000000 AS "Estimated API cost",
  s.attribution_revision AS "Attribution revision"
FROM plow_read.spend_by_activity a JOIN plow_read.spend_latest s USING (cutoff_ms)
SQL
)
jq -nc --arg sql "$window_sql" '{from:"1796241697000",to:"1796244062000",queries:[{
  refId:"A",datasource:{uid:"plow-runtime-postgres",type:"grafana-postgresql-datasource"},
  format:"table",rawQuery:true,rawSql:$sql
}]}' > "$job/window-query.json"
viewer_api ds/query --json @"$job/window-query.json" > "$job/window-grafana.json"
jq -e --argjson wait "$((baseline_wait + 3720000))" --argjson mixed 3100000 --argjson verify 3410000 '
  .results.A.frames[0] |
  (.schema.fields | map(.name)) as $names |
  (.data.values[$names | index("Activity")]) as $labels |
  (.data.values[$names | index("Estimated API cost")]) as $costs |
  all(.data.values[$names | index("Attribution revision")][]; . == "codex-scoped-five-minute-v2") and
  ($costs[$labels | index("Mixed")] * 1000000000 | round) == $mixed and
  ($costs[$labels | index("Verify")] * 1000000000 | round) == $verify and
  ($costs[$labels | index("Wait")] * 1000000000 | round) == $wait and
  (["Implement","Delivery","Verify","Plan","Communicate","Unattributed","Investigate",
    "Investigate · Code & repository inspection","Investigate · GitHub & CI inspection",
    "Investigate · Runtime & logs","Investigate · Web & visual research"] - $labels | length) == 0
' "$job/window-grafana.json"
