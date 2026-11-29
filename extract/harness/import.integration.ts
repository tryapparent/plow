import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { once } from "node:events";
import { test } from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { join } from "node:path";
import { read, referenceKey, validReference, type Evidence } from "../loki.ts";

const origin = process.env.PLOW_LOKI_ORIGIN;
const workdir = process.env.PLOW_LGTM_WORKDIR;
const endpoint = { origin: origin ?? "", tenant: "plow-fixture" };
const now = Date.now();
const window = {
  startNs: String(BigInt(now - 3_600_000) * 1_000_000n),
  endNs: String(BigInt(now + 120_000) * 1_000_000n),
};
const env = { ...process.env, PLOW_CAPTURE_SCOPE: "fixture-install" };

function input(...events: object[]) {
  return events.map(event => JSON.stringify(event)).join("\n") + "\n";
}

function sourceArgs(source: string) {
  return ["extract/harness/import.ts", source, join(workdir!, "spool")];
}

function importOnce(source: string, body: string, status: number) {
  const child = spawnSync(process.execPath, sourceArgs(source), { env, encoding: "utf8", input: body, timeout: 10_000 });
  assert.equal(child.status, status, child.error?.message ?? child.stderr);
  return JSON.parse(child.stderr.trim().split("\n").at(-1)!);
}

async function until(predicate: (evidence: Evidence[]) => boolean) {
  for (let attempt = 0; attempt < 50; attempt++) {
    try {
      const result = await read(window, endpoint);
      if (predicate(result.evidence)) return result.evidence;
    } catch (error) {
      if (attempt === 49) throw error;
    }
    await delay(250);
  }
  throw Error("Timed out reading the projected harness evidence from Loki");
}

