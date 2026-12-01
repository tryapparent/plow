import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { gzipSync, zstdCompressSync } from "node:zlib";
import { appendFileSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, renameSync, rmSync, utimesSync, writeFileSync } from "node:fs";
import { after, test } from "node:test";
import { buildPolicy } from "../../../platform/enablement/bend/compiler.ts";
import { fixturePolicy, projectRollout } from "../../harness/codex/read.ts";
import { fixtureRunPolicy, projectRun } from "./fixture.ts";
import { capturePolicy, publish } from "../../readers/spool.ts";

const workdir = mkdtempSync("/tmp/apparent-dev-plow-collect-");
after(() => rmSync(workdir, { recursive: true, force: true }));
const policy = await fixturePolicy(workdir);
const runPolicy = await fixtureRunPolicy(workdir);
const fixture = (name: string) => readFileSync(new URL(`./${name}`, import.meta.url), "utf8");

test("projects only fixture evidence and preserves replay identity", () => {
  const codex = fixture("codex.jsonl");
  const projected = projectRollout(policy, codex);
  assert.deepEqual(projected.map(line => JSON.parse(line)), [
    { kind: "function_call", eventId: "fixture-session:3", sessionId: "fixture-session", callId: "fixture-call", timestampMs: 1748952001000,
      toolName: "exec_command", toolInput: "cargo test [arguments omitted]" },
    { kind: "function_call_output", eventId: "fixture-session:4", sessionId: "fixture-session", callId: "fixture-call", timestampMs: 1748952003000 },
    { kind: "function_call", eventId: "fixture-session:5", sessionId: "fixture-session", callId: "fixture-incomplete", timestampMs: 1748952004000,
      toolName: "exec" },
  ]);
  assert.deepEqual(projectRollout(policy, codex), projected);
  assert.deepEqual(JSON.parse(projectRun(runPolicy, fixture("t3.json"))), {
    kind: "t3_run",
    run: { id: "fixture-run", threadId: "fixture-thread", sessionId: "fixture-session", startedMs: 1748952000000, completedMs: 1748952006000 },
  });
});

test("omits unattributed events and applies valid session boundaries", () => {
  const [metadata, , call] = fixture("codex.jsonl").split("\n");
  const malformed = call.replace("fixture-call", "/private/path");
  const badClock = call.replace("2025-06-03T12:00:01.000Z", "invalid");
  const output = projectRollout(policy, [call, "{", metadata, badClock, malformed, call].join("\n"));
  assert.deepEqual(output.map(line => JSON.parse(line).eventId), ["fixture-session:6"]);
  const split = [metadata, call, metadata.replace("fixture-session", "other"), call].join("\n");
  assert.deepEqual(projectRollout(policy, split).map(line => JSON.parse(line).sessionId), ["fixture-session", "other"]);
  assert.throws(() => projectRollout(policy, metadata.replace("fixture-session", "/invalid")), /Invalid Codex session identity/);
});

test("rejects an unbound or reversed T3 run", () => {
  const t3 = fixture("t3.json");
  assert.throws(() => projectRun(runPolicy, t3.replace("fixture-session", "")), /Invalid T3 run/);
  assert.throws(() => projectRun(runPolicy, t3.replace("12:00:06.000Z", "11:59:59.000Z")), /Invalid T3 run/);
});

test("history chunks distinguish shared prefixes and remain immutable on replay", () => {
  const directory = join(workdir, "fingerprints");
  const [start, end] = projectRollout(policy, fixture("codex.jsonl"));
  publish(directory, "fixture-live", [start], 1024);
  publish(directory, "fixture-live", [start, end], 1024);
  publish(directory, "fixture-live", [start, end], 1024);
  const chunks = readdirSync(directory).map(file => readFileSync(join(directory, file)));
  assert.equal(chunks.length, 2);
  assert.ok(chunks.every(chunk => chunk.length >= 1024));
  assert.notDeepEqual(chunks[0].subarray(0, 1024), chunks[1].subarray(0, 1024));
  for (const chunk of chunks) {
    const { chunkId, ...event } = JSON.parse(chunk.toString().split("\n")[0]);
    assert.match(chunkId, /^[a-f0-9]{64}$/);
    assert.deepEqual(event, JSON.parse(start));
  }
});

