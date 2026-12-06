import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { test } from "node:test";
import { buildPolicy } from "../../../../platform/enablement/bend/compiler.ts";

test("Codex PR creation stages only an exact GitHub creation receipt", async t => {
  const root = mkdtempSync("/tmp/apparent-dev-plow-codex-pr-");
  t.after(() => rmSync(root, { force: true, recursive: true }));
  const module = await buildPolicy(root, new URL("./pr-link.bend", import.meta.url), "codex-pr-link.mjs");
  const worker = fileURLToPath(new URL("./pr-create.ts", import.meta.url));
  const input = join(root, "pr.json");
  const response = join(root, "gh-response");
  writeFileSync(input, JSON.stringify({ title: "private-fixture-body" }));
  writeFileSync(join(root, "gh"), [
    "#!/bin/sh",
    '[ "$*" = "api --hostname github.com --include --method POST repos/Fixture/Repo/pulls --input=$PLOW_FIXTURE_INPUT" ] || exit 71',
    'cat "$PLOW_FIXTURE_RESPONSE"',
  ].join("\n") + "\n", { mode: 0o700 });
  const env = {
    ...process.env, PATH: root + ":" + process.env.PATH,
    CODEX_SESSION_ID: "fixture-root", CODEX_THREAD_ID: "fixture-session", CODEX_TOOL_CALL_ID: "fixture-call",
    PLOW_CAPTURE_SCOPE: "fixture", PLOW_CAPTURE_SPOOL: root,
    PLOW_CODEX_PR_LINK_MODULE: module, PLOW_FIXTURE_INPUT: input, PLOW_FIXTURE_RESPONSE: response,
  };
  const dir = join(root, "codex");
  const created = new Date(Date.now() - 1_000).toISOString();
  const url = "https://github.com/Fixture/Repo/pull/42";
  const body = { number: 42, html_url: url, created_at: created, body: "private-fixture-body",
    base: { repo: { full_name: "Fixture/Repo" } } };
  writeFileSync(response, "HTTP/2.0 201 Created\r\nContent-Type: application/json\r\n\r\n" + JSON.stringify(body));
  const observedAfter = Date.now();
  const builtinPolicy = { ...env, PLOW_CODEX_PR_LINK_MODULE: "" };
  assert.equal(execFileSync(process.execPath, [worker, "Fixture/Repo", input],
    { env: builtinPolicy, encoding: "utf8" }).trim(), url);
  const staged = readdirSync(dir);
  assert.equal(staged.length, 1);
  const wire = readFileSync(join(dir, staged[0]), "utf8");
  const { eventId, chunkId, observedMs, ...row } = JSON.parse(wire);
  assert.match(eventId, /^codex-pr:[a-f0-9]{64}$/);
  assert.match(chunkId, /^[a-f0-9]{64}$/);
  assert.ok(observedMs >= observedAfter);
  assert.deepEqual(row, {
    kind: "codex_pr_link", threadId: "codex:fixture:fixture-session", sessionId: "fixture-session",
    callId: "fixture-call", repository: "fixture/repo", prNumber: "42", linkSource: "created", timestampMs: Date.parse(created),
  });
  assert.doesNotMatch(wire, /private-fixture-body/);
  const missingThread = spawnSync(process.execPath, [worker, "Fixture/Repo", input], {
    env: { ...env, CODEX_THREAD_ID: "", PLOW_FIXTURE_RESPONSE: "" }, encoding: "utf8",
  });
  assert.equal(missingThread.status, 1);
  assert.match(missingThread.stderr, /native thread ID/);
  assert.deepEqual(readdirSync(dir), staged);
  for (const [status, payload] of [[200, body], [201, { ...body, number: 43 }]]) {
    writeFileSync(response, `HTTP/2.0 ${status}\n\n` + JSON.stringify(payload));
    const failed = spawnSync(process.execPath, [worker, "Fixture/Repo", input], { env, encoding: "utf8" });
    assert.equal(failed.status, 1);
    assert.deepEqual(readdirSync(dir), staged);
  }
});
