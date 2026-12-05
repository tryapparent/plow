fork_base=$((spend_next + 1))
fork_cutoff=$((fork_base + 60))
node --input-type=module - "$PLOW_CODEX_SESSIONS" "$fork_base" <<'JS'
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { forkRollouts, rolloutLines } from "./extract/enablement/fixtures/codex-fork.mjs";
const [root, base] = process.argv.slice(2);
const { parentRecords, prefix, local, ambiguous } = forkRollouts(Number(base));
const parentLast = parentRecords.at(-1);
const parentEarlier = { ...structuredClone(parentLast), timestamp: local[2].timestamp };
parentLast.payload.info.total_token_usage.total_tokens += parentEarlier.payload.info.last_token_usage.total_tokens;
parentRecords.splice(-1, 0, parentEarlier);
for (const [name, records] of [["parent", parentRecords], ["child", [...prefix, ...local]], ["unknown", ambiguous]]) {
  writeFileSync(join(root, "rollout-" + name + ".jsonl"), rolloutLines(records));
}
JS
compose build codex-backfill
compose run --rm -T --no-deps codex-backfill sh -ec '
  node extract/harness/codex/read.ts backfill --once >&2
  exec cat /spool/codex/*.jsonl
' < /dev/null | jq -s '
  map(select(.sessionId) | del(.chunkId)) as $rows |
  if ($rows|length) != 7 then error("Expected only the parent, child, and exact correction receipts") else
    {streams:["initial","replay"] | map({
      stream:{plow_source:"codex_history",fixture:("fork-"+.)},
      values:[$rows[]|[(.timestampMs|tostring)+"000000",tojson]]|sort_by(.[0])
    })}
  end' > "$job/fork-evidence.json"
node --input-type=module - "$job/fork-evidence.json" <<'JS'
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
const path = process.argv[2];
const fixture = JSON.parse(readFileSync(path, "utf8"));
const rows = fixture.streams[0].values.map(([, line]) => JSON.parse(line));
const correction = rows.find(row => row.kind === "token_count_retraction");
const child = rows.find(row => row.kind === "token_count" && row.sessionId === correction.correctedSessionId &&
  row.timestampMs === correction.timestampMs);
const digest = value => createHash("sha256").update(value).digest("hex");
const legacy = JSON.stringify({ ...child, sessionId: correction.sessionId, provider: "copied-provider",
  eventId: "codex-usage:" + digest(correction.sessionId + ":" + correction.timestampMs), forkedFromSessionId: null });
assert.equal(digest(legacy), correction.retractedSha256);
for (const stream of fixture.streams) {
  stream.values.push([String(correction.timestampMs) + "000000", legacy]);
  stream.values.sort(([a], [b]) => a.localeCompare(b));
}
writeFileSync(path, JSON.stringify(fixture));
JS
old_spend=$(postgres "SELECT md5(s::text) FROM plow_load.spend s WHERE cutoff_ms = $spend_next")
[[ -n $old_spend ]]
loki_http loki/api/v1/push --json @"$job/fork-evidence.json"
invoke PlowSpend/roll "$(jq -nc --argjson cutoff "$spend_next" '{cutoffMs:$cutoff}')" fork-previous > "$job/fork-previous.json"
[[ $(postgres "SELECT md5(s::text) FROM plow_load.spend s WHERE cutoff_ms = $spend_next") == "$old_spend" ]]

fork_request=$(jq -nc --argjson cutoff "$fork_cutoff" '{cutoffMs:$cutoff}')
invoke PlowSpend/roll "$fork_request" fork-first > "$job/fork-first.json"
invoke PlowSpend/roll "$fork_request" fork-replay > "$job/fork-replay.json"
diff -u "$job/fork-first.json" "$job/fork-replay.json"
fork_sql="SELECT session_id, timestamp_ms, event_id, estimated_usd_nano,
    status, source_action->>'invocationId' AS action, reference->>'lineSha256' AS digest
  FROM plow_read.spend_receipts WHERE cutoff_ms = $fork_cutoff AND session_id LIKE 'fixture-fork-%'
  ORDER BY timestamp_ms, session_id"
jq -nc --arg sql "$fork_sql" '{
  from:"now-24h",to:"now",queries:[{refId:"A",datasource:{uid:"plow-runtime-postgres",type:"grafana-postgresql-datasource"},
    format:"table",rawQuery:true,rawSql:$sql}]
}' > "$job/fork-query.json"
viewer_api ds/query --json @"$job/fork-query.json" > "$job/fork-grafana.json"
parent_id=$(printf 'fixture-fork-parent:%s' "$((fork_base + 40))" | sha256sum | cut -d' ' -f1)
jq -e --arg parent "codex-usage:$parent_id" --argjson base "$fork_base" '
  .results.A.frames[0].data.values as $v |
  $v[0] == ["fixture-fork-child","fixture-fork-parent","fixture-fork-child","fixture-fork-parent","fixture-fork-child"]
  and $v[1] == [$base+30,$base+30,$base+40,$base+40,$base+50]
  and $v[2][3] == $parent and ($v[2] | unique | length) == 5
  and $v[3] == [null,310000,350000,310000,null]
  and $v[4] == ["fork_without_prior_usage","estimated","estimated","estimated","repeated"]
  and $v[5] == [null,null,"child-action",null,null]
  and all($v[6][]; test("^[a-f0-9]{64}$"))
' "$job/fork-grafana.json"
[[ $(postgres "SELECT unresolved_receipts FROM plow_read.spend_latest WHERE cutoff_ms = $fork_cutoff") == 0 ]]
