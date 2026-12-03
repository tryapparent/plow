import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { gzipSync } from "node:zlib";
import { test } from "node:test";

const worker = fileURLToPath(new URL("../read.ts", import.meta.url));

test("Codex reader replays only the allowlisted push-result observations at exact source positions", () => {
  const parent = process.env.PLOW_TEST_DIRECTORY ?? "/tmp";
  const directory = mkdtempSync(join(parent, "apparent-dev-plow-push-result-"));
  try {
    const source = join(directory, "source");
    const spool = join(directory, "spool");
    mkdirSync(source);
    const head = "b".repeat(40);
    const marker = `pre-push: verifying extract at ${head}`;
    const privateText = "PRIVATE_SYNTHETIC_RESULT";
    const timestamp = "2026-01-02T03:04:05.000Z";
    const row = (type: string, call_id: string, output: unknown, clock?: string) =>
      JSON.stringify({ type: "response_item", timestamp: clock, payload: { type, call_id, output } });
    const direct = (content: string) => "Chunk ID: abcd\nWall time: 0.1 seconds\nProcess exited with code 141\nFinal output:\n" + content;
    const wrapped = [
      { type: "input_text", text: "Script completed\nWall time 0.1 seconds\nOutput:\n" },
      { type: "input_text", text: `${privateText}\r\n${marker}\r\n${marker}\r\nConnection to github.com port 22 closed by remote host.\r\n` },
    ];
    const metadata = JSON.stringify({ type: "session_meta", payload: { id: "fixture-push" } });
    const directResult = row("function_call_output", "direct", direct(privateText + "\n" + marker), timestamp);
    const wrapperResult = row("custom_tool_call_output", "wrapper", wrapped);
    const pool = " Network plow-runtime-55zih4_default Error Error response from daemon: all predefined address pools have been fully subnetted";
    const teardown = "Dashboard fixture cleanup failed for plow-runtime-55zih4. See /tmp/apparent-dev-plow-runtime-55Zih4/cleanup.log";
    const wrong = teardown.replace("55Zih4/", "notown/");
    const fixture = row("custom_tool_call_output", "fixture", [wrapped[0], {
      type: "input_text", text: JSON.stringify({chunk_id:"abcd",output:[privateText,pool,teardown,wrong].join("\n")}),
    }], timestamp);
    const parallel = JSON.stringify({ type: "response_item", timestamp, payload: {
      type: "custom_tool_call", name: "exec", call_id: "parallel",
      input: 'text(await Promise.allSettled([tools.exec_command({cmd:"cargo check"}),tools.exec_command({cmd:"cargo test"})]))',
    } });
    const batch = row("custom_tool_call_output", "parallel", [wrapped[0], { type: "input_text", text: JSON.stringify([
      { status: "fulfilled", value: { chunk_id: "abcd", session_id: 501, output: privateText } },
      { status: "fulfilled", value: { chunk_id: "def0", exit_code: 0, output: privateText } },
    ]) }], timestamp);
    const rollout = [
      metadata, directResult, wrapperResult, fixture, parallel, batch,
      row("custom_tool_call_output", "unsupported", [wrapped[1]], timestamp),
      row("function_call_output", "unknown-scope", direct(`pre-push: verifying ignored at ${head}`), timestamp),
      row("function_call_output", "quoted-marker", direct(`quoted: ${marker}`), timestamp),
    ].join("\n") + "\n";
    const file = join(source, "rollout-fixture.jsonl");
    writeFileSync(file, rollout);

    const capture = (scope: string) => execFileSync(process.execPath, [worker, "backfill", "--once"], {
      env: { ...process.env, PLOW_CAPTURE_SCOPE: scope, PLOW_CODEX_ROOTS: source,
        PLOW_CAPTURE_STATE: join(directory, "state"), PLOW_CAPTURE_SPOOL: spool },
      timeout: 60_000,
    });
    const read = (scope: string) => {
      const codex = join(spool, "codex");
      const lines = readdirSync(codex).filter(file => file.startsWith(scope + "-backfill-"))
        .flatMap(file => readFileSync(join(codex, file), "utf8").trim().split("\n"));
      assert.ok(lines.every(line => !line.includes(privateText) && !line.includes("Chunk ID:")));
      return lines.map(line => JSON.parse(line)).filter(row => row.kind === "codex_push_result")
        .map(({ chunkId, ...row }) => row).sort((a, b) => a.rolloutByteOffset - b.rolloutByteOffset);
    };

    capture("fixture-plain");
    const wait = readdirSync(join(spool, "codex")).flatMap(file =>
      readFileSync(join(spool, "codex", file), "utf8").trim().split("\n"))
      .map(line => JSON.parse(line)).filter(row => row.callId === "parallel");
    assert.equal(wait.find(row => row.kind === "function_call")?.waitRequest, "parallel|2");
    assert.equal(wait.find(row => row.kind === "function_call_output")?.waitResult, "parallel|501,-");
    const receipts = read("fixture-plain");
    assert.equal(receipts.length, 2);
    const [processResult, observation] = receipts;
    assert.equal(processResult.timestampMs, Date.parse(timestamp));
    assert.deepEqual(processResult.outcome, { kind: "exited", exitCode: 141 });
    assert.equal(processResult.rolloutByteOffset, Buffer.byteLength(metadata + "\n"));
    assert.deepEqual(processResult.observations, [{ kind: "verification_scope_start", block: 0, line: 6, scope: "extract", head }]);
    assert.equal(observation.callId, "wrapper");
    assert.equal(observation.sessionId, "fixture-push");
    assert.equal(observation.rolloutByteOffset, Buffer.byteLength(metadata + "\n" + directResult + "\n"));
    assert.equal(observation.timestampMs, undefined);
    assert.equal(observation.outcome, null);
    assert.equal(observation.lease, undefined);
    assert.deepEqual(observation.observations, [
      { kind: "verification_scope_start", block: 1, line: 2, scope: "extract", head },
      { kind: "verification_scope_start", block: 1, line: 3, scope: "extract", head },
      { kind: "ssh_closed_by_remote_host", block: 1, line: 4, host: "github.com" },
    ]);

    const readFixture = () => readdirSync(join(spool, "codex")).flatMap(file =>
      readFileSync(join(spool, "codex", file),"utf8").trim().split("\n"))
      .map(line => JSON.parse(line)).filter(row => row.kind === "codex_fixture_result");
    const fixtures = readFixture();
    assert.equal(fixtures.length,1);
    assert.equal(fixtures[0].timestampMs,Date.parse(timestamp));
    assert.deepEqual(fixtures[0].observations,[
      {kind:"docker_address_pool_exhausted",block:1,line:2,project:"plow-runtime-55zih4"},
      {kind:"dashboard_fixture_cleanup_failed",block:1,line:3,project:"plow-runtime-55zih4"},
    ]);
    assert(!JSON.stringify(fixtures).includes("/tmp/"));
    capture("fixture-plain");
    assert.deepEqual(read("fixture-plain"), receipts);
    assert.equal(readFixture().length,1);
    rmSync(file);
    writeFileSync(file + ".gz", gzipSync(rollout));
    capture("fixture-compressed");
    assert.deepEqual(read("fixture-compressed"), receipts);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});
