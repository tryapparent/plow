import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const writer = fileURLToPath(new URL("./publish.ts", import.meta.url));
const migrate = fileURLToPath(new URL("../enablement/deploy/migrate.sh", import.meta.url));
const psql = ["-X", "-qAtw", "-v", "ON_ERROR_STOP=1", "-v", "VERBOSITY=sqlstate"];
const readerEnv = {
  ...process.env, PGUSER: "plow_dashboard",
  PGPASSWORD: readFileSync(process.env.PLOW_PG_READER_FILE!, "utf8").trimEnd(),
};
const writerEnv = {
  ...process.env, PGUSER: "plow_ingest",
  PGPASSWORD: readFileSync(process.env.PLOW_PG_WRITER_FILE!, "utf8").trimEnd(),
};

function read(query: string) {
  return execFileSync("psql", [...psql, "-c", query], { env: readerEnv, encoding: "utf8" }).trim();
}

function publish(batch: unknown, drop = false) {
  return spawnSync(process.execPath, [writer, "publish-overview"], {
    encoding: "utf8",
    input: JSON.stringify(batch),
    env: { ...writerEnv, PLOW_TEST_DROP_RECEIPT: drop ? "1" : "0" },
  });
}

function receipt(batch: unknown) {
  const result = publish(batch);
  assert.equal(result.status, 0, result.stderr);
  return JSON.parse(result.stdout);
}

const container = process.env.PLOW_LOAD_TEST_CONTAINER!;
const started = execFileSync("docker", ["inspect", "--format", "{{.State.StartedAt}}", container], {
  encoding: "utf8",
});
const originalRanking = read("SELECT row_to_json(s) FROM plow_read.latest_snapshot s");
assert.ok(originalRanking);
for (let attempt = 0; attempt < 2; attempt++) {
  execFileSync("bash", [migrate, "--schema-only", "-f", process.env.PLOW_LOAD_COMPOSE!], {
    stdio: "inherit",
  });
  assert.equal(read("SELECT row_to_json(s) FROM plow_read.latest_snapshot s"), originalRanking);
}
assert.equal(execFileSync("docker", ["inspect", "--format", "{{.State.StartedAt}}", container], {
  encoding: "utf8",
}), started);
assert.equal(read("SELECT count(*) FROM plow_read.latest_overview"), "0");

const cutoff = 1735689600234;
const overview = {
  version: 1, cutoffMs: cutoff, windowStartMs: cutoff - 86400000,
  coverage: { partial: true, missing: ["fixture-source"] },
  workShare: {
    ratio: 0.625, measuredThreadCount: 2, denominatorMs: 15000, measuredMs: 12000, gapMs: 3000,
    buckets: [{ bucket: "Provider run", runtimeMs: 7000 }, { bucket: "Admission wait", runtimeMs: 5000 }],
  },
  operations: [{ category: "Verification", operation: "Integration", runtimeMs: 2400, executionCount: 2 }],
  activeThreads: [{
    threadKey: "thread-fixture", title: "Synthetic task", status: "running", observedAtMs: cutoff - 111,
    phases: [
      { phase: "provider", startMs: cutoff - 999, endMs: cutoff - 555 },
      { phase: "provider", startMs: cutoff - 333, endMs: null },
    ],
  }],
};

const lost = publish(overview, true);
assert.equal(lost.status, 1, lost.stderr);
assert.match(lost.stderr, /receipt unavailable/);
const visible = read(`
  SELECT json_build_object('snapshotId', snapshot_id::text,
    'publishedAt', to_char(published_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))
  FROM plow_read.latest_overview
`);
assert.ok(visible, "The overview commit must be visible before retry");
const original = JSON.parse(visible);
assert.deepEqual(receipt(overview), original);
assert.deepEqual(receipt(overview), original);
assert.equal(read("SELECT count(*) FROM plow_read.overview_snapshots"), "1");
assert.equal(read(`
  SELECT concat_ws('|', work_share_ratio, measured_thread_count, denominator_ms, measured_ms, gap_ms,
                        coverage->>'partial')
  FROM plow_read.latest_overview
`), "0.625|2|15000|12000|3000|true");
assert.equal(read(`
  SELECT concat_ws('|', w.runtime_ms, o.category, o.operation, o.runtime_ms, o.execution_count, t.title,
    t.status, (extract(epoch FROM t.observed_at) * 1000)::bigint,
    (extract(epoch FROM p.phase_start) * 1000)::bigint, p.phase_end IS NULL)
  FROM plow_read.latest_overview s JOIN plow_read.overview_work_share w USING (snapshot_id)
  JOIN plow_read.overview_operations o USING (snapshot_id)
  JOIN plow_read.overview_active_threads t USING (snapshot_id)
  JOIN plow_read.overview_thread_phases p USING (snapshot_id, thread_key)
  WHERE w.bucket = 'Provider run' AND p.phase_index = 2
`), `7000|Verification|Integration|2400|2|Synthetic task|running|${cutoff - 111}|${cutoff - 333}|t`);

const conflict = publish({ ...overview, coverage: { partial: false } });
assert.equal(conflict.status, 1);
assert.match(conflict.stderr, /23505/);
const invalid = publish({
  ...overview, cutoffMs: cutoff + 1, operations: [...overview.operations, ...overview.operations],
});
assert.equal(invalid.status, 1);
assert.match(invalid.stderr, /23505/);
assert.equal(read("SELECT count(*) FROM plow_read.overview_snapshots"), "1");
assert.equal(read("SELECT count(*) FROM plow_read.overview_work_share"), "2");
assert.equal(read("SELECT count(*) FROM plow_read.overview_thread_phases"), "2");

const revised = {
  ...overview, version: 2,
  workShare: { ...overview.workShare, ratio: 0.5 },
};
const revisedReceipt = receipt(revised);
assert.notEqual(revisedReceipt.snapshotId, original.snapshotId);
assert.deepEqual(receipt(revised), revisedReceipt);
assert.deepEqual(receipt(overview), original);
assert.equal(read("SELECT concat_ws('|', version, work_share_ratio) FROM plow_read.latest_overview"), "2|0.5");

const jobDetail = {
  ...revised, version: 3,
  operations: [{ category: "CI", operation: "verify · Job execution", runtimeMs: 2400, executionCount: 1 }],
};
const jobDetailReceipt = receipt(jobDetail);
assert.deepEqual(receipt(jobDetail), jobDetailReceipt);
assert.deepEqual(receipt(revised), revisedReceipt);
assert.equal(read(`SELECT operation FROM plow_read.latest_overview JOIN plow_read.overview_operations
  USING (snapshot_id) WHERE version = 3`), "verify · Job execution");

const unmeasured = {
  ...overview, cutoffMs: cutoff + 2,
  workShare: { ratio: null, measuredThreadCount: 0, buckets: [] },
  operations: [], activeThreads: [],
};
assert.equal(receipt(unmeasured).snapshotId, read("SELECT snapshot_id FROM plow_read.latest_overview"));
assert.equal(read("SELECT work_share_ratio IS NULL AND gap_ms IS NULL FROM plow_read.latest_overview"), "t");
assert.deepEqual(receipt(overview), original);
assert.equal(read("SELECT row_to_json(s) FROM plow_read.latest_snapshot s"), originalRanking);

const denied = spawnSync("psql", [...psql, "-c", "SELECT plow_load.publish_overview('{}')"], {
  env: readerEnv, encoding: "utf8",
});
assert.notEqual(denied.status, 0);
assert.match(denied.stderr, /42501/);
console.log("Verified additive overview migration, committed receipt replay, complete read views, rollback, and ranking compatibility.");
