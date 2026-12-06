import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { appendFileSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { gzipSync } from "node:zlib";
import { buildPolicies } from "../../../platform/enablement/bend/compiler.ts";
import { forkRollouts, rolloutLines } from "./codex-fork.mjs";

test("Codex capture preserves fork ownership through checkpoint recovery and archive replay", async (t) => {
  const workdir = mkdtempSync("/tmp/apparent-dev-plow-fork-capture-");
  t.after(() => rmSync(workdir, { recursive: true, force: true }));
  const root = join(workdir, "rollouts");
  const spool = join(workdir, "spool");
  const state = join(workdir, "state");
  mkdirSync(root);
  await buildPolicies(workdir, [
    [new URL("../../harness/codex/rollout.bend", import.meta.url), "collect.mjs"],
    [new URL("../../harness/codex/receipt.bend", import.meta.url), "codex.mjs"],
    [new URL("../../readers/capture.bend", import.meta.url), "capture.mjs"],
  ]);
  const env = { ...process.env, PLOW_CODEX_ROOTS: root, PLOW_CAPTURE_SCOPE: "fixture",
    PLOW_CAPTURE_STATE: state, PLOW_CAPTURE_SPOOL: spool,
    PLOW_CODEX_MODULE: join(workdir, "codex.mjs"), PLOW_CAPTURE_MODULE: join(workdir, "capture.mjs"),
    PLOW_COLLECT_MODULE: join(workdir, "collect.mjs") };
  function capture(lane: string) {
    execFileSync(process.execPath, [fileURLToPath(new URL("../../harness/codex/read.ts", import.meta.url)), lane, "--once"],
      { env, timeout: 15_000 });
  }
  const codexSpool = join(spool, "codex");
  const rows = () => readdirSync(codexSpool).flatMap(file =>
    readFileSync(join(codexSpool, file), "utf8").trim().split("\n").map(line => JSON.parse(line)));

  const fork = forkRollouts(Date.now());
  const parent = join(root, "rollout-fork-parent.jsonl");
  const child = join(root, "rollout-fork-child.jsonl");
  const lifecycle = join(root, "rollout-lifecycle.jsonl");
  const started = Date.now() - 10_000;
  const completed = started + 5_000;
  const event = (type: string, timestamp: number, fields: Record<string, unknown> = {}) => ({
    type: "event_msg", timestamp: new Date(timestamp).toISOString(),
    payload: { type, turn_id: "fixture-turn", root_turn_id: "fixture-turn", ...fields },
  });
  const batch = "a".repeat(64);
  const submission = (id: string, owner: string, clientId = `plow-merge:${batch}`) => event("item_completed", completed, {
    completed_at_ms: completed, thread_id: owner, item: { type: "UserMessage", id, client_id: clientId,
      content: [{ type: "Text", text: "private-native-merge-input" }] },
  });
  const prefix = [...fork.prefix, event("task_started", started, { turn_id: "copied-turn" }),
    submission("copied-item", fork.child)];
  writeFileSync(lifecycle, rolloutLines([
    { type: "session_meta", timestamp: new Date(started).toISOString(), payload: { id: "fixture-lifecycle" } },
    event("task_started", started, { started_at: Math.floor(started / 1000) }),
  ]));
  writeFileSync(parent, rolloutLines(fork.parentRecords));
  writeFileSync(child, rolloutLines(prefix));
  capture("backfill");
  const lifecycleRows = () => rows().filter(row => row.kind === "codex_turn");
  const firstTurn = lifecycleRows()[0];
  assert.equal(firstTurn.scope, "fixture");
  assert.equal(firstTurn.threadKey, "codex:fixture:fixture-lifecycle");
  assert.equal(firstTurn.sessionId, "fixture-lifecycle");
  assert.equal(firstTurn.turnId, "fixture-turn");
  assert.equal(firstTurn.timestampMs, started);
  assert.equal(firstTurn.startedSeconds, Math.floor(started / 1000));
  assert.equal(firstTurn.completedSeconds, null);
  assert.equal(firstTurn.phase, "started");
  appendFileSync(lifecycle, rolloutLines([
    event("task_complete", completed, { started_at: Math.floor(started / 1000), completed_at: Math.floor(completed / 1000),
      last_agent_message: "private-message-omitted" }),
    event("turn_aborted", completed + 100, { turn_id: "fixture-interrupted" }),
    event("task_complete", completed + 300, { turn_id: "fixture-failed", root_turn_id: "fixture-failed",
      error: { codex_error_info: "other", message: "private-failure-message" } }),
    event("task_complete", completed + 200, { turn_id: "invalid turn" }),
    submission("fixture-message", "fixture-lifecycle"),
    submission("foreign-message", "another-thread"),
    submission("unscoped-message", "fixture-lifecycle", "private-client-id"),
  ]));
  const forkRows = () => rows().filter(row => row.kind !== "token_count_retraction" &&
    [fork.parent, fork.child].includes(row.sessionId));
  assert.deepEqual(forkRows().map(row => row.sessionId), [fork.parent]);
  const checkpointPath = join(state, "codex-fixture-backfill.json");
  const forkState = JSON.parse(readFileSync(checkpointPath, "utf8"));
  const oldMark = forkState.paths[child];
  assert.equal(oldMark.ownerMode, "fork_prefix");
  delete oldMark.ownerMode;
  oldMark.session = fork.parent;
  oldMark.usage = { provider: "copied-provider", model: "gpt-6.2-sol", turn: "copied-turn", forkedFrom: "" };
  writeFileSync(checkpointPath, JSON.stringify(forkState));
  appendFileSync(child, rolloutLines(fork.local.slice(0, 3)));
  capture("backfill");
  const turns = lifecycleRows();
  assert.deepEqual(turns.map(row => row.phase).sort(), ["completed", "completed", "interrupted", "started"]);
  const finish = turns.find(row => row.phase === "completed" && row.turnId === "fixture-turn");
  assert.equal(finish.timestampMs, completed);
  assert.equal(finish.completedSeconds, Math.floor(completed / 1000));
  assert.equal(finish.failed, undefined);
  assert.equal(turns.find(row => row.turnId === "fixture-failed")?.failed, true);
  assert.doesNotMatch(JSON.stringify(turns), /private-message-omitted|private-failure-message|last_agent_message|invalid turn/);
  const submissions = rows().filter(row => row.kind === "codex_merge_submission");
  assert.deepEqual(submissions.map(row => [row.threadKey, row.turnId, row.itemId, row.batchId, row.submittedMs]),
    [["codex:fixture:fixture-lifecycle", "fixture-turn", "fixture-message", batch, completed]]);
  assert.doesNotMatch(JSON.stringify(submissions), /private-native-merge-input|private-client-id|foreign-message|copied-item/);
  assert.equal(forkRows().filter(row => row.sessionId === fork.child).length, 1);
  appendFileSync(child, rolloutLines(fork.local.slice(3)));
  capture("backfill");
  const owned = forkRows().filter(row => row.sessionId === fork.child).sort((a, b) => a.timestampMs - b.timestampMs);
  assert.deepEqual(owned.map(row => [row.kind, row.turnId, row.forkedFromSessionId]), [
    ["token_count", "child-turn", fork.parent], ["function_call", "child-turn", undefined],
    ["token_count", "child-turn", fork.parent], ["token_count", "child-turn", fork.parent],
  ]);
  assert.ok(owned.filter(row => row.kind === "token_count").every(row => row.provider === "openai"));
  const distinct = forkRows().map(({ chunkId, ...row }) => row).sort((a, b) => a.eventId.localeCompare(b.eventId));
  assert.equal(new Set(distinct.map(row => row.eventId)).size, 5);
  writeFileSync(join(root, "rollout-fork-gzip.jsonl.gz"), gzipSync(rolloutLines([...prefix, ...fork.local])));
  writeFileSync(join(root, "rollout-fork-ambiguous.jsonl"), rolloutLines(fork.ambiguous));
  capture("backfill");
  const replayed = forkRows().map(({ chunkId, ...row }) => row).sort((a, b) => a.eventId.localeCompare(b.eventId));
  assert.deepEqual(replayed, [...distinct, ...distinct.filter(row => row.sessionId === fork.child)]
    .sort((a, b) => a.eventId.localeCompare(b.eventId)));
  const corrections = () => rows().filter(row => row.kind === "token_count_retraction");
  assert.equal(new Set(corrections().map(row => row.retractedSha256)).size, 1);
  assert.ok(corrections().every(row => row.sessionId === fork.parent && row.correctedSessionId === fork.child &&
    row.timestampMs === Date.parse(fork.local[2].timestamp)));
  const beforeUpgrade = JSON.parse(readFileSync(checkpointPath, "utf8"));
  delete beforeUpgrade.paths[child].legacy;
  writeFileSync(checkpointPath, JSON.stringify(beforeUpgrade));
  capture("backfill");
  assert.ok(JSON.parse(readFileSync(checkpointPath, "utf8")).paths[child].legacy);
  assert.ok(!rows().some(row => row.sessionId === "fixture-fork-unbound" || row.callId === "copied-action"));
  assert.deepEqual(lifecycleRows(), turns);
});
