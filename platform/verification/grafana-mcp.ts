import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { setTimeout as delay } from "node:timers/promises";

const [queryFile, directFile, resultFile, comparison, ...composeArgs] = process.argv.slice(2);
const service = process.env.PLOW_MCP_COMPOSE_SERVICE ?? "grafana-mcp";
const dashboardUid = process.env.PLOW_MCP_VERIFY_DASHBOARD_UID ?? "plow-run-breakdown";
if (process.env.PLOW_FILE_READS_GRAFANA) {
  await verifyFileReads(process.env.PLOW_FILE_READS_GRAFANA, process.env.PLOW_FILE_READS_LOKI ?? "");
}
const child = spawn("docker", ["compose", ...composeArgs,
  "run", "--rm", "--no-deps", "-T", service,
], {
  stdio: ["pipe", "pipe", "inherit"],
});

async function verifyFileReads(grafana: string, loki: string) {
  const directory = process.env.PLOW_LGTM_WORKDIR!;
  const password = readFileSync(join(directory, "grafana-password"), "utf8").trim();
  const authorization = "Basic " + Buffer.from("admin:" + password).toString("base64");
  const activity = JSON.parse(readFileSync(join(directory, "activity-dashboard.json"), "utf8"));
  const targets = activity.dashboard.panels.flatMap((panel: { targets?: { view?: string }[] }) => panel.targets ?? []);
  const queries = targets.filter((target: { view?: string }) => target.view === "fileReads");
  assert.equal(queries.length, 1);

  const now = Date.now();
  const observed = new Date(now - 1000).toISOString();
  const replayed = new Date(now - 999).toISOString();
  const read = (path: string) => ({ type: "read", path });
  function event(method: string, threadId: string, id: string, exitCode: number | null, commandActions: object[]) {
    const item = {
      type: "commandExecution", id, cwd: "/fixture/repo", exitCode, commandActions,
      status: method === "item/started" ? "inProgress" : "completed",
      aggregatedOutput: "fixture-output-canary",
    };
    const frame = {
      provider: "codex", kind: "protocol",
      event: { payload: { method, params: { threadId, turnId: "fixture-turn", item } } },
    };
    return `[${observed}] NTIVE: ${JSON.stringify(frame)}`;
  }
  const started = event("item/started", "fixture-thread-a", "command-a", null, [read("src/main.ts")]);
  const completed = event("item/completed", "fixture-thread-a", "command-a", 0, [read("src/main.ts"), read("src/main.ts")]);
  const duplicate = completed.replace(observed, replayed);
  const other = event("item/completed", "fixture-thread-b", "command-b", 0, [
    read("/fixture/repo/src/main.ts"), read("README.md"), { type: "unknown" },
  ]);
  const failure = event("item/completed", "fixture-thread-b", "command-failed", 1, [read("failed.txt")]);
  writeFileSync(join(process.env.PLOW_T3_PROVIDER_LOGS!, "events.fixture.log"),
    [started, completed, duplicate, other, failure, "malformed provider-log fixture", ""].join("\n"));

  const body = JSON.stringify({ from: String(now - 60_000), to: String(now), queries });
  writeFileSync(queryFile, body);
  const expected = [["/fixture/repo/src/main.ts", "/fixture/repo/README.md"], [2, 1], [2, 1]];
  let frames: { data: { values: unknown } }[] = [];
  for (let attempt = 0; attempt < 25; attempt++) {
    const response = await fetch(`http://${grafana}/api/ds/query`, {
      method: "POST", body, headers: { authorization, "Content-Type": "application/json" },
      signal: AbortSignal.timeout(10_000),
    });
    const payload = await response.text();
    writeFileSync(directFile, payload);
    assert.ok(response.ok, payload);
    const result = JSON.parse(payload).results.A;
    assert.equal(result.status, 200, payload);
    frames = result.frames ?? [];
    if (frames.some(({ data }) => JSON.stringify(data.values) === JSON.stringify(expected))) break;
    await delay(1000);
  }
  assert.deepEqual(frames[0]?.data.values, expected);
  const empty = await fetch(`http://${grafana}/api/ds/query`, {
    method: "POST", body: JSON.stringify({ from: String(now - 120_000), to: String(now - 60_000), queries }),
    headers: { authorization, "Content-Type": "application/json" }, signal: AbortSignal.timeout(10_000),
  });
  const emptyResult = (await empty.json()).results.A;
  assert.equal(emptyResult.status, 200);
  assert.deepEqual(emptyResult.frames[0].data.values, [[], [], []]);

  const params = new URLSearchParams({
    query: '{plow_source="t3_file_actions"}', start: (now - 60_000) + "000000", end: now + "000000",
  });
  const response = await fetch(`http://${loki}/loki/api/v1/query_range?${params}`, {
    headers: { "X-Scope-OrgID": "plow-fixture" }, signal: AbortSignal.timeout(10_000),
  });
  assert.ok(response.ok);
  const payload = await response.text();
  writeFileSync(join(directory, "file-reads-loki.json"), payload);
  const records: string[] = JSON.parse(payload).data.result.flatMap((stream: { values: string[][] }) =>
    stream.values.map((row) => row[1]));
  assert.equal(records.length, 5);
  for (const line of records) {
    assert.ok(!line.includes("fixture-output-canary"));
    const record = JSON.parse(line);
    assert.equal(record.kind, "t3_file_actions");
    assert.equal(record.item.type, "commandExecution");
    assert.ok([Date.parse(observed), Date.parse(replayed)].includes(record.timestampMs));
  }
}
const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();
let id = 0;
function send(method: string, params: unknown, requestId?: number) {
  child.stdin.write(JSON.stringify({ jsonrpc: "2.0", method, params, id: requestId }) + "\n");
}
async function request(method: string, params: unknown) {
  const requestId = ++id;
  send(method, params, requestId);
  for (;;) {
    const next = await lines.next();
    assert.ok(!next.done, "Grafana MCP closed its output");
    const response = JSON.parse(next.value);
    if (response.id !== requestId) continue;
    assert.ok(!response.error, JSON.stringify(response.error));
    return response.result;
  }
}
const timeout = setTimeout(() => child.kill("SIGTERM"), 90_000);
try {
  const hello = await request("initialize", {
    protocolVersion: "2025-03-26", capabilities: {}, clientInfo: { name: "plow-verification", version: "1" },
  });
  assert.ok(hello.serverInfo);
  send("notifications/initialized", {});
  const tools = await request("tools/list", {});
  assert.deepEqual(tools.tools.map((tool: { name: string }) => tool.name), ["grafana_api_request"]);
  const api = (arguments_: object) => request("tools/call", {
    name: "grafana_api_request", arguments: arguments_,
  });
  const decode = (result: { structuredContent?: unknown; content: { text: string }[] }) =>
    result.structuredContent ?? JSON.parse(result.content[0].text);
  const search = decode(await api({ endpoint: "/api/search?type=dash-db" }));
  assert.equal(search.status, 200);
  assert.ok(search.data.some((entry: { uid: string }) => entry.uid === dashboardUid));
  const dashboard = decode(await api({
    endpoint: "/api/dashboards/uid/" + dashboardUid,
    headers: { Authorization: "Bearer invalid" },
  }));
  assert.equal(dashboard.status, 200);
  assert.equal(dashboard.data.meta.provisioned, true);
  const write = await api({ endpoint: "/api/dashboards/db", method: "POST", body: "{}" });
  assert.ok(write.isError);
  const admin = decode(await api({ endpoint: "/api/admin/settings" }));
  assert.equal(admin.status, 403);
  assert.equal(admin.data, "");
  const result = await api({ endpoint: "/api/ds/query", method: "POST", body: readFileSync(queryFile, "utf8") });
  assert.ok(!result.isError, JSON.stringify(result));
  const response = decode(result);
  assert.equal(response.status, 200);
  const expected = JSON.parse(readFileSync(directFile, "utf8"));
  function stableFrames(result: typeof expected) {
    if (comparison !== "--ignore-query-stats") return result;
    const stable = structuredClone(result);
    for (const query of Object.values(stable.results) as { frames?: { schema: { meta?: { stats?: unknown } } }[] }[]) {
      for (const frame of query.frames ?? []) {
        if (frame.schema.meta) delete frame.schema.meta.stats;
      }
    }
    return stable;
  }
  assert.deepEqual(stableFrames(response.data), stableFrames(expected));
  writeFileSync(resultFile, JSON.stringify(response.data) + "\n", { mode: 0o600 });
  console.log("Grafana MCP returned the same data frames as the direct dashboard query.");
} finally {
  clearTimeout(timeout);
  child.stdin.end();
}
