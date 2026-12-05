set -euo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")/../../../.."
job=$(mktemp -d /tmp/apparent-dev-plow-t3-replay-proof-XXXXXX)
trap 'rm -rf -- "$job"' EXIT
export PLOW_CAPTURE_SCOPE=fixture
export PLOW_CAPTURE_STATE="$job/state"
export PLOW_CAPTURE_SPOOL="$job/spool"
mkdir "$PLOW_CAPTURE_STATE"
node --input-type=module - "$job/t3.sqlite" <<'JS'
import { DatabaseSync } from "node:sqlite";
const db = new DatabaseSync(process.argv[2]);
db.exec(`
  CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, payload_json TEXT);
  CREATE TABLE orchestration_v2_projection_runs (run_id TEXT, thread_id TEXT, requested_at TEXT, ordinal INTEGER, payload_json TEXT);
  CREATE TABLE orchestration_v2_projection_provider_threads (provider_thread_id TEXT, thread_id TEXT, payload_json TEXT);
  CREATE TABLE orchestration_v2_projection_run_attempts (attempt_id TEXT, thread_id TEXT, run_id TEXT, payload_json TEXT);
  CREATE TABLE orchestration_v2_projection_provider_turns (provider_turn_id TEXT, thread_id TEXT, run_attempt_id TEXT, payload_json TEXT);
`);
const thread = "fixture-thread";
db.prepare("INSERT INTO orchestration_v2_projection_threads VALUES (?,?)").run(
  thread, JSON.stringify({ id: thread, updatedAt: "2026-01-03T00:00:00.000Z" }));
const insert = db.prepare("INSERT INTO orchestration_v2_projection_runs VALUES (?,?,?,?,?)");
for (const [ordinal, date, clocks] of [
  [1, "2026-01-01", { status: "completed", completedAt: "2026-01-01T10:01:00.000Z" }],
  [2, "2026-01-01", { status: "running" }],
  [3, "2026-01-02", { status: "completed", completedAt: "2026-01-02T10:01:00.000Z" }],
]) {
  const id = "run-" + ordinal;
  const requestedAt = date + "T10:00:00.000Z";
  insert.run(id, thread, requestedAt, ordinal, JSON.stringify({
    id, threadId: thread, requestedAt, startedAt: requestedAt, ...clocks,
    transcript: "PRIVATE_REPLAY_FIXTURE",
  }));
}
db.close();
JS
replay() {
  node extract/readers/t3/replay-runs.ts "$job/t3.sqlite" \
    2026-01-01T00:00:00.000Z 2026-01-02T00:00:00.000Z fixture-thread
}
replay | jq -e '.replayed == 1 and .terminalRuns == 1'
replay | jq -e '.replayed == 0 and .terminalRuns == 1'
jq -se 'length == 1 and (.[0] | .eventId == "fixture:run-1"
  and .run.startedMs == 1767261600000 and .run.completedMs == 1767261660000
  and (tostring | contains("PRIVATE_REPLAY_FIXTURE") | not))' "$job/spool/t3/"*.jsonl
