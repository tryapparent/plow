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

test("compiled Transform publishes a replay-stable runtime snapshot", () => {
  const parent = process.env.PLOW_TEST_DIRECTORY;
  const dir = mkdtempSync(parent ? join(parent, "transform-") : "/tmp/apparent-dev-plow-transform-test-");
  try {
    execFileSync(process.execPath, [cli, "--compile-transform", dir], { timeout: 60_000 });
    const transform = (evidence: unknown[], partial = false) => execFileSync(process.execPath, [cli], {
      input: JSON.stringify({ mode: "transform-v1", cutoffMs: cutoff, partial, evidence }),
      env: { ...process.env, PLOW_TRANSFORM_MODULE: join(dir, "transform-v1.mjs") },
      encoding: "utf8",
      timeout: 30_000,
    });

    const start = (id: string, atMs: number | null, threadId: string, facts = {}) => ({
      source: "fixture", sessionId: "session", invocationId: id, eventId: id + "-start",
      kind: "start", atMs, threadId, ...facts,
    });
    const end = (id: string, atMs: number, threadId: string, facts = {}) => ({
      ...start(id, atMs, threadId), kind: "end", eventId: id + "-end", ...facts,
    });
    const cmd = (program: string, action: string, executed = true) => ({ program, args: [action], executed });
    const shell = (group: string, ...commands: ReturnType<typeof cmd>[]) => ({ syntax: { group, commands } });
    const build = shell("single", cmd("cargo", "build"));
    const compound = [cmd("cargo", "test"), cmd("git", "push")];
    const normalized = [
      start("build-a", from - 2000, "a", build), end("build-a", from + 2000, "a"),
      start("build-b", from + 1000, "a", build), end("build-b", from + 7000, "a"),
      start("build-c", from + 3000, "b", build), end("build-c", from + 7000, "b"),
      start("parallel", from + 1000, "c", shell("parallel", ...compound)), end("parallel", from + 8000, "c"),
      start("sequential", from + 3000, "c", shell("sequential", ...compound)), end("sequential", from + 7001, "c"),
      start("conditional", from + 3000, "c", shell("sequential", compound[0], cmd("git", "push", false))),
      end("conditional", from + 3001, "c"),
      end("web", cutoff, "b", { tool: "web_search", durationMs: 9000 }),
      start("reversed", from + 7, "d"), end("reversed", from + 5, "d"),
      start("collision", from + 8, "d"), start("collision", from + 9, "d"), end("collision", from + 10, "d"),
      start("disputed", from + 8, "d"), { ...start("disputed", from + 10, "d"), eventId: "alternate" },
      end("disputed", from + 11, "d"),
      start("open", cutoff, "d"), end("open", cutoff + 1, "d"),
      start("undated", null, "d"),
      { kind: "start", source: "fixture" },
      start("envelope", from + 1000, "c", { tool: "functions.exec", ...shell("parallel", ...compound) }),
      end("envelope", from + 1010, "c"),
      { kind: "activity", threadId: "activity-only", atMs: from + 1 },
      { kind: "activity", threadId: "excluded", atMs: from },
    ];
    const reference = (source: string, id: string, record: unknown, syntax?: unknown) => ({
      reference: { version: 1, labels: { plow_source: source }, timestampNs: String(from + 100) + "000000", lineSha256: id },
      record, syntax,
    });
    const provider = (method: string, item: object, syntax?: unknown) => reference("t3_file_actions", method + JSON.stringify(item), {
      kind: "t3_file_actions", method, threadId: "native", turnId: "turn", observedMs: from + 5000,
      item: { type: "commandExecution", ...item },
    }, syntax);
    const lexical = {
      language: "bash", hasError: false,
      nodes: [
        { parent: -1, named: true, type: "program" },
        { parent: 0, named: true, type: "command" },
        { parent: 1, named: true, type: "command_name" },
        { parent: 2, named: true, type: "word", text: "git" },
        { parent: 1, named: true, type: "word", text: "push" },
      ],
    };
    const native = [
      provider("item/started", { id: "push", startedAtMs: from + 100 }, lexical),
      provider("item/completed", { id: "push", startedAtMs: from + 100, completedAtMs: from + 2200 }),
      provider("item/completed", { id: "missing", commandActions: [{ type: "read" }] }),
      reference("t3_history", "run", { kind: "t3_activity_run",
        run: { threadId: "canonical-thread", sessionId: "native", startedMs: from - 100, completedMs: cutoff } }),
      ...["function_call", "function_call_output"].map((kind, index) => reference("codex_history", kind, {
        kind, eventId: kind, sessionId: "native", callId: "wrapper", timestampMs: from + 100 + index * 90000,
      })),
    ];
    const github = reference("github_history", "step", { kind: "github_actions_step", eventId: "step",
      repository: "fixture/repo", runId: "7", attempt: "1", headSha: "a".repeat(40), jobId: "733", stepNumber: 2,
      program: "cargo", action: "build", timestampMs: from + 2900, startedMs: from + 100, completedMs: from + 2900 });
    const evidence = [...normalized, ...native, github];
    const output = transform(evidence);
    const report = JSON.parse(output);
    assert.equal(report.version, 1);
    assert.equal(report.windowStartMs, from);
    assert.equal(report.cutoffMs, cutoff);
    assert.deepEqual(report.rankings, [
      { rank: 1, category: "Rust build", runtimeMs: 12000, executionCount: 3, affectedThreadCount: 2 },
      { rank: 2, category: "Compound shell invocation", runtimeMs: 11002, executionCount: 3, affectedThreadCount: 1 },
      { rank: 3, category: "Web search", runtimeMs: 9000, executionCount: 1, affectedThreadCount: 1 },
    ]);
    assert.deepEqual(report.estimatedRankings, [
      { rank: 1, category: "Rust test", runtimeMs: 9011, executionCount: 3, affectedThreadCount: 1 },
      { rank: 2, category: "Git push", runtimeMs: 9010, executionCount: 3, affectedThreadCount: 1 },
    ]);
    assert.equal(report.coverage.activeThreadCount, 6);
    assert.equal(report.coverage.unplacedEvidenceCount, 1);
    assert.equal(report.coverage.invalidEvidenceCount, 1);
    assert.equal(report.coverage.partial, true);
    const execution = (id: string) => report.executions.find((item: { invocationId: string }) => item.invocationId === id);
    assert.equal(execution("build-a").durationMs, 4000);
    assert.equal(execution("parallel").estimateMethod, "parallel");
    assert.deepEqual(execution("parallel").estimates.map(({ estimatedMs }: { estimatedMs: number }) => estimatedMs), [7000, 7000]);
    assert.deepEqual(execution("conditional").estimates, []);
    assert.equal(execution("web").startMs, null);
    assert.equal(execution("web").durationMs, 9000);
    assert.equal(execution("reversed").timingStatus, "reversed_clock");
    assert.equal(execution("collision").timingStatus, "conflicting_event_id");
    assert.equal(execution("collision").startMs, null);
    assert.equal(execution("disputed").timingStatus, "conflicting_start");
    assert.equal(execution("open").timingStatus, "missing_end");
    assert.equal(execution("push").category, "Git push");
    assert.equal(execution("push").receipts[0].reference.plowSource, "t3_file_actions");
    assert.equal(execution("missing").durationMs, null);
    assert.equal(execution("missing").category, "File inspection");
    assert.equal(execution("wrapper").clockKind, "tool_envelope");
    assert.equal(execution("envelope").clockKind, "tool_envelope");
    const step = report.executions.find((row: { clockKind: string }) => row.clockKind === "ci_step");
    assert.equal(step.durationMs, 2800);
    assert.equal(step.category, "Rust build");
    assert.equal(execution("wrapper").threadId, "canonical-thread");
    assert.equal(execution("push").threadId, "canonical-thread");
    assert.equal(transform([...evidence, ...evidence].reverse()), output);
    assert.equal(JSON.parse(transform([], true)).coverage.partial, true);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("Activity attaches a measured step to its exact CI attempt and links the runner log", () => {
  const now = Date.now();
  const sha = "a".repeat(40);
  const ci = { repository: "fixture/repo", runId: "7", attempt: "1", headSha: sha, timestampMs: now - 1000 };
  const step = { ...ci, eventId: "step", kind: "github_actions_step", jobId: "733", stepNumber: 2,
    program: "cargo", action: "build", startedMs: now - 5000, completedMs: now - 1000 };
  const body = { view: "activity", range: "24h", operation: "all", to: now, partial: false, records: {
    t3_history: [{ kind: "t3_ci_link", eventId: "link", threadId: "fixture-thread", ...ci }].map(row => JSON.stringify(row)),
    github_history: [{ ...ci, eventId: "attempt", kind: "github_actions_attempt" },
      step, { ...step, eventId: "other", headSha: "b".repeat(40), stepNumber: 3 }, step].map(row => JSON.stringify(row)),
  } };
  const report = JSON.parse(execFileSync(process.execPath, [cli], {
    input: JSON.stringify(body), encoding: "utf8", timeout: 30_000,
  }));
  assert.equal(report.ci.length, 1);
  assert.deepEqual(report.ci[0].spans, [{ a: now - 5000, b: now - 1000, n: "Rust build",
    u: "https://github.com/fixture/repo/actions/runs/7/job/733#step:2:1" }]);
});

test("compiled overview publishes per-thread work share and observed active lifecycle", () => {
  const parent = process.env.PLOW_TEST_DIRECTORY;
  const dir = mkdtempSync(parent ? join(parent, "overview-") : "/tmp/apparent-dev-plow-overview-test-");
  try {
    execFileSync(process.execPath, [cli, "--compile-overview", dir], { timeout: 90_000 });
    const overview = (evidence: unknown[], partial = false) => execFileSync(process.execPath, [cli], {
      input: JSON.stringify({ mode: "transform-overview-v1", cutoffMs: cutoff, partial, evidence }),
      env: { ...process.env, PLOW_OVERVIEW_MODULE: join(dir, "overview-v1.mjs") },
      encoding: "utf8",
      timeout: 30_000,
    });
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
    const observation = (threadKey: string, observedMs: number, fields = {}) => receipt("t3_thread_observation", {
      schemaVersion: 1, kind: "t3_thread_observation", threadKey, title: threadKey, observedMs, ...fields,
      eventId: threadKey + ":" + observedMs, timestampMs: observedMs,
    });
    const rows = [
      run("a", from - 10, from + 10, from + 40),
      run("b", from + 100, from + 180, from + 260),
      run("future-receipt", cutoff - 5000, cutoff - 4000, cutoff + 1),
      command,
      observation("live", cutoff - 2000, { status: "starting" }),
      observation("live", cutoff - 1000, { status: "running", turnId: "current", turnState: "running",
        turnRequestedMs: cutoff - 30_000, turnStartedMs: cutoff - 25_000, settledAtMs: cutoff - 40_000 }),
      observation("live", cutoff + 1, { status: "idle" }),
      observation("old", cutoff - 60_001, { status: "running" }),
      observation("idle", cutoff - 1000, { status: "idle" }),
      observation("input", cutoff - 2000, { status: "running", hasPendingUserInput: true }),
      observation("settled", cutoff - 2000, { status: "running", settledOverride: "settled" }),
    ];
    const output = overview(rows);
    const report = JSON.parse(output);
    assert.equal(report.version, 1);
    assert.equal(report.cutoffMs, cutoff);
    assert.equal(report.windowStartMs, from);
    assert.equal(report.workShare.ratio, 0.625);
    assert.equal(report.workShare.measuredThreadCount, 2);
    assert.equal(report.workShare.measuredMs, 200);
    assert.deepEqual(report.operations, [
      { category: "Provider", operation: "Provider run", runtimeMs: 100, executionCount: 3 },
      { category: "T3 admission", operation: "Request to provider start", runtimeMs: 90, executionCount: 2 },
      { category: "Provider", operation: "Command execution", runtimeMs: 10, executionCount: 1 },
    ]);
    assert.deepEqual(report.activeThreads.map(({ threadKey, status }: { threadKey: string; status: string }) => [threadKey,status]),
      [["input","waiting_for_input"],["live","running"],["old","unknown"]]);
    assert.deepEqual(report.activeThreads[1].phases, [
      { phase: "admission", startMs: cutoff - 30_000, endMs: cutoff - 25_000 },
      { phase: "provider", startMs: cutoff - 25_000, endMs: null },
    ]);
    assert.equal(report.coverage.freshThreadObservations, 4);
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
    assert.equal(conflicted.activeThreads[0].status, "unknown");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
