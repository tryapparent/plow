import assert from "node:assert/strict";
import { test } from "node:test";
import { readThreadTraceHours } from "../loki.ts";

const origin = process.env.PLOW_LOKI_ORIGIN;

test("The hourly trace read recovers a dense T3 operations range from Loki", {
  skip: !origin,
  timeout: 120_000,
}, async () => {
  const endpoint = { origin: origin!, tenant: "plow-extract-density" };
  const start = BigInt(Date.parse("2025-06-03T12:00:00Z")) * 1_000_000n;
  const operationCount = 33_000;
  const values = Array.from({ length: operationCount }, (_, index) => [
    String(start + BigInt(index)),
    JSON.stringify({ kind: "operation", operation: "command_execution", eventId: String(index) }),
  ]);
  const response = await fetch(endpoint.origin + "/loki/api/v1/push", {
    method: "POST",
    headers: { "X-Scope-OrgID": endpoint.tenant, "Content-Type": "application/json" },
    body: JSON.stringify({ streams: [{ stream: { plow_source: "t3_history" }, values }] }),
  });
  assert.equal(response.status, 204, await response.text());

  const range = { startNs: String(start), endNs: String(start + BigInt(operationCount)) };
  const batches = [];
  for await (const batch of readThreadTraceHours(range, endpoint)) batches.push(batch);
  assert.equal(batches.length, 1);
  assert.equal(batches[0].partial, false);
  assert.equal(batches[0].evidence.length, operationCount);
  assert(batches[0].evidence.every(({ record }, index) => record.eventId === String(index)));

  const previews = ["exec_command: cargo clippy", "exec_command: git status | cat",
    "exec_commands:\ncargo clippy\ngit status", "write_stdin (empty input)"];
  const codexStart = start + BigInt(operationCount);
  const codex = previews.map((toolInput, index) => [String(codexStart + BigInt(index)),
    JSON.stringify({ kind: "function_call", eventId: `codex-${index}`, toolName: "exec", toolInput })]);
  const codexResult = await fetch(endpoint.origin + "/loki/api/v1/push", {
    method: "POST",
    headers: { "X-Scope-OrgID": endpoint.tenant, "Content-Type": "application/json" },
    body: JSON.stringify({ streams: [{ stream: { plow_source: "codex_history" }, values: codex }] }),
  });
  assert.equal(codexResult.status, 204, await codexResult.text());
  const codexRange = { startNs: String(codexStart), endNs: String(codexStart + BigInt(codex.length)) };
  for await (const batch of readThreadTraceHours(codexRange, endpoint, { codexCommandSyntax: true })) {
    assert.equal(batch.partial, false);
    assert.deepEqual(batch.evidence.map(row => row.record.toolInput), previews);
    assert.deepEqual(batch.evidence.map(row => row.syntax?.nodes.filter(node => node.type === "command").map(node => node.text)),
      [["cargo clippy"], ["git status", "cat"], undefined, undefined]);
  }
});