test("Claude, Pi and Antigravity receipts survive Alloy, Loki and runtime Transform", {
  skip: origin && workdir ? false : "Run extract/enablement/verify.sh",
  timeout: 65_000,
}, async t => {
  const start = {
    type: "assistant", uuid: "claude-start", sessionId: "local-claude", timestamp: new Date(now - 240_000).toISOString(),
    message: {
      id: "msg-start", model: "claude-test",
      usage: { input_tokens: 7, cache_read_input_tokens: 1152, cache_creation_input_tokens: 128, output_tokens: 42 },
      content: [{ type: "text", text: "PRIVATE_HARNESS_CANARY" },
        { type: "tool_use", id: "call-one", name: "Bash", input: { command: "PRIVATE_HARNESS_CANARY" } }],
    },
  };
  const end = {
    type: "user", uuid: "claude-end", parentUuid: start.uuid, sessionId: start.sessionId,
    timestamp: new Date(now - 239_950).toISOString(),
    message: { content: [{ type: "tool_result", tool_use_id: "call-one", is_error: false, content: "PRIVATE_HARNESS_CANARY" }] },
  };
  const retained = input(start, end);
  const counts = importOnce("claude-code", retained + "broken line\n" + '{"type":"unfinished"', 2);
  assert.equal(counts.invalid, 2);
  assert.equal(counts.partial, true);
  const first = await until(rows => rows.filter(row => row.reference.labels.plow_source === "claude_code_history").length === 3);
  const claude = first.filter(row => row.reference.labels.plow_source === "claude_code_history");
  const used = claude.find(row => row.record.kind === "tool_use")!;
  const returned = claude.find(row => row.record.kind === "tool_result")!;
  const usage = claude.find(row => row.record.kind === "message_usage")!;
  assert.deepEqual([used.record.callId, returned.record.callId], ["call-one", "call-one"]);
  assert.equal(used.reference.timestampNs, String(BigInt(Date.parse(start.timestamp)) * 1_000_000n));
  assert.equal(returned.record.parentEventId, start.uuid);
  assert.equal(usage.record.sourceScope, env.PLOW_CAPTURE_SCOPE);
  assert.deepEqual(usage.record.usage, { inputTokens: 7, cacheReadInputTokens: 1152, cacheCreationInputTokens: 128, outputTokens: 42 });

  const conversation_id = "agy-session";
  const init = { event: "init", conversation_id, init: { model: "gemini-test", cwd: "PRIVATE_HARNESS_CANARY" } };
  const tool = {
    event: "step_update",
    step_update: {
      conversation_id, step_index: 4, state: "DONE", step_type: "tool", tool_name: "run_command", duration_seconds: 0.07,
      tool_info: { parameters: { CommandLine: "PRIVATE_HARNESS_CANARY" }, output: "PRIVATE_HARNESS_CANARY" },
    },
  };
  const result = {
    event: "result",
    result: {
      conversation_id, status: "SUCCESS", num_turns: 1, duration_seconds: 0.9, response: "PRIVATE_HARNESS_CANARY",
      usage: { input_tokens: 300, output_tokens: 40, thinking_tokens: 4, cache_read_tokens: 210, total_tokens: 340 },
    },
  };
  const live = spawn(process.execPath, sourceArgs("antigravity"), { env, stdio: ["pipe", "ignore", "ignore"] });
  const exited = once(live, "exit");
  t.after(() => { if (live.exitCode === null) live.kill(); });
  live.stdin.write(input(init, tool));
  const captured = await until(rows => rows.some(row => row.record.kind === "antigravity_step"));
  const step = captured.find(row => row.record.kind === "antigravity_step")!;
  assert.equal(step.record.timestampMs, null);
  assert.equal(step.record.stepIndex, 4);
  assert.equal(step.record.durationSeconds, 0.07);
  assert.equal(step.record.sessionId, conversation_id);
  assert.equal(step.reference.labels.plow_source, "antigravity_history");
  assert(BigInt(step.reference.timestampNs) >= BigInt(now) * 1_000_000n);
  live.stdin.end(input(result));
  assert.deepEqual(await exited, [0, null]);
  const pi = input(
    { type: "session", id: "pi-session", version: 3, timestamp: start.timestamp, cwd: "PRIVATE_HARNESS_CANARY" },
    { type: "message", id: "pi-a", parentId: null, timestamp: start.timestamp, message: {
      role: "assistant", model: "fixture", provider: "fixture", timestamp: now - 240_015,
      usage: { input: 7, output: 42, cacheRead: 1152, cacheWrite: 128, totalTokens: 1329 },
      content: [{ type: "toolCall", id: "call-one|fc_item", name: "bash", arguments: { cmd: "PRIVATE_HARNESS_CANARY" } }],
    } },
    { type: "message", id: "pi-b", parentId: "pi-a", timestamp: end.timestamp, message: {
      role: "toolResult", toolCallId: "call-one|fc_item", toolName: "bash",
      isError: true, content: [{ type: "text", text: "PRIVATE_HARNESS_CANARY" }],
    } },
  );
  assert.equal(importOnce("pi", pi, 0).rows, 4);
  const all = await until(rows => rows.some(row => row.record.kind === "antigravity_result") &&
    rows.filter(row => row.reference.labels.plow_source === "pi_history").length === 4);
  const piResult = all.find(row => row.record.kind === "pi_tool_result")!;
  assert.equal(piResult.record.parentEventId, "pi-a");
  assert.equal(piResult.record.isError, true);
  assert.equal(all.find(row => row.record.kind === "pi_tool_call")!.record.messageTimestampMs, now - 240_015);
  assert.deepEqual(all.find(row => row.record.kind === "pi_message_usage")!.record.usage,
    { input: 7, output: 42, cacheRead: 1152, cacheWrite: 128, totalTokens: 1329 });
  const aggregate = all.find(row => row.record.kind === "antigravity_result")!;
  assert.deepEqual(aggregate.record.usage, result.result.usage);
  const evidence = all.filter(row => ["claude_code_history", "antigravity_history", "pi_history"].includes(row.reference.labels.plow_source));
  assert.equal(evidence.length, 10);
  for (const row of evidence) {
    assert(validReference(row.reference));
    assert(!JSON.stringify(row).includes("PRIVATE_HARNESS_CANARY"));
  }

  const cutoffMs = Date.now();
  const modulePath = join(workdir!, "transform-v1.mjs");
  const compile = spawnSync(process.execPath, ["transform/cli/main.ts", "--compile-transform", workdir!],
    { encoding: "utf8", timeout: 50_000 });
  assert.equal(compile.status, 0, compile.error?.message ?? compile.stderr);
  const transform = (rows: Evidence[]) => {
    const child = spawnSync(process.execPath, ["transform/cli/main.ts"], {
      env: { ...env, PLOW_TRANSFORM_MODULE: modulePath }, encoding: "utf8", timeout: 10_000,
      input: JSON.stringify({ mode: "transform-v1", cutoffMs, evidence: rows }),
    });
    assert.equal(child.status, 0, child.error?.message ?? child.stderr);
    return JSON.parse(child.stdout);
  };
  const report = transform(evidence);
  assert.equal(report.coverage.partial, false);
  assert.equal(report.executions.length, 3);
  for (const source of ["claude_code_history", "pi_history"]) {
    const execution = report.executions.find(row => row.source === source);
    assert.equal(execution.clockKind, "tool_envelope");
    assert.equal(execution.durationMs, 50);
    assert.equal(execution.receipts.length, 2);
  }
  const reported = report.executions.find(row => row.source === "antigravity_history");
  assert.equal(reported.clockKind, "reported_step");
  assert.equal(reported.durationMs, 70);
  assert.equal(reported.startMs, null);
  assert.equal(reported.endMs, null);
  assert.equal(reported.windowRuntimeMs, null);
  assert.deepEqual(report.rankings, []);

  importOnce("pi", pi, 0);
  importOnce("claude-code", retained, 0);
  importOnce("antigravity", input(init, tool, result), 0);
  await delay(750);
  const replayed = await read(window, endpoint);
  assert.deepEqual(replayed.evidence.filter(row => evidence.some(expected => expected.record.eventId === row.record.eventId))
    .map(row => referenceKey(row.reference)).sort(), evidence.map(row => referenceKey(row.reference)).sort());
  assert.deepEqual(transform(replayed.evidence.filter(row => evidence.some(expected => expected.record.eventId === row.record.eventId))), report);
  const exact = await read({ ...window, reference: step.reference }, endpoint);
  assert.equal(exact.referenceFound, true);
});
