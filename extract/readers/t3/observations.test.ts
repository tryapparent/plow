import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtempSync, readdirSync, readFileSync, writeFileSync, rmSync } from "node:fs";
import { createServer } from "node:http";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { test } from "node:test";

test("the stock T3 shell poll preserves run identities and bounds simultaneous observations", async t => {
  const job = mkdtempSync(process.env.PLOW_TEST_DIRECTORY
    ? join(process.env.PLOW_TEST_DIRECTORY, "t3-observations-") : "/tmp/apparent-dev-plow-t3-observations-");
  const tokenFile = join(job, "token");
  writeFileSync(tokenFile, "synthetic-read\n", { mode: 0o600 });
  const updatedAt = "2025-06-03T12:00:00.000Z";
  const thread = {
    id: "thread-active", updatedAt, title: "Synthetic task-123",
    status: "completed", latestRunId: "run-displayed", activeRunId: "run-active", activityRunStatus: "running",
    latestRunRequestedAt: updatedAt, latestRunStartedAt: updatedAt, latestRunCompletedAt: updatedAt,
    activityRunStartedAt: "2025-06-03T12:00:02.000Z", blockedOnThreadWait: false,
    pendingRuntimeRequest: { kind: "user_input", createdAt: updatedAt, blocking: true, id: "FIXTURE_PRIVATE_REQUEST" },
  };
  const idle = Array.from({ length: 6_794 }, (_, i) => ({ id: "thread-idle-" + i, status: "idle", updatedAt }));
  const excess = Array.from({ length: 510 }, (_, i) => ({
    id: "thread-extra-" + i, status: "running", activeRunId: "run-extra-" + i, updatedAt,
  }));
  let heads = 0;
  let polls = 0;
  const server = createServer((request, response) => {
    assert.equal(request.headers.authorization, "Bearer synthetic-read");
    const pathname = new URL(request.url!, "http://127.0.0.1").pathname;
    if (pathname.endsWith("/shell")) {
      polls++;
      const actionable = [{
        id: "thread-recent", updatedAt: new Date().toISOString(), status: "interrupted", title: "Bearer FIXTURE_CREDENTIAL",
      }, thread, ...(polls === 2 ? excess : [])];
      response.end(JSON.stringify({ schemaVersion: 2, threads: polls === 3 ? idle : [...idle, ...actionable] }));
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
  assert.equal(heads, 8);
  await capture();
  assert.equal(heads, 16);
  await capture();
  assert.equal(heads, 24);
  assert.equal(polls, 3);

  const directory = join(job, "spool", "t3-observations");
  const chunks = readdirSync(directory).map(file => readFileSync(join(directory, file), "utf8"));
  assert.equal(chunks.length, 3);
  assert.doesNotMatch(chunks.join(""), /FIXTURE_CREDENTIAL|FIXTURE_PRIVATE_REQUEST/);
  const rows = chunks.flatMap(chunk => chunk.trim().split("\n").map(line => JSON.parse(line)));
  const active = rows.filter(row => row.threadKey === "fixture:thread-active").sort((a, b) => a.observedMs - b.observedMs);
  assert.equal(active.length, 2);
  assert.notEqual(active[0].eventId, active[1].eventId);
  assert(active[1].observedMs > active[0].observedMs);
  for (const row of active) {
    assert.equal(row.schemaVersion, 2);
    assert.equal(row.title, thread.title);
    assert.equal(row.status, "completed");
    assert.equal(row.sourceRevisionMs, Date.parse(updatedAt));
    assert.equal(row.timestampMs, row.observedMs);
    assert.equal(row.latestRunId, "run-displayed");
    assert.equal(row.activeRunId, "run-active");
    assert.equal(row.latestRunRequestedMs, row.sourceRevisionMs);
    assert.equal(row.latestRunStartedMs, row.sourceRevisionMs);
    assert.equal(row.latestRunCompletedMs, row.sourceRevisionMs);
    assert.equal(row.activityRunStatus, "running");
    assert.equal(row.activityRunStartedMs, Date.parse(thread.activityRunStartedAt));
    assert.equal(row.blockedOnThreadWait, false);
    assert.deepEqual(row.pendingRuntimeRequest, { kind: "user_input", createdMs: row.sourceRevisionMs, blocking: true });
    assert.equal("turnId" in row, false);
  }
  const recent = rows.filter(row => row.threadKey === "fixture:thread-recent");
  assert.equal(recent.length, 1);
  assert.equal(recent[0].title, null);
  assert.equal(recent[0].status, "interrupted");
  assert.equal(recent[0].pendingRuntimeRequest, null);
  assert.equal(recent[0].activeRunId, null);
  assert(!rows.some(row => row.threadId?.startsWith("thread-idle-")));
  const coverage = rows.filter(row => row.kind === "t3_thread_observation_coverage").sort((a, b) => a.observedMs - b.observedMs);
  assert.deepEqual(coverage.map(row => [row.scannedCount, row.candidateCount, row.emittedCount, row.partial]), [
    [6796, 2, 2, false], [7306, 512, 511, true], [6794, 0, 0, false],
  ]);
  assert.equal(rows.filter(row => row.observedMs === coverage[1].observedMs).length, 512);
});
