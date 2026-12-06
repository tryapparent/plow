import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdtempSync, rmSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

const cli = fileURLToPath(new URL("./main.ts", import.meta.url));
const cutoff = 1_700_000_000_000;
const from = cutoff - 86_400_000;

test("compiled overview publishes per-thread work share and observed active lifecycle", () => {
  const parent = process.env.PLOW_TEST_DIRECTORY;
  const dir = mkdtempSync(parent ? join(parent, "overview-") : "/tmp/apparent-dev-plow-overview-test-");
  try {
    execFileSync(process.execPath, [cli, "--compile-overview", dir], { timeout: 90_000 });
    const overview = (evidence: unknown[], partial = false) => {
      const input = JSON.stringify({ mode: "transform-overview-v1", cutoffMs: cutoff, partial, evidence });
      const output = execFileSync(process.execPath, [cli], {
        input, encoding: "utf8", timeout: 30_000,
        env: { ...process.env, PLOW_OVERVIEW_MODULE: join(dir, "overview-v1.mjs") },
      });
      const binary = process.env.PLOW_TRANSFORM_BINARY;
      if (!binary) return output;
      const native = execFileSync(binary, ["+RTS", "--threads", "2", "-RTS"], {
        input, encoding: "utf8", timeout: 30_000,
      });
      assert.deepEqual(JSON.parse(native), JSON.parse(output));
      return native;
    };
    const receipt = (source: string, record: { eventId: string; timestampMs: number; [key: string]: unknown }) => ({
      reference: { version: 1, labels: { plow_source: source }, timestampNs: String(record.timestampMs) + "000000",
        lineSha256: createHash("sha256").update(JSON.stringify(record)).digest("hex") }, record,
    });
    const run = (key: string, requestedMs: number, startedMs: number, completedMs: number) => receipt("t3_history", {
      kind: "t3_activity_run", threadKey: key, observedMs: completedMs, revisionMs: completedMs,
      run: { id: key, requestedMs, startedMs, completedMs },
      eventId: key, timestampMs: completedMs,
    });
    const command = receipt("t3_history", {
      kind: "operation", threadId: "a", t3RunId: "a", operation: "command_execution",
      startedMs: from + 15, completedMs: from + 25, observedMs: from + 25, revisionMs: from + 25,
      eventId: "command", timestampMs: from + 25,
    });
    const ciJob = receipt("github_history", {
      kind: "github_actions_job", eventId: "ci-job", repository: "fixture/repo",
      runId: "123", attempt: "1", jobId: "456", conclusion: "success", jobName: "verify",
      createdMs: from + 25, startedMs: from + 35, completedMs: from + 75,
      timestampMs: from + 75, observedMs: from + 100,
    });
    const observation = (threadKey: string, observedMs: number, fields = {}) => receipt("t3_thread_observation", {
      schemaVersion: 2, kind: "t3_thread_observation", threadKey, title: threadKey, observedMs, ...fields,
      eventId: threadKey + ":" + observedMs, timestampMs: observedMs,
    });
    const poll = (observedMs: number, partial = false) => receipt("t3_thread_observation", {
      schemaVersion: 2, kind: "t3_thread_observation_coverage", scope: "local", observedMs,
      eventId: "poll:" + observedMs, timestampMs: observedMs, scannedCount: 40,
      candidateCount: partial ? 40 : 0, emittedCount: 0, partial,
    });
    const rows = [
      run("a", from - 10, from + 10, from + 40),
      run("b", from + 100, from + 180, from + 260),
      run("future-receipt", cutoff - 5000, cutoff - 4000, cutoff + 1),
      command,
      ciJob,
      poll(cutoff - 2000, true),
      poll(cutoff - 1000),
      observation("live", cutoff - 2000, { status: "starting", latestRunId: "current" }),
      observation("live", cutoff - 1000, { status: "running", activeRunId: "current", latestRunId: "current",
        activityRunStatus: "running", activityRunStartedMs: cutoff - 25_000,
        latestRunRequestedMs: cutoff - 30_000, latestRunStartedMs: cutoff - 25_000, settledAtMs: cutoff - 40_000 }),
      observation("live", cutoff + 1, { status: "idle" }),
      observation("old", cutoff - 60_001, { status: "running", latestRunId: "stale" }),
      observation("idle", cutoff - 1000, { status: "idle" }),
      observation("input", cutoff - 2000, { status: "idle",
        pendingRuntimeRequest: { kind: "user_input", blocking: true, createdMs: cutoff - 10_000 } }),
      observation("settled", cutoff - 2000, { status: "running", latestRunId: "settled", settledOverride: "settled" }),
      observation("different", cutoff - 1000, { status: "completed", latestRunId: "finished",
        latestRunRequestedMs: cutoff - 50_000, latestRunStartedMs: cutoff - 40_000, latestRunCompletedMs: cutoff - 30_000,
        activeRunId: "active", activityRunStatus: "running", activityRunStartedMs: cutoff - 20_000 }),
      observation("thread-wait", cutoff - 1000, { status: "waiting", blockedOnThreadWait: true }),
      observation("legacy", cutoff - 1000, { schemaVersion: 1, status: "running", turnId: "turn" }),
      observation("unknown", cutoff - 1000),
    ];
    const output = overview(rows);
    const report = JSON.parse(output);
    assert.equal(report.version, 3);
    assert.equal(report.cutoffMs, cutoff);
    assert.equal(report.windowStartMs, from);
    assert.equal(report.workShare.ratio, 0.5);
    assert.equal(report.workShare.measuredThreadCount, 2);
    assert.equal(report.workShare.measuredMs, 200);
    assert.deepEqual(report.operations, [
      { category: "Provider run", operation: "Provider run", runtimeMs: 100, executionCount: 3 },
      { category: "T3 admission", operation: "Request to provider start", runtimeMs: 90, executionCount: 2 },
      { category: "CI", operation: "verify · Job execution", runtimeMs: 40, executionCount: 1 },
      { category: "CI", operation: "verify · Job queue", runtimeMs: 10, executionCount: 1 },
      { category: "Command execution", operation: "Command execution", runtimeMs: 10, executionCount: 1 },
    ]);
    assert.deepEqual(report.activeThreads.map(({ threadKey, status }: { threadKey: string; status: string }) => [threadKey,status]),
      [["different","running"],["input","waiting_for_input"],["live","running"],["old","unknown"],["thread-wait","waiting_on_thread"]]);
    assert.deepEqual(report.activeThreads[0].phases,
      [{ phase: "provider", startMs: cutoff - 20_000, endMs: null }]);
    assert.deepEqual(report.activeThreads[1].phases,
      [{ phase: "waiting_for_input", startMs: cutoff - 10_000, endMs: null }]);
    assert.deepEqual(report.activeThreads[2].phases, [
      { phase: "admission", startMs: cutoff - 30_000, endMs: cutoff - 25_000 },
      { phase: "provider", startMs: cutoff - 25_000, endMs: null },
    ]);
    assert.equal(report.coverage.freshThreadObservations, 7);
    assert.equal(report.coverage.lifecycleStatus, "observed");
    assert.equal(report.coverage.partial, false);
    assert.equal(report.coverage.staleThreadObservations, 1);
    assert.equal(overview([...rows, ...rows].reverse()), output);
    const conflicted = JSON.parse(overview([
      observation("conflict", cutoff - 1000, { status: "idle" }),
      observation("conflict", cutoff - 1000, { status: "running" }),
    ], true));
    assert.equal(conflicted.coverage.partial, true);
    assert.equal(conflicted.coverage.conflictingThreadObservations, 1);
    assert.equal(conflicted.coverage.lifecycleStatus, "unknown");
    assert.equal(conflicted.workShare.ratio, null);
    assert.equal(conflicted.workShare.denominatorMs, null);
    assert.deepEqual(conflicted.activeThreads, []);
    const empty = JSON.parse(overview([poll(cutoff - 1000, true)]));
    assert.deepEqual(empty.activeThreads, []);
    assert.equal(empty.coverage.lifecycleStatus, "observed");
    assert.equal(empty.coverage.partial, true);
    const native = (sessionId: string, status: string, observedMs: number, threadKey = `codex:local:${sessionId}`) =>
      receipt("codex_thread_observation", { schemaVersion: 2, kind: "codex_thread_observation", scope: "local",
        sessionId, threadKey, status, title: "Native title", eventId: `${sessionId}:${observedMs}`,
        observedMs, timestampMs: observedMs });
    const nativePoll = receipt("codex_thread_observation", { schemaVersion: 2,
      kind: "codex_thread_observation_coverage", scope: "local", eventId: "native-poll", partial: true,
      observedMs: cutoff - 2000, timestampMs: cutoff - 2000 });
    const nativeRows = [native("running", "running", cutoff - 1000), native("input", "waiting_for_input", cutoff - 1000),
      native("idle", "running", cutoff - 2000), native("idle", "idle", cutoff - 1000),
      native("conflict", "running", cutoff - 1000), native("conflict", "waiting_for_approval", cutoff - 1000),
      native("wrong", "running", cutoff - 1000, "foreign-thread"), nativePoll, poll(cutoff - 1000)];
    const observed = JSON.parse(overview(nativeRows));
    assert.deepEqual(observed.activeThreads.map(({ threadKey, status, title, phases }) => [threadKey, status, title, phases]), [
      ["codex:local:input", "waiting_for_input", "Native title", [{ phase: "waiting_for_input", startMs: null, endMs: null }]],
      ["codex:local:running", "running", "Native title", [{ phase: "provider", startMs: null, endMs: null }]],
    ]);
    assert.equal(observed.coverage.lifecycleStatus, "observed");
    assert.equal(observed.coverage.conflictingThreadObservations, 1);
    assert.equal(observed.coverage.partial, true);
    assert.equal(JSON.parse(overview([nativePoll, poll(cutoff - 1000)])).coverage.partial, true);
    assert.equal(overview(nativeRows), overview([...nativeRows, ...nativeRows].reverse()));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
