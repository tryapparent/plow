import assert from "node:assert/strict";
import { once } from "node:events";
import { mkdir, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import { join } from "node:path";
import { spawn } from "node:child_process";
import { test } from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { discover, read, referenceKey, validReference, type Reference } from "./loki.ts";
import { handoff } from "./handoff.ts";

const origin = process.env.PLOW_LOKI_ORIGIN;
const workdir = process.env.PLOW_LGTM_WORKDIR;
const provider = process.env.PLOW_T3_PROVIDER_LOGS;
const loki = { origin: origin ?? "", tenant: "plow-fixture" };
const base = BigInt(Date.parse("2025-06-03T12:00:00Z")) * 1_000_000n;
const window = { startNs: String(base), endNs: String(base + 10_000_000_000n) };

async function eventually<T>(operation: () => Promise<T>, ready: (result: T) => boolean): Promise<T> {
  for (let attempt = 0; attempt < 60; attempt++) {
    try {
      const result = await operation();
      if (ready(result)) return result;
    } catch (error) {
      if (attempt === 59) throw error;
    }
    await delay(500);
  }
  throw Error("Timed out waiting for the synthetic evidence");
}

function frame(method: string, item: object) {
  return "[2025-06-03T12:00:08.000Z] NTIVE: " + JSON.stringify({
    provider: "codex", kind: "protocol",
    event: { payload: { method, params: { threadId: "native-fixture-thread", turnId: "native-fixture-turn", item } } },
  });
}

async function stage(name: string, rows: string[]) {
  const root = join(workdir!, "spool", name);
  await mkdir(root, { recursive: true });
  await writeFile(join(root, "capture.jsonl"), rows.join("\n") + "\n");
}

async function push(tenant: string, source: string, values: string[][]) {
  const response = await fetch(origin + "/loki/api/v1/push", {
    method: "POST", headers: { "X-Scope-OrgID": tenant, "Content-Type": "application/json" },
    body: JSON.stringify({ streams: [{ stream: { plow_source: source }, values }] }),
  });
  assert.equal(response.status, 204, await response.text());
}

test("loopback Alloy capture, Loki readback, and resumable Restate admission", {
  skip: origin && workdir && provider ? false : "Run extract/enablement/verify.sh for the isolated Alloy/Loki proof",
  timeout: 120_000,
}, async t => {
  const admitted = new Map<string, Reference>();
  let attempts = 0;
  let unavailable = true;
  const server = createServer(async (request, response) => {
    if (request.method !== "POST" || request.url !== "/PlowEtl/source/send") {
      response.writeHead(404).end();
      return;
    }
    attempts++;
    const parts = [];
    for await (const part of request) parts.push(part);
    if (unavailable) {
      response.writeHead(503).end();
      return;
    }
    const ref = JSON.parse(Buffer.concat(parts).toString("utf8"));
    const key = request.headers["idempotency-key"];
    if (typeof key !== "string" || key !== referenceKey(ref) ||
        Object.keys(ref).sort().join(",") !== "labels,lineSha256,timestampNs,version") {
      response.writeHead(400).end();
      return;
    }
    admitted.set(key, ref);
    response.writeHead(202).end();
  });
  server.listen(0, "127.0.0.1");
  t.after(() => { server.close(); });
  await once(server, "listening");
  const address = server.address();
  assert(address && typeof address === "object");
  const restate = "http://127.0.0.1:" + address.port;
  const retained = await eventually(() => read(window, loki), result => result.evidence.length === 4);
  assert.equal(retained.partial, false);
  const retainedIds = new Set(retained.evidence.map(row => referenceKey(row.reference)));
  assert.deepEqual(new Set(retained.evidence.map(row => row.reference.labels.plow_source)), new Set(["codex_history", "t3"]));
  for (const { record, reference, metadata } of retained.evidence) {
    const time = record.timestampMs ?? (record.run as { completedMs: number }).completedMs;
    assert.equal(reference.timestampNs, String(BigInt(time as number) * 1_000_000n));
    assert(BigInt(String(metadata.observed_timestamp)) > BigInt(reference.timestampNs));
    assert(!JSON.stringify(record).includes("PRIVATE_FIXTURE"));
  }
  assert.deepEqual(await handoff({ ...window, endNs: String(base + 1n) }, loki, restate),
    { submitted: 0, failures: 0, partial: false });
  assert.equal(attempts, 0);
  assert.deepEqual(await handoff(window, loki, restate), { submitted: 0, failures: 4, partial: false });

  const command = "echo 😀; printf x | cat";
  const item = { type: "commandExecution", id: "native-fixture-item", startedAtMs: Number(base / 1_000_000n) + 7_000,
    command, aggregatedOutput: "SYNTHETIC_OUTPUT", commandActions: [{ type: "read", path: "fixture.txt" }] };
  await writeFile(join(provider!, "events.fixture.log"), [
    frame("item/started", item), frame("item/completed", { ...item, command: "echo '", completedAtMs: null }),
    "[2025-06-03T12:00:09.000Z] NTIVE: {bad",
  ].join("\n") + "\n");
  await stage("github", [
    JSON.stringify({ kind: "github_workflow", repository: "fixture/repo", eventId: "fixture-gh", timestampMs: null }).padEnd(140),
    "CORRUPT LINE",
  ]);
  const githubWindow = { startNs: String(BigInt(Date.now() - 60_000) * 1_000_000n),
    endNs: String(BigInt(Date.now() + 600_000) * 1_000_000n) };

  const native = await eventually(() => read(window, loki), result => result.evidence.length === 6);
  assert.equal(native.partial, false);
  const actions = native.evidence.filter(row => row.reference.labels.plow_source === "t3_file_actions");
  const start = actions.find(row => row.record.method === "item/started")!;
  const end = actions.find(row => row.record.method === "item/completed")!;
  assert.equal(start.reference.timestampNs, String(base + 7_000_000_000n));
  assert.equal(end.reference.timestampNs, String(base + 8_000_000_000n));
  assert.equal((end.record.item as typeof item & { completedAtMs: null }).completedAtMs, null);
  assert.equal(end.record.observedMs, Number(base / 1_000_000n) + 8_000);
  assert.equal(start.record.threadId, "native-fixture-thread");
  assert.equal(start.record.turnId, "native-fixture-turn");
  assert.equal((start.record.item as typeof item).id, item.id);
  assert.deepEqual((start.record.item as typeof item).commandActions, item.commandActions);
  assert(!JSON.stringify(start.record).includes("SYNTHETIC_OUTPUT"));
  assert.equal(start.syntax?.hasError, false);
  assert.equal(end.syntax?.hasError, true);
  assert(start.syntax?.nodes.some(node => node.type === "|" && node.named === false));
  assert(start.syntax?.nodes.every((node, index) => node.parent < index &&
    (node.text === undefined || command.slice(node.startIndex, node.endIndex) === node.text)));
  const github = await eventually(async () => (await read(githubWindow, loki)).evidence
    .filter(row => row.reference.labels.plow_source === "github_history"), rows => rows.length === 1);
  assert.equal(github[0].record.timestampMs, null);

  const observationTime = Math.max(Date.now(), Number(BigInt(github[0].reference.timestampNs) / 1_000_000n) + 1);
  const observation = {
    kind: "t3_thread_observation", schemaVersion: 1, eventId: "fixture-shell-observation", threadKey: "fixture:thread-live",
    status: "running", timestampMs: observationTime, observedMs: observationTime,
  };
  await stage("t3-observations", [
    JSON.stringify({ ...observation, eventId: "fixture-old-observation", timestampMs: observationTime - 1_000,
      observedMs: observationTime - 1_000 }).padEnd(140),
    JSON.stringify(observation).padEnd(140),
  ]);
  const options = { ...githubWindow, includeThreadObservations: true };
  const overview = await eventually(() => read(options, loki),
    result => result.evidence.filter(row => row.reference.labels.plow_source === "t3_thread_observation").length === 2);
  const snapshot = overview.evidence.find(row => row.record.eventId === "fixture-shell-observation")!;
  assert.equal(snapshot.reference.timestampNs, String(BigInt(observationTime) * 1_000_000n));
  const splitOptions = { ...options, threadObservationStartNs: snapshot.reference.timestampNs };
  const split = await read(splitOptions, loki);
  assert.equal(split.partial, false);
  assert(split.evidence.some(row => row.record.eventId === "fixture-gh"));
  assert.deepEqual(split.evidence.filter(row => row.reference.labels.plow_source === "t3_thread_observation"), [snapshot]);
  await assert.rejects(read({ ...splitOptions, includeThreadObservations: false }, loki), /requires includeThreadObservations/);
  await assert.rejects(read({ ...splitOptions, threadObservationStartNs: options.endNs }, loki), /nonempty Loki window/);
  const ordinary = await read(githubWindow, loki);
  assert(!ordinary.evidence.some(row => row.reference.labels.plow_source === "t3_thread_observation"));
  assert(!(await discover(githubWindow, loki)).references.some(reference => reference.labels.plow_source === "t3_thread_observation"));
  assert(!validReference(snapshot.reference));
  assert(validReference(snapshot.reference, true));
  const olderObservation = overview.evidence.find(row => row.record.eventId === "fixture-old-observation")!;
  const exactObservation = await read({ ...splitOptions, reference: olderObservation.reference }, loki);
  assert(exactObservation.referenceFound);
  assert(exactObservation.evidence.some(row => row.record.eventId === olderObservation.record.eventId));

  const rows = retained.evidence.filter(row => row.record.kind === "function_call")
    .map(row => JSON.stringify(row.record));
  const prefix = '{"chunkId":"' + "a".repeat(64) + '",';
  const replay = [prefix + " ".repeat(1024) + rows[0].slice(1), ...rows.slice(1)];
  await stage("codex", [...replay, JSON.stringify({
    kind: "function_call_output", eventId: "replayed-late", timestampMs: Number(base / 1_000_000n) + 500,
    sessionId: "fixture-session", callId: "fixture-added",
  })]);
  const replayed = await eventually(() => discover(window, loki), result => result.references.length >= 7);
  assert.equal(replayed.partial, false);
  assert.equal(replayed.references.length, 7);
  assert(replayed.references.filter(ref => retainedIds.has(referenceKey(ref))).length === retainedIds.size);

  unavailable = false;
  assert.deepEqual(await handoff(window, loki, restate), { submitted: 7, failures: 0, partial: false });
  const admittedOnce = attempts;
  const cli = spawn(process.execPath, ["extract/handoff.ts", window.startNs, window.endNs], {
    env: { ...process.env, PLOW_LOKI_TENANT: loki.tenant, PLOW_RESTATE_INGRESS: restate },
    stdio: "ignore",
  });
  assert.deepEqual(await once(cli, "exit"), [0, null]);
  assert.equal(attempts, admittedOnce + 7);
  assert.equal(admitted.size, 7);
  const exact = await read({ startNs: window.startNs, endNs: String(base + 1n), reference: start.reference }, loki);
  assert(exact.referenceFound);
  assert.equal(exact.evidence[0].record.threadId, start.record.threadId);
  const extraField = { ...start.reference, body: "synthetic unexpected field" };
  await assert.rejects(read({ ...window, reference: extraField }, loki), /Invalid Loki source reference/);
});

test("real Loki pagination preserves boundaries and exposes undecodable and saturated rows", {
  skip: origin ? false : "Run extract/enablement/verify.sh for the isolated Alloy/Loki proof",
  timeout: 120_000,
}, async () => {
  const tenant = "plow-extract-wire";
  const endpoint = { origin: origin!, tenant };
  const row = (offset: number, id: string) => [String(base + BigInt(offset)), JSON.stringify({ eventId: id })];
  await push(tenant, "codex_history", [
    [String(base), "{broken"],
    [String(base + 1n), "[]"],
    ...Array.from({ length: 139 }, (_, index) => row(index + 2, "event-" + index)),
    row(129, "same-clock"),
    row(150, "excluded-end"),
  ]);
  const range = { startNs: String(base), endNs: String(base + 150n) };
  const locators = await eventually(() => discover(range, endpoint), result => result.references.length === 142);
  assert.equal(locators.partial, false);
  const result = await read(range, endpoint);
  assert.equal(result.partial, true);
  assert.equal(result.evidence.length, 140);
  assert(result.evidence.some(row => row.record.eventId === "same-clock"));
  assert(!result.evidence.some(row => row.record.eventId === "excluded-end"));
  const invalid = await read({ ...range, reference: locators.references.find(ref => ref.timestampNs === String(base)) }, endpoint);
  assert.equal(invalid.referenceFound, true);
  const partialOrdinary = await read({ ...range, includeThreadObservations: true,
    threadObservationStartNs: String(base + 10n) }, endpoint);
  assert.equal(partialOrdinary.partial, true);

  await push(tenant, "t3_history", Array.from({ length: 130 }, (_, index) => row(290, "recoverable-" + index))
    .concat([row(291, "after-dense")]));
  const recoverable = { startNs: String(base + 290n), endNs: String(base + 292n) };
  const complete = await eventually(() => read(recoverable, endpoint), result => result.evidence.length === 131);
  assert.equal(complete.partial, false);

  await push(tenant, "t3_history", Array.from({ length: 1026 }, (_, index) => row(300, "colliding-" + index))
    .concat([row(301, "after-collision")]));
  const dense = { startNs: String(base + 300n), endNs: String(base + 302n) };
  const partial = await eventually(() => read(dense, endpoint), result => result.partial);
  assert(partial.evidence.some(row => row.record.eventId === "after-collision"));

  await push(tenant, "t3_thread_observation", Array.from({ length: 1026 }, (_, index) => row(290, "observation-" + index))
    .concat([row(291, "after-observation-collision")]));
  const splitRange = { ...recoverable, includeThreadObservations: true, threadObservationStartNs: recoverable.startNs };
  const partialObservations = await eventually(() => read(splitRange, endpoint),
    result => result.evidence.some(row => row.record.eventId === "after-observation-collision"));
  assert.equal(partialObservations.partial, true);
  assert(partialObservations.evidence.some(row => row.record.eventId === "after-dense"));

  const stockWindow = { startNs: String(base + 410n), endNs: String(base + 412n) };
  await push(tenant, "t3_thread_observation", [
    ...Array.from({ length: 511 }, (_, index) => row(410, "stock-thread-" + index)),
    [String(base + 410n), JSON.stringify({ kind: "t3_thread_observation_coverage", schemaVersion: 2,
      observedMs: Number(base / 1_000_000n), scannedCount: 6794, candidateCount: 512, emittedCount: 511, partial: true })],
    row(411, "next-stock-poll"),
  ]);
  const stock = await eventually(() => read({ ...stockWindow, includeThreadObservations: true,
    threadObservationStartNs: stockWindow.startNs }, endpoint), result => result.evidence.length === 513);
  assert.equal(stock.partial, true);
  assert(stock.evidence.some(row => row.record.eventId === "next-stock-poll"));
});
