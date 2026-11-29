import assert from "node:assert/strict";
import { test } from "node:test";
import { execute } from "./test-cli.ts";

const epoch = 1_700_000_000_000;

function policyOutput(input: unknown) {
  const result = execute(input);
  assert.ifError(result.error);
  assert.equal(result.status, 0, result.stderr);
  return result.stdout;
}

test("Activity serves both raw and summary ranges at 50,000 rows", () => {
  const day = 86_400_000;
  const to = epoch + 7 * day;
  const t3 = [];
  const github = [];
  for (let lane = 0; lane < 120; lane++) {
    const id = "run-" + lane;
    const start = to - (lane === 1 ? 2 * day : 60_000);
    const count = lane === 0 ? 9000 : lane === 1 ? 392 : 86;
    t3.push({ kind: "t3_activity_run", timestampMs: start + count + 1,
      run: { id, threadId: id, sessionId: id, startedMs: start, completedMs: start + count + 1 } });
    for (let i = 0; i < count; i++) {
      const op = { kind: "operation", eventId: id + "-" + i, t3RunId: id, threadId: id,
        operation: "command_execution", timestampMs: start + i + 2, startedMs: start + i, completedMs: start + i + 1 };
      t3.push(op, { ...op, revisionMs: 1, completedMs: op.timestampMs });
    }
  }
  for (let i = 0; i < 1200; i++) {
    const ci = { repository: "fixture/repo", runId: i + 1, attempt: 1, headSha: "fixture", timestampMs: to - 1 };
    github.push({ ...ci, kind: "github_actions_attempt", eventId: "attempt-" + i });
    for (let jobId = 1; jobId <= 8; jobId++) {
      github.push({ ...ci, kind: "github_actions_job", eventId: "job-" + i + "-" + jobId, jobId });
    }
  }
  assert.equal(t3.length + github.length, 50_000);
  const records = { t3_history: t3.map(row => JSON.stringify(row)), github_history: github.map(row => JSON.stringify(row)) };
  function report(view: string, range: string) {
    return JSON.parse(policyOutput({ to, view, range, operation: "all", observedMs: to, partial: true, records }));
  }
  const summaries = report("summaries", "7d");
  for (const range of ["24h", "7d"]) {
    const { threads, links, ci, ...overview } = report("activity", range);
    assert.equal(links.length, range === "7d" ? 120 : 119);
    assert.deepEqual(overview.totals, [{ category: "Provider", operation: "Command execution",
      ms: 9001 + 118 * 87 + (range === "7d" ? 393 : 0) }]);
    assert.deepEqual(overview, range === "7d" ? summaries.week : summaries.day);
  }
});
