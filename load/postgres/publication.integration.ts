import assert from "node:assert/strict";
import { execFileSync, spawn, spawnSync } from "node:child_process";
import { once } from "node:events";
import { readFileSync } from "node:fs";
import { createInterface } from "node:readline";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";

const writer = fileURLToPath(new URL("./publish.ts", import.meta.url));
const migrate = fileURLToPath(new URL("../enablement/deploy/migrate.sh", import.meta.url));
const writerEnv = login("plow_ingest", process.env.PLOW_PG_WRITER_FILE!);
const readerEnv = login("plow_dashboard", process.env.PLOW_PG_READER_FILE!);
const adminEnv = login("postgres", process.env.PLOW_PG_ADMIN_FILE!);
const psqlArgs = ["-X", "-qAtw", "-v", "ON_ERROR_STOP=1", "-v", "VERBOSITY=sqlstate"];

function login(PGUSER: string, file: string) {
  return { ...process.env, PGUSER, PGPASSWORD: readFileSync(file, "utf8").trimEnd() };
}

function sql(query: string, env = readerEnv) {
  return execFileSync("psql", [...psqlArgs, "-c", query], { env, encoding: "utf8" }).trim();
}

function write(operation: "publish" | "upsert", batch: unknown, drop = false) {
  return spawnSync(process.execPath, [writer, operation], {
    encoding: "utf8",
    input: JSON.stringify(batch),
    env: { ...writerEnv, PLOW_TEST_DROP_RECEIPT: drop ? "1" : "0" },
  });
}

function receipt(batch: ReturnType<typeof report>) {
  const result = write("publish", batch);
  assert.equal(result.status, 0, result.stderr);
  return JSON.parse(result.stdout) as { snapshotId: string; publishedAt: string };
}

const cutoff = 1735689600000;
const measured = {
  source: "codex", sessionId: "synthetic-session", invocationId: "invoke-1",
  threadId: "thread-1", startMs: cutoff - 2500, endMs: cutoff - 2000, durationMs: 500,
  category: "verification", sourceEvidence: { recordId: "synthetic-record" },
};
const partial = {
  ...measured, invocationId: "invoke-2", threadId: null, endMs: null, durationMs: null, category: null,
};

function report(cutoffMs: number, execution = measured) {
  return {
    version: 1, windowStartMs: cutoffMs - 86400000, cutoffMs,
    executions: [execution, partial],
    coverage: { activeThreadCount: 3, unknownExecutionCount: 1 },
    rankings: [{
      rank: 1, category: execution.category, runtimeMs: execution.durationMs,
      executionCount: 1, affectedThreadCount: 1,
    }],
  };
}

function latest() {
  return sql(`
    SELECT concat_ws(',', s.snapshot_id, s.cutoff_ms, s.active_thread_count,
                     r.runtime_ms, i.duration_ms, i.evidence->'sourceEvidence'->>'recordId')
    FROM plow_read.latest_snapshot s
    JOIN plow_read.rankings r USING (snapshot_id)
    JOIN plow_read.invocations i USING (snapshot_id)
    WHERE i.invocation_id = 'invoke-1';
  `);
}

const first = report(cutoff);
assert.equal(sql("SELECT count(*) FROM plow_read.latest_snapshot"), "0");
const upsert = write("upsert", first);
assert.equal(upsert.status, 0, upsert.stderr);
const upsertReplay = write("upsert", first);
assert.equal(upsertReplay.status, 0, upsertReplay.stderr);
assert.equal(sql("SELECT count(*) FROM plow_load.executions", adminEnv), "2");
assert.equal(sql("SELECT count(*) FROM plow_read.latest_snapshot"), "0");

const lost = write("publish", first, true);
assert.equal(lost.status, 1, lost.stderr);
assert.equal(lost.stdout, "");
assert.match(lost.stderr, /receipt unavailable/);
const committedRow = sql(`
  SELECT json_build_object('snapshotId', snapshot_id::text,
                           'publishedAt', to_char(published_at AT TIME ZONE 'UTC',
                                                 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))
  FROM plow_read.latest_snapshot;
`);
assert.ok(committedRow, `Expected commit before retry. Client output: ${readFileSync(process.env.PLOW_LOAD_DROP_LOG!, "utf8")}`);
const committed = JSON.parse(committedRow);
const firstReceipt = receipt(first);
assert.deepEqual(firstReceipt, committed);
assert.equal(latest(), `${firstReceipt.snapshotId},${cutoff},3,500,500,synthetic-record`);
assert.deepEqual(receipt(first), firstReceipt);
assert.equal(sql("SELECT count(*) FROM plow_read.snapshots"), "1");
assert.equal(sql("SELECT coverage->>'unknownExecutionCount' FROM plow_read.latest_snapshot"), "1");
assert.equal(sql("SELECT count(*) FROM plow_read.invocations WHERE duration_ms IS NULL AND thread_id IS NULL"), "1");
assert.equal(sql(`SELECT published_at = '${firstReceipt.publishedAt}'::timestamptz FROM plow_read.latest_snapshot`), "t");

