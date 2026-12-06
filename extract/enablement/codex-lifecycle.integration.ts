import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { once } from "node:events";
import { closeSync, existsSync, mkdirSync, openSync, readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import WebSocket from "ws";
import { buildPolicies } from "../../platform/enablement/bend/compiler.ts";
import { readThreadObservations } from "../loki.ts";

const workdir = resolve(process.argv[2] ?? "");
const origin = process.env.PLOW_LOKI_ORIGIN;
assert(process.argv[2] && origin && new URL(origin).hostname === "127.0.0.1",
  "Pass the isolated Extract work directory and its loopback PLOW_LOKI_ORIGIN");
const root = join(workdir, "codex-lifecycle");
const home = join(root, "codex-state");
const spool = join(workdir, "spool");
const scope = "fixture-codex-native";
mkdirSync(root, { mode: 0o700 });
mkdirSync(home, { mode: 0o700 });
const [captureModule, metadataModule] = await buildPolicies(root, [
  [new URL("../harness/codex/source/lifecycle/receipt.bend", import.meta.url), "codex-lifecycle.mjs"],
  [new URL("../../transform/overview/lifecycle.bend", import.meta.url), "thread-metadata.mjs"],
]);
const socket = join(root, "app.sock");
const log = openSync(join(root, "codex.log"), "wx", 0o600);
const server = spawn("codex", ["app-server", "--listen", "unix://" + socket], {
  env: { PATH: process.env.PATH, CODEX_HOME: home }, cwd: root, stdio: ["ignore", log, log],
});
closeSync(log);
const stopped = once(server, "exit");

async function until<T>(read: () => T | Promise<T>, description: string, attempts = 100): Promise<NonNullable<T>> {
  for (let attempt = 0; attempt < attempts; attempt++) {
    const result = await read();
    if (result) return result;
    await delay(50);
  }
  throw Error("Missing " + description);
}

const first = Date.now();
let control: WebSocket | undefined;
try {
  await until(() => existsSync(socket), "fixture App Server socket");
  const client = control = new WebSocket("ws+unix:" + socket);
  await once(client, "open", { signal: AbortSignal.timeout(5_000) });
  let next = 0;
  const pending = new Map<number, (result: any) => void>();
  const notifications: any[] = [];
  client.on("message", raw => {
    const response = JSON.parse(raw.toString());
    const finish = pending.get(response.id);
    if (finish) {
      finish(response);
      pending.delete(response.id);
    } else notifications.push(response);
  });
  const call = (method: string, params: object) => new Promise<any>((done, reject) => {
    const id = ++next;
    const deadline = setTimeout(() => reject(Error("Fixture RPC timed out for " + method)), 10_000);
    pending.set(id, response => {
      clearTimeout(deadline);
      if (response.error) reject(Error("Fixture RPC failed for " + method));
      else done(response.result);
    });
    client.send(JSON.stringify({ id, method, params }));
  });
  const sample = () => execFileSync(process.execPath, ["extract/harness/codex/source/lifecycle/read.ts", "--once"], {
    timeout: 16_000, env: { ...process.env, PLOW_CAPTURE_SCOPE: scope, PLOW_CAPTURE_STATE: root,
      PLOW_CAPTURE_SPOOL: spool, PLOW_CODEX_APP_SERVER_SOCKET: socket, PLOW_CODEX_LIFECYCLE_MODULE: captureModule },
  });

  await call("initialize", { clientInfo: { name: "plow-lifecycle-fixture", version: "1" } });
  client.send(JSON.stringify({ method: "initialized" }));
  const { thread } = await call("thread/start", { cwd: root });
  const title = "Lifecycle fixture title";
  const secret = "token=synthetic-fixture-secret";
  await call("thread/name/set", { threadId: thread.id, name: title });
  sample();

  const action = call("thread/shellCommand", { threadId: thread.id, command: "sleep 4" });
  const notification = await until(() => notifications.find(row => row.method === "turn/started"), "native turn/start");
  sample();
  await action;
  await until(() => notifications.find(row => row.method === "turn/completed"), "native turn completion");
  await call("thread/name/set", { threadId: thread.id, name: secret });
  sample();
  await call("thread/name/set", { threadId: thread.id, name: title });
  sample();

  const threadKey = `codex:${scope}:${thread.id}`;
  const cut = Date.now();
  server.kill();
  await stopped;
  sample();
  const observations = join(spool, "codex-observations");
  const staged = readdirSync(observations).sort().map(file => readFileSync(join(observations, file), "utf8")).join("");
  assert(!staged.includes(secret) && !staged.includes("sleep 4") && !staged.includes(root));
  const end = Date.now();
  const bounds = { startNs: `${first}000000`, endNs: `${end + 1}000000` };
  const endpoint = { origin, tenant: "plow-fixture" };
  const evidence = await until(async () => {
    const result = await readThreadObservations(bounds, endpoint);
    const records = result.evidence.filter(({ record }) => record.scope === scope);
    return records.length === 9 ? records : undefined;
  }, "all nine observations in Loki", 400);
  const rows = evidence.map(({ record, reference }) => {
    assert.equal(reference.labels.plow_source, "codex_thread_observation");
    assert.equal(reference.timestampNs, `${record.observedMs}000000`);
    assert.match(reference.lineSha256, /^[0-9a-f]{64}$/);
    return record;
  }).sort((a, b) => Number(a.observedMs) - Number(b.observedMs));
  assert.deepEqual(rows.filter(row => row.kind === "codex_thread_observation_coverage").map(row => row.partial),
    [false, false, false, false, true]);
  const receipts = rows.filter(row => row.kind === "codex_thread_observation");
  assert.deepEqual(receipts.map(row => [row.threadKey, row.status, row.title]),
    [[threadKey, "idle", title], [threadKey, "running", title], [threadKey, "idle", ""], [threadKey, "idle", title]]);
  assert.equal(receipts[1].activeTurnId, notification.params.turn.id);
  assert(Number(receipts[1].turnObservedMs) >= Number(receipts[1].observedMs));
  assert(receipts.filter(row => row.status === "idle").every(row => !Object.hasOwn(row, "activeTurnId")));

  const publication = JSON.parse(execFileSync(process.execPath, ["transform/cli/main.ts"], {
    input: JSON.stringify({ mode: "transform-thread-metadata", cutoffMs: cut, evidence }), encoding: "utf8",
    env: { ...process.env, PLOW_THREAD_METADATA_MODULE: metadataModule },
  }));
  assert.deepEqual(publication.threads, [{ threadKey, title, observedAtMs: receipts.at(-1)?.observedMs }]);
  console.log("Verified native Codex lifecycle capture, privacy projection, Loki readback and idle title publication.");
} finally {
  control?.terminate();
  server.kill();
  await stopped;
}
