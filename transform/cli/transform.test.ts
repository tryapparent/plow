import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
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
    const transform = (evidence: unknown[], partial = false) => {
      const input = JSON.stringify({ mode: "transform-v1", cutoffMs: cutoff, partial, evidence });
      const output = execFileSync(process.execPath, [cli], {
        input, encoding: "utf8", timeout: 30_000,
        env: { ...process.env, PLOW_TRANSFORM_MODULE: join(dir, "transform-v1.mjs") },
      });
      const binary = process.env.PLOW_TRANSFORM_BINARY;
      if (!binary) return output;
      const native = execFileSync(binary, ["+RTS", "--threads", "2", "-RTS"], {
        input, encoding: "utf8", timeout: 30_000,
      });
      assert.deepEqual(JSON.parse(native), JSON.parse(output));
      return native;
    };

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
    const verifierStep = (jobId: string, repository: string, action: string, end: number | null) =>
      reference("github_history", jobId, {
        kind: "github_actions_step", eventId: jobId, repository, runId: "7", attempt: "1",
        headSha: "a".repeat(40), jobId, stepNumber: 4, program: "bash", action,
        timestampMs: from + 426100, startedMs: from + 100, completedMs: end,
      });
    const evidence = [...normalized, ...native, github,
      verifierStep("734", "tryapparent/plow", "platform/enablement/grafana.sh", from + 426100),
      verifierStep("735", "tryapparent/plow", "platform/enablement/verify.sh", null),
      verifierStep("736", "fixture/repo", "platform/enablement/grafana.sh", from + 426100),
    ];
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
    const step = report.executions.find((row: { clockKind: string, category: string }) => row.clockKind === "ci_step" && row.category === "Rust build");
    assert.equal(step.durationMs, 2800);
    assert.equal(step.category, "Rust build");
    const steps = report.executions.filter((row: { clockKind: string }) => row.clockKind === "ci_step");
    const measuredVerifier = steps.find((row: { category: string }) => row.category === "Grafana integration");
    assert.equal(measuredVerifier.durationMs, 426000);
    assert.deepEqual(measuredVerifier.estimates, []);
    const untimedVerifier = steps.find((row: { category: string }) => row.category === "Platform verification");
    assert.equal(untimedVerifier.durationMs, null);
    assert.equal(untimedVerifier.endMs, null);
    assert.equal(steps.length, 4);
    assert.equal(steps.filter((row: { category: string }) => row.category === "Grafana integration").length, 1);
    assert.equal(execution("wrapper").threadId, "canonical-thread");
    assert.equal(execution("push").threadId, "canonical-thread");
    assert.equal(transform([...evidence, ...evidence].reverse()), output);
    assert.equal(JSON.parse(transform([], true)).coverage.partial, true);

    const grouped = Array.from({ length: 80 }, (_, index) => {
      const invocation = `batch-${index}`;
      const eventId = index === 0 || index === 79 ? "shared-start" : `${invocation}-start`;
      return [start(invocation, from + index, "parallel-thread", { eventId }),
        end(invocation, from + index + 100, "parallel-thread")];
    }).flat();
    const groupedOutput = transform(grouped);
    const executions = JSON.parse(groupedOutput).executions;
    assert.equal(executions.length, 80);
    assert.equal(executions.filter((item: { timingStatus: string }) => item.timingStatus === "conflicting_event_id").length, 2);
    assert.equal(executions.filter((item: { durationMs: number }) => item.durationMs === 100).length, 78);
    assert.equal(transform([...grouped, ...grouped].reverse()), groupedOutput);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
