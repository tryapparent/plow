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
    const request = (call_id: string, input: string) => JSON.stringify({
      type: "response_item", timestamp, payload: { type: "custom_tool_call", name: "exec", call_id, input },
    });
    const launch = 'job=$(mktemp -d /tmp/apparent-dev-' + privateText.replaceAll("_", "-") + '-XXXXXX) || exit\n' +
      `printf '%s\\n' "$job"\npython3 /fixture/gh_owned_wait.py 410 --repo fixture/repo --head ${head} --attempt 1 --timeout 1200 --interval 60 >"$job/ci.log" 2>&1`;
    const map = 'await Promise.all([501,502].map(async id=>text({id,...await tools.write_stdin({session_id:id,chars:"",yield_time_ms:60000,max_output_tokens:1000})})))';
    const proof = [
      "python3 - <<'PY'", "# " + privateText, "PY",
      "job=/tmp/apparent-dev-fixture-private",
      `PLOW_PROOF_JOB="$job" t3-build --jobs 3 -- bash -c '`,
      "  (cd \"$PLOW_PROOF_JOB\" && node typecheck.mjs) &&",
      "  bash dashboard/enablement/thread-trace-proof.sh",
      `' > "$job/integration-data-retry.log" 2>&1`,
    ].join("\n");
    const rollout = [
      metadata, directResult, wrapperResult, fixture, parallel, batch,
      request("exact-observer", `text(await tools.exec_command(${JSON.stringify({cmd: launch})}))`),
      request("observer-in-quote", `text(await tools.exec_command(${JSON.stringify({cmd: "cat <<'EOF'\n" + launch + "\nEOF"})}))`),
      request("dashboard-proof", `text(await tools.exec_command(${JSON.stringify({cmd: proof})}))`),
      request("dashboard-proof-in-heredoc", `text(await tools.exec_command(${JSON.stringify({
        cmd: "cat <<'EOF'\n" + proof.replace(privateText, "example comment") + "\nEOF",
      })}))`),
      request("mapped-polls", map),
      request("literal-polls", 'text(await Promise.allSettled([tools.write_stdin({session_id:501,chars:""}),tools.write_stdin({session_id:502,chars:""})]))'),
      request("typed-parallel", 'text(await Promise.allSettled([' +
        'tools.exec_command(' + JSON.stringify({
          cmd: "set -e\n/fixture/t3-build --jobs 1 -- bash platform/enablement/git/transport/push.sh",
        }) + '),tools.exec_command({cmd:"cargo check"})]))'),
      request("dynamic-polls", map.replace("502", "other")),
      request("explicit-pr", `const response = await tools.mcp__t3_code__pull_request_read({repository:"fixture/repo",number:410,environmentId:"${privateText}"}); text(response)`),
      request("shared-prs", 'const responses = await Promise.allSettled([tools.mcp__t3_code__pull_request_read({repository:"fixture/repo",number:410}), tools.mcp__t3_code__watch_pull_request({url:"https://github.com/fixture/repo/pull/411"})]); text(responses)'),
      request("shared-and-other", 'const responses = await Promise.allSettled([tools.mcp__t3_code__pull_request_read({repository:"fixture/repo",number:410}), tools.mcp__t3_code__watch_pull_request({url:"https://github.com/fixture/repo/pull/411"}), tools.exec_command({cmd:"git status"})]); text(responses)'),
      request("unwrapped-field", 'text((await tools.mcp__t3_code__watch_pull_request({url:"https://github.com/fixture/repo/pull/411"})).content)'),
      request("unresolved-prs", 'await Promise.all([tools.mcp__t3_code__pull_request_read({repository:"fixture/repo",number:410}), tools.mcp__t3_code__pull_request_read({repository:"fixture/repo",number:dynamic})])'),
      request("conditional-pr", 'if (false) await tools.mcp__t3_code__pull_request_read({repository:"fixture/repo",number:410})'),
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
      .map(line => JSON.parse(line));
    const detail = (callId: string, kind = "function_call") => wait.find(row => row.callId === callId && row.kind === kind);
    assert.equal(detail("explicit-pr")?.toolInput, "PR target: fixture/repo#410");
    assert.equal(detail("shared-prs")?.toolInput, "Shared PR targets: fixture/repo#410,fixture/repo#411");
    assert.equal(detail("shared-and-other")?.toolInput, "Shared PR targets and other work: fixture/repo#410,fixture/repo#411\nexec_command: git status");
    assert.equal(detail("shared-and-other")?.toolInputRevision, 3);
    assert.equal(detail("unwrapped-field")?.toolInput, "PR target: fixture/repo#411");
    assert.equal(detail("unresolved-prs")?.toolInput, undefined);
    assert.equal(detail("conditional-pr")?.toolInput, undefined);
    assert.equal(detail("parallel")?.waitRequest, "parallel|2");
    assert.equal(detail("parallel", "function_call_output")?.waitResult, "parallel|501,-");
    assert.equal(detail("exact-observer")?.waitRequest, "ci-observer|fixture/repo|410|1|" + head);
    assert.doesNotMatch(JSON.stringify(detail("exact-observer")), /\/tmp\/|gh_owned_wait|ci[.]log/);
    assert.equal(detail("mapped-polls")?.waitRequest, "processes|501|502");
    assert.equal(detail("literal-polls")?.waitRequest, "processes|501|502");
    assert.equal(detail("literal-polls")?.nestedOperations, "empty_process_poll,empty_process_poll");
    assert.equal(detail("typed-parallel")?.waitRequest, "parallel|2;command|platform/enablement/git/transport/push.sh;command");
    assert.equal(detail("dynamic-polls")?.waitRequest, undefined);
    assert.equal(detail("observer-in-quote")?.waitRequest, "command");
    assert.equal(detail("dashboard-proof")?.waitRequest, "command|dashboard/enablement/thread-trace-proof.sh");
    assert.doesNotMatch(JSON.stringify(detail("dashboard-proof")), /\/tmp\/|typecheck\.mjs|integration-data-retry/);
    assert.equal(detail("dashboard-proof-in-heredoc")?.waitRequest, "command");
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
