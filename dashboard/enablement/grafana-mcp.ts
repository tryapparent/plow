import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { createInterface } from "node:readline";

const args = process.argv.slice(2);
const statusMode = args[0] === "--status";
const readoutMode = args[0] === "--readout";
const decisionMode = args[0] === "--session-decision";
const authFailureMode = args[0] === "--auth-failure";
if (statusMode && ["--help", "-h"].includes(args[1])) {
  console.log("Usage: bash dashboard/enablement/verify.sh --mcp-status [COMPOSE_ARGS...]\n\nOpen a fresh read-only Grafana Viewer session and check that Overview is provisioned. Use the same Compose files, project, and runtime inputs as the existing registration. Set PLOW_MCP_COMPOSE_SERVICE if it uses a service other than grafana-mcp.");
  process.exit(0);
}
const [queryFile, directFile, resultFile, comparison] = args;
const composeArgs = args.slice(statusMode || authFailureMode ? 1 : readoutMode || decisionMode ? 2 : 4);
const service = process.env.PLOW_MCP_COMPOSE_SERVICE ?? "grafana-mcp";
const dashboardUid = process.env.PLOW_MCP_VERIFY_DASHBOARD_UID ?? "plow-time-tokens";
const child = spawn("docker", ["compose", ...composeArgs,
  "run", "--rm", "--no-deps", "-T", service,
], {
  stdio: ["pipe", "pipe", "inherit"],
});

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
  if (!authFailureMode) {
    const search = decode(await api({ endpoint: "/api/search?type=dash-db" }));
    assert.equal(search.status, 200);
    assert.ok(search.data.some((entry: { uid: string }) => entry.uid === dashboardUid));
    const dashboard = decode(await api({
      endpoint: "/api/dashboards/uid/" + dashboardUid,
      ...(!statusMode && { headers: { Authorization: "Bearer invalid" } }),
    }));
    assert.equal(dashboard.status, 200);
    assert.equal(dashboard.data.meta.provisioned, true);
  }
  if (authFailureMode) {
    for (const endpoint of ["/api/search?type=dash-db", "/api/plow/repository-readout?repository=example%2Fapp",
      "/api/plow/session-decision?thread=fixture%3Await-a&from=1796331500000&to=1796335200000"]) {
      const readout = decode(await api({ endpoint }));
      assert.equal(readout.status, 401, endpoint);
      assert.equal(readout.data.error, "viewer_authentication_failed", endpoint);
      assert.match(readout.data.next_action, /Reconnect the Plow Viewer MCP/);
    }
    const invalid = decode(await api({ endpoint: "/api/plow/session-decision" }));
    assert.equal(invalid.status, 400);
    assert.equal(invalid.data.error, "invalid_session_scope");
  } else if (decisionMode) {
    const endpoint = args[1];
    assert.ok(endpoint?.startsWith("/api/plow/session-decision?"));
    const result = await api({ endpoint });
    assert.ok(!result.isError, JSON.stringify(result));
    const readout = decode(result);
    assert.equal(readout.status, 200, JSON.stringify(readout.data));
    assert.equal(readout.data.policy, "session-plow-or-plant-v1");
    console.log(JSON.stringify(readout.data));
  } else if (readoutMode) {
    const repository = args[1];
    assert.ok(repository, "Pass the owner/repository key");
    const result = await api({ endpoint: "/api/plow/repository-readout?repository=" + encodeURIComponent(repository) });
    assert.ok(!result.isError, JSON.stringify(result));
    const readout = decode(result);
    assert.equal(readout.status, 200, JSON.stringify(readout.data));
    assert.equal(readout.data.repository, repository);
    console.log(JSON.stringify(readout.data));
  } else if (statusMode) {
    console.log(JSON.stringify({ status: "connected", dashboardUid, provisioned: true }));
  } else {
    const write = await api({ endpoint: "/api/dashboards/db", method: "POST", body: "{}" });
    assert.ok(write.isError);
    const admin = decode(await api({ endpoint: "/api/admin/settings" }));
    assert.equal(admin.status, 403);
    assert.equal(admin.data, "");
    const query = { endpoint: "/api/ds/query", method: "POST", body: readFileSync(queryFile, "utf8") };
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
    const readQuery = async () => {
      const result = await api(query);
      assert.ok(!result.isError, JSON.stringify(result));
      const response = decode(result);
      assert.equal(response.status, 200);
      assert.deepEqual(stableFrames(response.data), stableFrames(expected));
      return response;
    };
    const response = await readQuery();
    if (comparison === "--exact-repeat") {
      await readQuery();
      const projected = decode(await api({ ...query, jq: ".results | keys" }));
      assert.equal(projected.status, 200);
      assert.deepEqual(projected.data, Object.keys(expected.results).sort());
    }
    writeFileSync(resultFile, JSON.stringify(response.data) + "\n", { mode: 0o600 });
    console.log("Grafana MCP returned the same data frames as the direct dashboard query.");
  }
} catch (error) {
  if (!statusMode) throw error;
  console.error(`Grafana MCP status check failed. Confirm the existing Viewer registration and Compose project. ${error instanceof Error ? error.message : String(error)}`);
  process.exitCode = 1;
} finally {
  clearTimeout(timeout);
  child.stdin.end();
}
