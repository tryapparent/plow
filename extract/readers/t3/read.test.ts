import { assertWatchResults, watchMessages } from "../../enablement/fixtures/pr-watch.ts";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { spawn } from "node:child_process";
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { assertTriggers, triggerItems } from "./enablement/trigger-fixture.ts";
import { buildPolicies } from "../../../platform/enablement/bend/compiler.ts";

test("T3 live head and durable opaque backfill advance independently", async () => {
  const scratch = mkdtempSync("/tmp/apparent-dev-plow-t3-cursors-");
  const token = join(scratch, "token");
  const state = join(scratch, "state");
  const spool = join(scratch, "spool");
  writeFileSync(token, "fixture-read\n", { mode: 0o600 });
  const now = new Date(Date.now() - 10_000).toISOString();
  const old = "2025-06-03T12:00:00.000Z";
  const cursor = "+opaque/fixture=";
  const nativeSession = "11111111-1111-1111-1111-111111111111";
  const nativeTurn = "22222222-2222-2222-2222-222222222222";
  let unavailable = false;
  let discovered = false;
  let completed = false;
  let activeItemEnd = old;
  let pageReads = 0;
  const fullReads: string[] = [];
  const later = "+next/";
  const variants = ["cap", "unavailable", "foreign", "known", "legacy"];
  let moreFixtures = false;
  const wrapped = "/bin/bash -lc 'git status --short'";
  let activeItemInput = wrapped;
  const inspection = `/bin/bash -lc "rg -n 'alpha|beta' extract/readers/project.bend extract/readers/fixture.ts; nl -ba extract/alloy/config.txt | sed -n '238,270p'; rg -n 'gamma|delta' platform/runtime --glob '*.ts'"`;
  const item = (thread: string, run: string, owner = thread, visibility = "local") => ({
    sourceThreadId: owner, visibility, item: { id: thread + "-" + run, threadId: thread, runId: run, type: "command_execution",
      input: inspection, nativeItemRef: { driver: "codex", strength: "strong" }, startedAt: old, completedAt: old, updatedAt: old },
  });
  const historical = (threadId: string, id: string, completedAt: string | null = now) => ({
    threadId, id, providerThreadId: "provider-ref", startedAt: old, completedAt, status: "completed",
    updatedAt: now, prompt: "private fallback prompt",
  });
  const active = [{ id: "thread-active", updatedAt: now }];
  const archived = { id: "thread-archived", updatedAt: old };
  const server = createServer((request, response) => {
    assert.equal(request.headers.authorization, "Bearer fixture-read");
    const url = new URL(request.url!, "http://127.0.0.1");
    const reply = (value: unknown) => response.end(JSON.stringify(value));
    if (url.pathname.endsWith("/websocket-ticket")) return reply({ ticket: "fixture-ticket" });
    if (url.pathname.endsWith("/shell")) return reply({ threads: discovered ? [...active, { id: "thread-new", updatedAt: active[0].updatedAt }] : active });
    if (!url.pathname.endsWith("/bounded") && !url.pathname.endsWith("/history")) {
      const id = url.pathname.split("/").at(-1)!;
      fullReads.push(id);
      assert.equal(request.method, "GET");
      assert.equal(request.headers["x-t3-orchestration-protocol"], "2");
      assert.equal(url.search, "");
      if (id === "thread-cap") return reply({ padding: "x".repeat(8 << 20) });
      if (id === "thread-unavailable") { response.writeHead(503); return response.end(); }
      return reply({ projection: { thread: { id: id === "thread-foreign" ? "other" : id },
        providerThreads: [{ id: "provider-ref", appThreadId: id, driver: "codex",
          nativeThreadRef: { driver: "codex", strength: "strong", nativeId: nativeSession } }],
        runs: [historical(id, "recovered"), historical(id, "partial", null), historical(id, "unreferenced"),
          historical("other", "wrong-owner"), historical(id, "duplicate"), historical("other", "duplicate")],
      } });
    }
    const id = url.pathname.split("/").at(-2)!;
    if (url.pathname.endsWith("/history")) {
      const marker = url.searchParams.get("cursor");
      assert.ok(marker === cursor || marker === later);
      assert.equal(url.searchParams.get("view"), "activity");
      pageReads++;
      if (unavailable) { response.writeHead(503); return response.end(); }
      const more = id === archived.id && marker === cursor;
      const items = id === "thread-known"
        ? [item(id, id + "-run"), item(id, "inherited", id, "inherited"), item(id, "nonlocal", "other")]
        : more ? [item(id, "recovered")] : [item(id, "partial"), item(id, "wrong-owner"), item(id, "duplicate")];
      return reply({ hasMoreHistory: more, nextCursor: more ? later : null, snapshotSequence: 1, items });
    }
    const more = id === "thread-archived" || variants.some(name => id === "thread-" + name);
    const start = more ? old : now;
    const end = completed && !more ? new Date(Date.parse(now) + 1000).toISOString() : null;
    return reply({ hasMoreHistory: more, historyCursor: more ? cursor : null, snapshotSequence: 1,
      projection: { thread: { id, createdAt: start, updatedAt: end ?? start, title: "private fixture title",
        pullRequests: id === "thread-new" ? [
          { host: "github.com", repository: "Fixture/Repo", number: 12, source: "created" },
          { host: "github.com", repository: "Fixture/Repo", number: 13, source: "manual" },
        ] : [] },
        providerThreads: more ? [] : [{ id: "provider-ref", appThreadId: id, driver: "codex",
          nativeThreadRef: { driver: "codex", strength: "strong", nativeId: nativeSession } }],
        messages: id === "thread-active" ? watchMessages(id, start, old) : [],
        turnItems: id === "thread-active" ? [
          { ...item(id, id + "-run").item, completedAt: activeItemEnd, input: activeItemInput },
          ...triggerItems(id, now),
        ] : [],
        attempts: [{ id: "attempt", runId: id + "-run", providerThreadId: "provider-ref",
          nativeThreadId: nativeSession, rootNodeId: "root", providerTurnId: null },
          ...(id === "thread-new" ? [{ id: "previous-attempt", runId: id + "-run" }] : [])],
        providerTurns: [{ id: "turn", runAttemptId: "attempt", providerThreadId: "provider-ref", nodeId: "root",
          nativeTurnRef: { nativeId: nativeTurn, driver: "codex", strength: "strong" },
          payload: "private turn payload" }],
        runs: [{ id: id + "-run", threadId: id, providerThreadId: "provider-ref",
          userMessageId: "message:pr-watch:fixture", activeAttemptId: "attempt", requestedAt: start, startedAt: start, completedAt: end, status: end ? "completed" : "running" }] } });
  });
  server.on("upgrade", (request, socket) => {
    const accept = createHash("sha1").update(request.headers["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest("base64");
    socket.write("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + accept + "\r\n\r\n");
    socket.once("data", () => {
      const payload = Buffer.from(JSON.stringify({ _tag: "Exit", requestId: "1",
        exit: { _tag: "Success", value: { threads: [archived, ...(moreFixtures ? variants.map(name => ({ ...archived, id: "thread-" + name })) : [])] } } }));
      const header = Buffer.alloc(4);
      header[0] = 0x81;
      header[1] = 126;
      header.writeUInt16BE(payload.length, 2);
      socket.write(Buffer.concat([header, payload]));
      socket.once("data", () => socket.end());
    });
  });
  try {
    await new Promise<void>(resolve => server.listen(0, "127.0.0.1", resolve));
    const address = server.address();
    assert.ok(address && typeof address === "object");
    const [captureModule, commandModule, inspectionModule] = await buildPolicies(scratch, [
      [new URL("../capture.bend", import.meta.url), "capture.mjs"],
      [new URL("../../harness/codex/receipt.bend", import.meta.url), "codex.mjs"],
      [new URL("../../harness/codex/inspection.bend", import.meta.url), "inspection.mjs"],
    ]);
    const env = { ...process.env, PLOW_T3_ORIGIN: "http://127.0.0.1:" + address.port,
      PLOW_CAPTURE_MODULE: captureModule, PLOW_CODEX_MODULE: commandModule, PLOW_INSPECTION_MODULE: inspectionModule,
      PLOW_T3_READ_TOKEN_FILE: token, PLOW_CAPTURE_SCOPE: "fixture", PLOW_CAPTURE_STATE: state, PLOW_CAPTURE_SPOOL: spool };
    const capture = (lane: string) => new Promise<number | null>((resolve, reject) => {
      const child = spawn(process.execPath, [fileURLToPath(new URL("./read.ts", import.meta.url)), "--capture", lane, "--once"], { env, stdio: "inherit" });
      child.on("error", reject);
      child.on("close", resolve);
    });
    const checkpoint = join(state, "t3-fixture-backfill.json");
    const progress = () => JSON.parse(readFileSync(checkpoint, "utf8"));
    const marks = () => progress().marks;
    mkdirSync(spool, { recursive: true });
    writeFileSync(join(spool, "t3"), "");
    assert.equal(await capture("backfill"), 1);
    assert.equal(marks()["thread-archived"].cursor, "");
    rmSync(join(spool, "t3"));
    assert.equal(await capture("backfill"), 0);
    assert.equal(marks()["thread-archived"].cursor, cursor);
    const report = readdirSync(join(spool, "health")).map(file =>
      JSON.parse(readFileSync(join(spool, "health", file), "utf8"))).find(row => row.status === "working");
    assert.ok(report);
    assert.equal(report.status, "working");
    assert.equal(report.lastSuccessMs, report.observedMs);
    assert.equal(report.scanProgress, "50.0%");
    unavailable = true;
    assert.equal(await capture("backfill"), 1);
    assert.equal(marks()["thread-archived"].cursor, cursor);
    discovered = true;
    assert.equal(await capture("live"), 0);
    assert.equal(pageReads, 1);
    unavailable = false;
    assert.equal(await capture("backfill"), 0);
    assert.equal(marks()["thread-archived"].cursor, later);
    assert.deepEqual(marks()["thread-archived"].missingRuns, ["recovered"]);
    assert.deepEqual(fullReads, []);
    const beforeLastPage = progress();
    assert.equal(await capture("backfill"), 0);
    assert.equal(marks()["thread-archived"].cursor, "");
    assert.deepEqual(fullReads, [archived.id]);
    assert.equal(pageReads, 3);
    writeFileSync(checkpoint, JSON.stringify(beforeLastPage));
    assert.equal(await capture("backfill"), 0);
    assert.deepEqual(fullReads, [archived.id, archived.id]);
    completed = true;
    active[0].updatedAt = new Date(Date.parse(now) + 1000).toISOString();
    assert.equal(await capture("live"), 0);
    moreFixtures = true;
    assert.equal(await capture("backfill"), 0);
    const legacy = progress();
    delete legacy.marks["thread-legacy"].headRuns;
    delete legacy.marks["thread-legacy"].missingRuns;
    writeFileSync(checkpoint, JSON.stringify(legacy));
    assert.equal(await capture("backfill"), 0);
    for (const name of variants) {
      const mark = marks()["thread-" + name];
      assert.equal(mark.cursor, "");
      assert.equal(mark.uncertain, true);
    }
    assert.equal(await capture("backfill"), 0);
    assert.deepEqual(fullReads.slice().sort(), [archived.id, archived.id, "thread-cap", "thread-foreign", "thread-legacy", "thread-unavailable"]);
    const heartbeats = readdirSync(join(spool, "health")).map(file => readFileSync(join(spool, "health", file), "utf8"));
    assert.ok(heartbeats.some(line => JSON.parse(line).gapCode === "incomplete_projection"));
    assert.doesNotMatch(readFileSync(checkpoint, "utf8"), /private fallback prompt|missingRuns|padding/);
    const chunks = readdirSync(join(spool, "t3")).map(file => readFileSync(join(spool, "t3", file)));
    const revisions = chunks.filter(chunk => chunk.includes('"id":"thread-active-run"'));
    assert.equal(revisions.length, 2);
    assert.notDeepEqual(revisions[0].subarray(0, 128), revisions[1].subarray(0, 128));
    assert.ok(revisions.some(chunk => chunk.includes('"completedMs":' + Date.parse(active[0].updatedAt))));
    const output = chunks.join("");
    assert.match(output, /thread-new-run/);
    assert.match(output, /thread-archived-run/);
    assert.match(output, /"sessionId":""/);
    assert.ok(output.includes('"sessionId":"' + nativeSession + '"'));
    const rows = output.trim().split("\n").map(line => JSON.parse(line));
    assertTriggers(rows, now);
    assertWatchResults(rows, now, old);
    const links = rows.filter(row => row.kind === "t3_pr_link");
    assert.ok(links.some(row => row.threadId === "fixture:thread-new" && row.repository === "fixture/repo" &&
      row.prNumber === "12" && row.threadCreatedMs === Date.parse(now)));
    assert.ok(links.every(row => row.prNumber !== "13"));
    assert.doesNotMatch(output, /private trigger input/);
    const runs = rows.filter(row => row.kind === "t3_activity_run");
    const traceLinks = new Set(runs.filter(row => row.run.codexTurnId).map(row => row.run.id + ":" + row.run.codexTurnId));
    assert.deepEqual([...traceLinks], ["thread-active-run:" + nativeTurn]);
    const recovered = runs.filter(row => row.run.id === "recovered");
    assert.equal(recovered.length, 1);
    const [repaired] = recovered;
    for (const name of ["cap", "unavailable"]) assert.ok(output.includes('"eventId":"fixture:thread-' + name + '-partial"'));
    assert.deepEqual(repaired?.run, { id: "recovered", threadId: archived.id, sessionId: nativeSession,
      status: "completed", requestedMs: null, startedMs: Date.parse(old), completedMs: Date.parse(now), codexTurnId: "" });
    assert.equal(repaired.eventId, "fixture:recovered");
    assert.equal(repaired.threadKey, "fixture:" + archived.id);
    assert.equal(repaired.revisionMs, Date.parse(now));
    const partial = runs.filter(row => row.run.id === "partial");
    assert.deepEqual(partial.map(row => row.run.threadId).sort(), [archived.id, "thread-legacy"]);
    assert.ok(partial.every(row => row.run.completedMs === null));
    assert.doesNotMatch(output, /private fixture title|private turn payload|fixture-read|opaque|private fallback prompt|unreferenced/);
    assert.ok(runs.every(row => !["wrong-owner", "duplicate"].includes(row.run.id)));
    const activeOperations = () => readdirSync(join(spool, "t3")).flatMap(file =>
      readFileSync(join(spool, "t3", file), "utf8").trim().split("\n").map(line => JSON.parse(line)))
      .filter(row => row.kind === "operation" && row.eventId === "fixture:thread-active-thread-active-run");
    assert.equal(activeOperations().length, 1);
    assert.equal(activeOperations()[0].toolInput, wrapped);
    activeItemInput = inspection;
    activeItemEnd = new Date(Date.parse(old) + 1000).toISOString();
    active[0].updatedAt = new Date(Date.parse(now) + 2000).toISOString();
    assert.equal(await capture("live"), 0);
    const operations = activeOperations();
    assert.equal(operations.length, 2);
    assert.ok(operations.every(row => /^[a-f0-9]{64}$/.test(row.commandMatch)));
    assert.deepEqual(new Set(operations.map(row => row.toolInput)), new Set([wrapped, inspection]));
    assert.equal(operations[0].revisionMs, operations[1].revisionMs);
    assert.notEqual(operations[0].completedMs, operations[1].completedMs);
  } finally {
    server.close();
    rmSync(scratch, { recursive: true, force: true });
  }
});
