import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtempSync, readdirSync, readFileSync, writeFileSync, rmSync } from "node:fs";
import { createServer } from "node:http";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { test } from "node:test";

test("the live T3 shell poll publishes a fresh thread observation without refreshing unchanged history", async t => {
  const job = mkdtempSync(process.env.PLOW_TEST_DIRECTORY
    ? join(process.env.PLOW_TEST_DIRECTORY, "t3-observations-") : "/tmp/apparent-dev-plow-t3-observations-");
  const tokenFile = join(job, "token");
  writeFileSync(tokenFile, "synthetic-read\n", { mode: 0o600 });
  const updatedAt = "2025-06-03T12:00:00.000Z";
  const thread = {
    id: "thread-active", updatedAt, title: "Synthetic task-123",
    session: { threadId: "thread-active", status: "running", updatedAt },
    latestTurn: { turnId: "turn-one", state: "running", requestedAt: updatedAt, startedAt: updatedAt, completedAt: null },
    hasPendingApprovals: false, hasPendingUserInput: true, backgroundLiveness: "monitoring",
  };
  let heads = 0;
  let polls = 0;
  const server = createServer((request, response) => {
    assert.equal(request.headers.authorization, "Bearer synthetic-read");
    const pathname = new URL(request.url!, "http://127.0.0.1").pathname;
    if (pathname.endsWith("/shell")) {
      polls++;
      response.end(JSON.stringify({ threads: [thread, {
        id: "thread-partial", updatedAt, title: "Bearer FIXTURE_CREDENTIAL",
        session: { status: "starting", threadId: "wrong-thread" },
      }] }));
      return;
    }
    if (pathname.endsWith("/bounded")) {
      heads++;
      const id = decodeURIComponent(pathname.split("/").at(-2)!);
      response.end(JSON.stringify({ historyCursor: null, hasMoreHistory: false, snapshotSequence: 1,
        projection: { thread: { id }, providerThreads: [], turnItems: [], runs: [] } }));
      return;
    }
    response.writeHead(503).end();
  });
  t.after(() => { server.close(); rmSync(job, { recursive: true, force: true }); });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const address = server.address();
  assert(address && typeof address === "object");
  const env = {
    ...process.env, PLOW_T3_ORIGIN: "http://127.0.0.1:" + address.port, PLOW_T3_READ_TOKEN_FILE: tokenFile,
    PLOW_CAPTURE_SCOPE: "fixture", PLOW_CAPTURE_STATE: join(job, "state"), PLOW_CAPTURE_SPOOL: join(job, "spool"),
  };
  const argv = [join(dirname(fileURLToPath(import.meta.url)), "read.ts"), "--capture", "live", "--once"];
  const capture = async () => {
    const child = spawn(process.execPath, argv, { env, stdio: "inherit" });
    assert.deepEqual(await once(child, "exit"), [1, null]);
  };
  await capture();
  assert.equal(heads, 2);
  await capture();
  assert.equal(heads, 2);
  assert.equal(polls, 2);

  const directory = join(job, "spool", "t3-observations");
  const chunks = readdirSync(directory).map(file => readFileSync(join(directory, file), "utf8"));
  assert.equal(chunks.length, 2);
  assert.doesNotMatch(chunks.join(""), /FIXTURE_CREDENTIAL/);
  const rows = chunks.flatMap(chunk => chunk.trim().split("\n").map(line => JSON.parse(line)));
  const active = rows.filter(row => row.threadKey === "fixture:thread-active").sort((a, b) => a.observedMs - b.observedMs);
  assert.equal(active.length, 2);
  assert.notEqual(active[0].eventId, active[1].eventId);
  assert(active[1].observedMs > active[0].observedMs);
  for (const row of active) {
    assert.equal(row.schemaVersion, 1);
    assert.equal(row.title, thread.title);
    assert.equal(row.status, "running");
    assert.equal(row.sourceRevisionMs, Date.parse(updatedAt));
    assert.equal(row.sessionUpdatedMs, row.sourceRevisionMs);
    assert.equal(row.timestampMs, row.observedMs);
    assert.equal(row.turnId, "turn-one");
    assert.equal(row.turnStartedMs, row.sourceRevisionMs);
    assert.equal(row.turnCompletedMs, null);
    assert.equal(row.hasPendingApprovals, false);
    assert.equal(row.hasPendingUserInput, true);
    assert.equal(row.backgroundLiveness, "monitoring");
  }
  const partial = rows.filter(row => row.threadKey === "fixture:thread-partial");
  assert.equal(partial.length, 2);
  assert(partial.every(row => row.title === null && row.status === null && row.hasPendingApprovals === null));
});