const newer = { ...measured, endMs: measured.endMs + 200, durationMs: 700 };
const second = report(cutoff + 1000, newer);
const executionConflict = write("upsert", { ...first, executions: [newer, partial] });
assert.equal(executionConflict.status, 1);
assert.match(executionConflict.stderr, /23505/);
const conflict = write("publish", { ...first, coverage: { activeThreadCount: 4 } });
assert.equal(conflict.status, 1);
assert.match(conflict.stderr, /23505/);
const invalid = write("publish", { ...second, rankings: [...second.rankings, ...second.rankings] });
assert.equal(invalid.status, 1);
assert.match(invalid.stderr, /23505/);
assert.equal(sql("SELECT count(*) FROM plow_read.snapshots"), "1");
assert.equal(sql("SELECT evidence->>'durationMs' FROM plow_load.executions WHERE invocation_id = 'invoke-1'", adminEnv), "500");

const held = spawn("psql", psqlArgs, { env: writerEnv, stdio: ["pipe", "pipe", "inherit"] });
const finished = once(held, "exit");
const lines = createInterface({ input: held.stdout })[Symbol.asyncIterator]();
try {
  held.stdin.write(`
    BEGIN;
    SELECT plow_load.publish_snapshot(convert_from(decode('${Buffer.from(JSON.stringify(second)).toString("hex")}', 'hex'), 'UTF8')::jsonb);
  `);
  const acknowledgement = await lines.next();
  assert.equal(acknowledgement.done, false);
  const secondReceipt = JSON.parse(acknowledgement.value);
  assert.equal(latest(), `${firstReceipt.snapshotId},${cutoff},3,500,500,synthetic-record`);
  held.stdin.end("COMMIT;\n");
  assert.deepEqual(await finished, [0, null]);
  assert.equal(latest(), `${secondReceipt.snapshotId},${second.cutoffMs},3,700,700,synthetic-record`);
  assert.deepEqual(receipt(second), secondReceipt);
} finally {
  held.stdin.end();
  await finished;
}

const oldReplay = write("upsert", first);
assert.equal(oldReplay.status, 0, oldReplay.stderr);
assert.equal(sql("SELECT evidence->>'durationMs' FROM plow_load.executions WHERE invocation_id = 'invoke-1'", adminEnv), "700");
assert.equal(sql(`SELECT duration_ms FROM plow_read.invocations WHERE invocation_id = 'invoke-1' AND snapshot_id = ${firstReceipt.snapshotId}`), "500");

const empty = { ...report(cutoff + 2000), executions: [], rankings: [], coverage: { activeThreadCount: 0 } };
const emptyReceipt = receipt(empty);
assert.equal(sql("SELECT active_thread_count FROM plow_read.latest_snapshot"), "0");
assert.equal(sql(`SELECT count(*) FROM plow_read.rankings WHERE snapshot_id = ${emptyReceipt.snapshotId}`), "0");
assert.deepEqual(receipt(first), firstReceipt);

for (const query of [
  "SELECT * FROM plow_load.executions",
  "DELETE FROM plow_read.invocations",
  "SELECT plow_load.upsert_executions('{}')",
]) {
  const denied = spawnSync("psql", [...psqlArgs, "-c", query], { env: readerEnv, encoding: "utf8" });
  assert.notEqual(denied.status, 0);
  assert.match(denied.stderr, /42501/);
}

const compose = ["compose", "-f", process.env.PLOW_LOAD_COMPOSE!];
const originalContainer = process.env.PLOW_LOAD_TEST_CONTAINER ?? "";
assert.match(originalContainer, /^[a-f0-9]{64}$/);
execFileSync("docker", [...compose, "up", "-d", "--wait", "--wait-timeout", "60", "postgres"], {
  stdio: "inherit",
});
const reappliedContainer = execFileSync("docker", [...compose, "ps", "-q", "postgres"], {
  encoding: "utf8",
}).trim();
assert.equal(reappliedContainer, originalContainer);
execFileSync("bash", [migrate, "-f", process.env.PLOW_LOAD_COMPOSE!], { stdio: "inherit" });
assert.equal(sql("SELECT count(*) FROM plow_migrations.applied", adminEnv), "1");
assert.equal(sql("SELECT count(*) FROM plow_read.snapshots"), "3");
assert.deepEqual(receipt(empty), emptyReceipt);

function recoveryState() {
  return execFileSync("docker", ["inspect", "--format",
    "{{.HostConfig.RestartPolicy.Name}} {{.RestartCount}} {{.State.Health.Status}}", originalContainer,
  ], { encoding: "utf8" }).trim();
}

assert.equal(recoveryState(), "unless-stopped 0 healthy");
execFileSync("docker", ["exec", "--user", "postgres", originalContainer,
  "sh", "-ec", 'pg_ctl -D "$PGDATA" stop -m immediate -W',
], { stdio: "inherit" });
const deadline = Date.now() + 45000;
let state = recoveryState();
while (state !== "unless-stopped 1 healthy" && Date.now() < deadline) {
  await delay(1000);
  state = recoveryState();
}
assert.equal(state, "unless-stopped 1 healthy");
assert.equal(sql("SELECT count(*) FROM plow_read.snapshots"), "3");
assert.equal(sql(`SELECT duration_ms FROM plow_read.invocations WHERE invocation_id = 'invoke-1' AND snapshot_id = ${firstReceipt.snapshotId}`), "500");
assert.deepEqual(receipt(empty), emptyReceipt);
console.log("Verified replay, unknown commit receipt, rollback, coherent snapshot reads, reader grants, Compose and migration reapply, and automatic PostgreSQL recovery with durable snapshots.");
