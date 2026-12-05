import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { spawn } from "node:child_process";
import { mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { buildPolicies } from "../../../platform/enablement/bend/compiler.ts";

test("T3 reconciles cancelled runs omitted from bounded activity", async () => {
  const scratch = mkdtempSync("/tmp/apparent-dev-plow-t3-revisions-");
  const token = join(scratch, "token");
  writeFileSync(token, "fixture-read\n", { mode: 0o600 });
  const requested = Date.now() - 10_000;
  const iso = (at: number) => new Date(at).toISOString();
  const thread = { id: "thread-fixture", updatedAt: iso(requested) };
  const queued = { id: "queued-fixture", threadId: thread.id, status: "queued", requestedAt: iso(requested) };
  const next = { ...queued, id: "next-fixture", requestedAt: iso(requested + 1000), status: "running",
    startedAt: iso(requested + 1000) };
  const cancelledAt = requested + 500;
  const cancelled = { ...queued, status: "cancelled", completedAt: iso(cancelledAt) };
  const missed = { ...cancelled, id: "missed-fixture", requestedAt: iso(requested - 1000) };
  let retained = false;
  let unavailable = false;
  let fullReads = 0;
  const server = createServer((request, response) => {
    assert.equal(request.headers.authorization, "Bearer fixture-read");
    const url = new URL(request.url!, "http://127.0.0.1");
    const reply = (value: unknown) => response.end(JSON.stringify(value));
    if (url.pathname.endsWith("/websocket-ticket")) return reply({ ticket: "fixture-ticket" });
    if (url.pathname.endsWith("/shell")) return reply({ threads: [thread] });
    if (url.pathname.endsWith("/history")) {
      return reply({ hasMoreHistory: false, nextCursor: null, snapshotSequence: 1, items: [] });
    }
    if (url.pathname.endsWith("/bounded")) {
      return reply({ hasMoreHistory: retained, historyCursor: retained ? "fixture-history" : null, snapshotSequence: 1,
        projection: { thread, providerThreads: [], turnItems: [], runs: retained ? [next] : [queued] } });
    }
    assert.equal(url.pathname, "/api/orchestration/threads/" + thread.id);
    fullReads++;
    if (unavailable) return response.writeHead(503).end();
    return reply({ projection: { thread, providerThreads: [], runs: [cancelled, missed, next] } });
  });
  server.on("upgrade", (request, socket) => {
    const accept = createHash("sha1").update(request.headers["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest("base64");
    socket.write("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + accept + "\r\n\r\n");
    socket.once("data", () => {
      const body = Buffer.from(JSON.stringify({ _tag: "Exit", requestId: "1",
        exit: { _tag: "Success", value: { threads: [] } } }));
      socket.write(Buffer.concat([Buffer.from([0x81, body.length]), body]));
      socket.once("data", () => socket.end());
    });
  });
  try {
    await new Promise<void>(resolve => server.listen(0, "127.0.0.1", resolve));
    const address = server.address();
    assert.ok(address && typeof address !== "string");
    const [captureModule, commandModule, inspectionModule] = await buildPolicies(scratch, [
      [new URL("../capture.bend", import.meta.url), "capture.mjs"],
      [new URL("../../harness/codex/receipt.bend", import.meta.url), "codex.mjs"],
      [new URL("../../harness/codex/inspection.bend", import.meta.url), "inspection.mjs"],
    ]);
    const spool = join(scratch, "spool");
    const env = { ...process.env, PLOW_T3_ORIGIN: "http://127.0.0.1:" + address.port,
      PLOW_CAPTURE_MODULE: captureModule, PLOW_CODEX_MODULE: commandModule, PLOW_INSPECTION_MODULE: inspectionModule,
      PLOW_T3_READ_TOKEN_FILE: token, PLOW_CAPTURE_SCOPE: "fixture", PLOW_CAPTURE_STATE: join(scratch, "state"),
      PLOW_CAPTURE_SPOOL: spool };
    const capture = (lane: string) => new Promise<number | null>((resolve, reject) => {
      const child = spawn(process.execPath, [fileURLToPath(new URL("./read.ts", import.meta.url)),
        "--capture", lane, "--once"], { env, stdio: "inherit" });
      child.on("error", reject);
      child.on("close", resolve);
    });
    const rows = () => readdirSync(join(spool, "t3")).flatMap(file =>
      readFileSync(join(spool, "t3", file), "utf8").trim().split("\n").map(line => JSON.parse(line)));
    assert.equal(await capture("live"), 0);
    retained = unavailable = true;
    thread.updatedAt = iso(requested + 1000);
    assert.equal(await capture("live"), 1);
    assert.ok(rows().some(row => row.run?.id === next.id && row.run.status === "running"));
    unavailable = false;
    assert.equal(await capture("live"), 0);
    const revisions = rows().filter(row => row.run?.id === queued.id).sort((a, b) => a.revisionMs - b.revisionMs);
    assert.deepEqual(revisions.map(row => row.run.status), ["queued", "cancelled"]);
    assert.equal(revisions[1].eventId, revisions[0].eventId);
    assert.ok(revisions[1].revisionMs > revisions[0].revisionMs);
    assert.equal(revisions[1].run.startedMs, null);
    assert.equal(revisions[1].run.completedMs, cancelledAt);
    assert.equal(await capture("backfill"), 0);
    assert.equal(await capture("backfill"), 0);
    assert.equal(await capture("live"), 0);
    assert.equal(fullReads, 3);
    assert.equal(rows().filter(row => row.run?.id === missed.id && row.run.status === "cancelled").length, 1);
    assert.equal(rows().filter(row => row.run?.id === queued.id && row.run.status === "cancelled").length, 1);
  } finally {
    server.close();
    rmSync(scratch, { recursive: true, force: true });
  }
});