test("T3 versioned-only reads require exact counterparts for every legacy chunk", () => {
  const directory = join(workdir, "t3-legacy");
  const row = projectRun(runPolicy, fixture("t3.json"));
  const deploy = fileURLToPath(new URL("../../../platform/enablement/deploy/legacy.sh", import.meta.url));
  const audit = () => spawnSync("bash", [deploy, "--verify-t3-v2", directory]).status;
  assert.equal(audit(), 0);
  publish(directory, "fixture-live", [row]);
  const [legacy] = readdirSync(directory);
  assert.equal(audit(), 1);
  publish(directory, "fixture-backfill", [row], 128);
  assert.equal(audit(), 1);
  publish(directory, "fixture-live", [row], 128);
  assert.equal(audit(), 0);
  const arbitrary = join(directory, "unversioned.jsonl");
  writeFileSync(arbitrary, row + "\n");
  assert.equal(audit(), 1);
  rmSync(arbitrary);
  const versioned = legacy.replace("-live-", "-live-v2-");
  appendFileSync(join(directory, versioned), row + "\n");
  assert.equal(audit(), 1);
});

test("Codex capture restarts, admits new arrivals beside backfill and preserves fork replay identities", async () => {
  const root = join(workdir, "retained");
  const spool = join(workdir, "spool");
  const state = join(workdir, "state");
  mkdirSync(root);
  await capturePolicy(workdir);
  const codexModule = await buildPolicy(workdir, new URL("../../harness/codex/receipt.bend", import.meta.url), "codex.mjs");
  const env = { ...process.env, PLOW_CODEX_ROOTS: root, PLOW_CAPTURE_SCOPE: "fixture",
    PLOW_CAPTURE_STATE: state, PLOW_CAPTURE_SPOOL: spool,
    PLOW_CODEX_MODULE: codexModule, PLOW_CAPTURE_MODULE: join(workdir, "capture.mjs"), PLOW_COLLECT_MODULE: join(workdir, "collect.mjs") };
  function capture(lane: string) {
    return execFileSync(process.execPath, [fileURLToPath(new URL("../../harness/codex/read.ts", import.meta.url)), lane, "--once"],
      { env, timeout: 15_000, encoding: "utf8" });
  }
  const rows = (directory: string) => readdirSync(join(spool, directory)).flatMap(file =>
    readFileSync(join(spool, directory, file), "utf8").trim().split("\n").map(line => JSON.parse(line)));
  const old = new Date("2025-06-03T12:00:00Z");
  const archived = join(root, "rollout-archive.jsonl.gz");
  writeFileSync(archived, gzipSync(fixture("codex.jsonl").replaceAll("fixture-session", "old-synthetic-session")));
  utimesSync(archived, old, old);
  const zstd = join(root, "rollout-archive.jsonl.zst");
  const customRollout = fixture("codex.jsonl").trim().split("\n").flatMap(line => {
    const event = JSON.parse(line.replaceAll("fixture-session", "zstd-synthetic-session"));
    if (event.payload.call_id === "fixture-call" && event.payload.type === "function_call") {
      event.payload = { type: "custom_tool_call", name: "exec", call_id: "fixture-call",
        input: '// @exec: {"yield_time_ms":500}\ntext(await tools.write_stdin({session_id:123,chars:"",yield_time_ms:1000}))\n' };
    }
    if (event.payload.call_id === "fixture-incomplete") {
      event.payload = { type: "custom_tool_call", name: "exec", call_id: "fixture-incomplete",
        input: '// @exec: {"yield_time_ms":1000}\nconst result = await tools.exec_command({cmd:`/home/fixture/.local/bin/t3-build -- npm ci --ignore-scripts`,yield_time_ms:1000}); text(result.output);\n' };
      const multi = { ...event, payload: { ...event.payload, call_id: "fixture-multi",
        input: `await Promise.all([
          tools.exec_command({cmd:"nl -ba extract/fixture.txt | sed -n '1,2p'"}),
          tools.exec_command({cmd:"curl --header 'Authorization: Bearer PRIVATE_FIXTURE' https://example.invalid"})
        ]);` } };
      const result = { ...multi, timestamp: "2025-06-03T12:00:04.037Z",
        payload: { type: "custom_tool_call_output", call_id: "fixture-multi", output: "PRIVATE_FIXTURE" } };
      const single = { ...event, payload: { ...event.payload, call_id: "fixture-single",
        input: `text(await tools.exec_command({cmd:"cat README.md | head -n 2"}));` } };
      return [event, multi, result, single].map(row => JSON.stringify(row));
    }
    return JSON.stringify(event);
  }).join("\n") + "\n";
  writeFileSync(zstd, zstdCompressSync(customRollout));
  utimesSync(zstd, old, old);
  capture("live");
  assert.equal(rows("codex").filter(row => row.sessionId).length, 0);
  const active = join(root, "rollout-active.jsonl");
  const first = fixture("codex.jsonl").split("\n").slice(0, 3).join("\n");
  writeFileSync(active, first);
  const tick = new Date(Date.now() + 10_000);
  utimesSync(active, tick, tick);
  capture("live");
  assert.equal(rows("codex").filter(row => row.sessionId).length, 0);
  appendFileSync(active, "\n");
  capture("live");
  const firstRow = rows("codex").find(row => row.sessionId === "fixture-session");
  assert.ok(firstRow);
  assert.equal(firstRow.toolName, "exec_command");
  assert.equal(firstRow.toolInput, "cargo test [arguments omitted]");
  assert.match(firstRow.commandMatch, /^[a-f0-9]{64}$/);
  const rotated = join(root, "rollout-rotated.jsonl");
  renameSync(active, rotated);
  writeFileSync(active, fixture("codex.jsonl"));
  capture("backfill");
  const projected = rows("codex").filter(row => row.sessionId);
  assert.equal(new Set(projected.map(row => row.eventId)).size, 12);
  assert.equal(projected.filter(row => row.sessionId === "zstd-synthetic-session").length, 6);
  const custom = projected.find(row => row.sessionId === "zstd-synthetic-session" && row.callId === "fixture-call" && row.kind === "function_call");
  assert.equal(custom?.toolName, "exec");
  assert.equal(custom?.toolInput, "write_stdin (empty input)");
  assert.equal(custom.commandMatch, undefined);
  const nestedCommand = projected.find(row => row.sessionId === "zstd-synthetic-session" && row.callId === "fixture-incomplete");
  assert.equal(nestedCommand?.toolInput,
    "exec_command: /home/fixture/.local/bin/t3-build -- npm ci --ignore-scripts");
  assert.match(nestedCommand.commandMatch, /^[a-f0-9]{64}$/);
  const multi = projected.find(row => row.callId === "fixture-multi" && row.kind === "function_call");
  assert.match(multi?.commandMatch, /^[a-f0-9]{64},[a-f0-9]{64}$/);
  assert.equal(multi.toolInput, "exec_commands:\nnl -ba extract/fixture.txt | sed -n '1,2p'\n[input redacted]");
  const multiResult = projected.find(row => row.callId === "fixture-multi" && row.kind === "function_call_output");
  assert.equal(multiResult.timestampMs - multi.timestampMs, 37);
  const single = projected.find(row => row.callId === "fixture-single");
  assert.equal(single.toolInput, "exec_command: cat README.md | head -n 2");
  assert.equal(new Set(projected.filter(row => row.eventId === firstRow.eventId).map(row => row.commandMatch)).size, 1);
  assert.ok(projected.filter(row => row.kind === "function_call_output").every(row => !row.toolName && !row.toolInput));
  assert.doesNotMatch(JSON.stringify(projected), /PRIVATE_FIXTURE/);
  assert.ok(projected.filter(row => row.eventId === firstRow.eventId).length > 1);
  const events = projected.length;
  capture("backfill");
  capture("backfill");
  assert.equal(rows("codex").filter(row => row.sessionId).length, events);
  assert.ok(rows("health").some(row => row.lane === "backfill" && row.status === "complete" && row.scannedUnits === 4 && row.scanProgress === "100.0%"));
  const [metadata, , call, result] = fixture("codex.jsonl").split("\n");
  const large = JSON.parse(result);
  large.payload.output = "PRIVATE_FIXTURE_" + "x".repeat(9 << 20);
  for (const [label, compressed] of [["plain", false], ["compressed", true]] as const) {
    const raw = [
      metadata.replace("fixture-session", label + "-parent"), call, JSON.stringify(large),
      metadata.replace("fixture-session", label + "-child"),
      call.replace("fixture-call", "following-call"), result.replace("fixture-call", "following-call"), "",
    ].join("\n");
    writeFileSync(join(root, "rollout-large-" + label + ".jsonl" + (compressed ? ".zst" : "")),
      compressed ? zstdCompressSync(raw) : raw);
  }
  capture("backfill");
  capture("backfill");
  capture("backfill");
  const recovered = rows("codex").filter(row => /^(plain|compressed)-(parent|child)$/.test(row.sessionId));
  assert.equal(recovered.length, 8);
  for (const label of ["plain", "compressed"]) {
    for (const [segment, callId] of [["parent", "fixture-call"], ["child", "following-call"]]) {
      const pair = recovered.filter(row => row.sessionId === label + "-" + segment && row.callId === callId);
      assert.deepEqual(pair.map(row => row.kind).sort(), ["function_call", "function_call_output"]);
    }
  }
  assert.doesNotMatch(JSON.stringify(recovered), /PRIVATE_FIXTURE_/);
  capture("backfill");
  assert.equal(rows("codex").filter(row => /^(plain|compressed)-(parent|child)$/.test(row.sessionId)).length, 8);
  assert.doesNotMatch(JSON.stringify(rows("health")), /retained|rollout-/);

  const usageRollout = join(root, "rollout-usage.jsonl");
  const [usageMetadata, turn, ...usageEvents] = fixture("codex-usage.jsonl").split("\n");
  writeFileSync(usageRollout, [usageMetadata, turn, ""].join("\n"));
  utimesSync(usageRollout, tick, tick);
  capture("live");
  appendFileSync(usageRollout, usageEvents.join("\n"));
  capture("live");
  const usageRows = () => rows("codex").filter(row => row.kind === "token_count");
  const usage = usageRows().find(row => row.sessionId === "fixture-usage-session");
  assert.ok(usage);
  assert.deepEqual([usage.provider, usage.model, usage.turnId, usage.forkedFromSessionId, usage.lastIncludesReasoning],
    ["openai", "gpt-5.2", "fixture-turn", "fixture-parent-session", true]);
  assert.deepEqual(usage.last, { input_tokens: 125, cached_input_tokens: 100, cache_write_input_tokens: 0,
    output_tokens: 25, reasoning_output_tokens: 18, total_tokens: 150 });
  assert.equal(usage.cumulative.total_tokens, 425);
  const absent = usageRows().find(row => row.sessionId === "fixture-unknown-session");
  assert.ok(absent);
  assert.equal(absent.model, null);
  assert.equal(absent.lastIncludesReasoning, null);
  assert.deepEqual(absent.last, {});
  assert.doesNotMatch(JSON.stringify(usageRows()), /PRIVATE_FIXTURE/);
  capture("backfill");
  assert.equal(usageRows().filter(row => row.eventId === usage.eventId).length, 2);
  assert.equal(new Set(usageRows().map(row => row.eventId)).size, 2);
  const checkpointPath = join(state, "codex-fixture-backfill.json");
  const legacyState = JSON.parse(readFileSync(checkpointPath, "utf8"));
  delete legacyState.paths[usageRollout].usage;
  writeFileSync(checkpointPath, JSON.stringify(legacyState));
  capture("backfill");
  assert.equal(new Set(usageRows().map(row => row.eventId)).size, 2);
  assert.ok(JSON.parse(readFileSync(checkpointPath, "utf8")).paths[usageRollout].usage);
});
