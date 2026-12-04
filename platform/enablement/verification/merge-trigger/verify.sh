prepare_merge_trigger_fixture() {
  export PLOW_ETL_MERGE_TRIGGER_DIR="$job/merge-trigger"
  mkdir -m 0755 "$PLOW_ETL_MERGE_TRIGGER_DIR"
  openssl req -x509 -nodes -days 1 -newkey rsa:2048 -subj '/CN=Plow merge trigger fixture' \
    -addext 'subjectAltName=IP:127.0.0.1' -keyout "$PLOW_ETL_MERGE_TRIGGER_DIR/key.pem" \
    -out "$PLOW_ETL_MERGE_TRIGGER_DIR/cert.pem" >"$job/merge-trigger-tls.log" 2>&1
  # The job root is private. The isolated worker runs as postgres.
  chmod 0444 "$PLOW_ETL_MERGE_TRIGGER_DIR/"*.pem
  cat >"$job/merge-trigger.compose.yaml" <<'YAML'
services:
  plow-etl:
    environment:
      NODE_EXTRA_CA_CERTS: /run/plow-merge-trigger/cert.pem
YAML
}

verify_merge_trigger() {
  local base=$(date +%s%3N)
  local first=$((base + 10)) second=$((base + 11)) third=$((base + 21))
  jq -nc --argjson base "$base" '
    def receipt($repo; $pr; $at; $suffix):
      [($at|tostring)+"000000",({kind:"github_pr",repository:$repo,prNumber:($pr|tostring),
        status:"merged",eventId:($repo+":"+($pr|tostring)+$suffix),timestampMs:$at,
        observedMs:$at,openedMs:($at-1000),mergedMs:$at}|tojson)];
    {streams:[{stream:{plow_source:"github_history",fixture:"merge-trigger"},values:(
      [receipt("fixture/trigger";99;$base-1;"-history"),receipt("fixture/trigger-other";1;$base;"-other"),
       receipt("fixture/trigger";1;$base+1;"-revision")] +
      [range(1;11) | receipt("fixture/trigger-second";.;$base+10+.;"-second")] +
      [range(1;21) | receipt("fixture/trigger";.;$base+.;"-merge")] | sort_by(.[0]))}]}
  ' >"$job/merge-trigger-evidence.json"
  loki_http loki/api/v1/push --json @"$job/merge-trigger-evidence.json"

  compose exec -T plow-etl node --input-type=module - >"$job/merge-trigger-deliveries.log" 2>"$job/merge-trigger-server.log" <<'JS' &
import { createServer } from "node:https";
import { readFileSync } from "node:fs";
const root = "/run/plow-merge-trigger";
createServer({ key: readFileSync(root + "/key.pem"), cert: readFileSync(root + "/cert.pem") },
  async (request, response) => {
    let body = "";
    for await (const chunk of request) body += chunk;
    console.log(JSON.stringify({ ...JSON.parse(body), path: request.url }));
    response.writeHead(202, { "content-type": "application/json" });
    response.end(JSON.stringify({ deliveryId: "fixture-admitted" }));
  }).listen(9777, "127.0.0.1", () => console.log("ready"));
JS
  for ((attempt=0; attempt<20; attempt++)); do
    if grep -qx ready "$job/merge-trigger-deliveries.log"; then break; fi
    sleep 1
  done
  grep -qx ready "$job/merge-trigger-deliveries.log"
  jq -nc --argjson base "$base" '{repository:"fixture/trigger",enabledAtMs:$base,url:"https://127.0.0.1:9777/test"}' \
    > "$PLOW_ETL_MERGE_TRIGGER_DIR/target.json"
  chmod 0444 "$PLOW_ETL_MERGE_TRIGGER_DIR/target.json"

  invoke PlowCycleTime/cycleTime "{\"cutoffMs\":$first,\"scheduled\":true}" merge-trigger-nine >"$job/merge-trigger-nine.json"
  jq -c '[., (. + {repository:"fixture/trigger-second",url:"https://127.0.0.1:9777/second"})]' \
    "$PLOW_ETL_MERGE_TRIGGER_DIR/target.json" >"$PLOW_ETL_MERGE_TRIGGER_DIR/target.new"
  chmod 0444 "$PLOW_ETL_MERGE_TRIGGER_DIR/target.new"
  mv -f "$PLOW_ETL_MERGE_TRIGGER_DIR/target.new" "$PLOW_ETL_MERGE_TRIGGER_DIR/target.json"
  invoke PlowCycleTime/cycleTime "{\"cutoffMs\":$second,\"scheduled\":true}" merge-trigger-ten >"$job/merge-trigger-ten.json"
  invoke PlowCycleTime/cycleTime "{\"cutoffMs\":$second,\"scheduled\":true}" merge-trigger-replay >"$job/merge-trigger-replay.json"
  invoke PlowCycleTime/cycleTime "{\"cutoffMs\":$third}" merge-trigger-backfill >"$job/merge-trigger-backfill.json"
  invoke PlowCycleTime/cycleTime "{\"cutoffMs\":$third,\"scheduled\":true}" merge-trigger-twenty >"$job/merge-trigger-twenty.json"
  for ((attempt=0; attempt<30; attempt++)); do
    if (( $(wc -l <"$job/merge-trigger-deliveries.log") >= 4 )); then break; fi
    sleep 1
  done
  sed -n '2,$p' "$job/merge-trigger-deliveries.log" | jq -se '
    length == 3 and (map(.batchId)|unique|length) == 3 and
    all(.[]; (.batchId|test("^[a-f0-9]{64}$"))) and
    (map(select(.repository == "fixture/trigger" and .path == "/test")|.pullRequests)|sort) ==
      ["1, 2, 3, 4, 5, 6, 7, 8, 9, 10", "11, 12, 13, 14, 15, 16, 17, 18, 19, 20"] and
    any(.[]; .repository == "fixture/trigger-second" and .path == "/second" and
      .pullRequests == "1, 2, 3, 4, 5, 6, 7, 8, 9, 10")'
  rm "$PLOW_ETL_MERGE_TRIGGER_DIR/target.json"
}
