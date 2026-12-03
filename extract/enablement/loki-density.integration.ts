import assert from "node:assert/strict";
import { test } from "node:test";
import { createThreadTraceHourReader, readThreadTraceHours } from "../loki.ts";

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

test("Overlapping trace readers share complete hours and refresh late Loki receipts", {
  skip: !origin,
  timeout: 45_000,
}, async t => {
  const endpoint = { origin: origin!, tenant: "plow-extract-hour-cache" };
  const hourNs = 3_600_000_000_000n;
  const start = BigInt(Date.parse("2025-06-05T12:00:00Z")) * 1_000_000n;
  const end = start + hourNs;
  const window = { startNs: String(start), endNs: String(end) };
  const fetchLoki = globalThis.fetch;
  let queries = 0;
  let fail = false;
  t.mock.method(globalThis, "fetch", (url: URL, init: RequestInit) => {
    if (url.pathname === "/loki/api/v1/query_range") {
      queries++;
      if (fail) return Promise.resolve(new Response(null, { status: 503 }));
    }
    return fetchLoki(url, init);
  });
  async function push(tenant: string, ...values: string[][]) {
    const response = await fetchLoki(endpoint.origin + "/loki/api/v1/push", {
      method: "POST",
      headers: { "X-Scope-OrgID": tenant, "Content-Type": "application/json" },
      body: JSON.stringify({ streams: [{ stream: { plow_source: "codex_history" }, values }] }),
    });
    assert.equal(response.status, 204, await response.text());
  }
  const call = (id: string, at: bigint) => [String(at), JSON.stringify({
    kind: "function_call", eventId: id, toolName: "exec_command", toolInput: "cargo test | cat",
  })];
  await push(endpoint.tenant, call("first", start + 1n));
  let clock = 0;
  const read = createThreadTraceHourReader(() => clock);
  const [details, summary] = await Promise.all([
    Array.fromAsync(read(window, endpoint)),
    Array.fromAsync(read(window, endpoint, { codexCommandSyntax: true })),
  ]);
  assert.equal(queries, 5);
  assert.equal(details[0].partial, false);
  assert.equal(details[0].evidence[0].syntax, undefined);
  assert.equal(summary[0].evidence[0].syntax?.language, "bash");
  assert.deepEqual(summary[0].evidence[0].reference, details[0].evidence[0].reference);

  await push(endpoint.tenant, call("late", start + 2n), call("boundary", end));
  assert.deepEqual(await Array.fromAsync(read(window, endpoint)), details);
  const clipped = { startNs: String(start + 2n), endNs: String(end + 1n) };
  assert.deepEqual((await Array.fromAsync(read(clipped, endpoint))).flatMap(batch => batch.evidence.map(row => row.record.eventId)),
    ["late", "boundary"]);
  clock += 10 * 60_000;
  fail = true;
  await assert.rejects(Array.fromAsync(read(window, endpoint)), /HTTP 503/);
  fail = false;
  const reread = await Array.fromAsync(read(window, endpoint));
  assert.deepEqual(reread[0].evidence.map(row => row.record.eventId), ["first", "late"]);
  assert.equal(reread[0].partial, false);
  assert.deepEqual(await Array.fromAsync(createThreadTraceHourReader()(window, endpoint)), reread);

  const partialEndpoint = { ...endpoint, tenant: endpoint.tenant + "-partial" };
  await push(partialEndpoint.tenant, [String(start), "malformed fixture"]);
  const before = queries;
  for (let attempt = 0; attempt < 2; attempt++) {
    const [batch] = await Array.fromAsync(read(window, partialEndpoint));
    assert.equal(batch.partial, true);
    assert.equal(batch.t3Partial, false);
    assert.equal(batch.ciPartial, false);
    assert.deepEqual(batch.diagnostics, [{ source: "codex_calls", reason: "invalid_record",
      fromMs: Number(start / 1_000_000n), toMs: Number(end / 1_000_000n) }]);
  }
  assert.equal(queries - before, 10);
});
