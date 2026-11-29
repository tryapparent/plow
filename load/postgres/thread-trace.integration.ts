import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const writer = fileURLToPath(new URL("./publish.ts", import.meta.url));
const migrate = fileURLToPath(new URL("../enablement/deploy/migrate.sh", import.meta.url));
const readerEnv = {
  ...process.env, PGUSER: "plow_dashboard",
  PGPASSWORD: readFileSync(process.env.PLOW_PG_READER_FILE!, "utf8").trimEnd(),
};
const writerEnv = {
  ...process.env, PGUSER: "plow_ingest",
  PGPASSWORD: readFileSync(process.env.PLOW_PG_WRITER_FILE!, "utf8").trimEnd(),
};

function read(query: string) {
  return execFileSync("psql", ["-X", "-qAtw", "-v", "ON_ERROR_STOP=1", "-c", query], {
    env: readerEnv, encoding: "utf8",
  }).trim();
}

function publish(batch: unknown) {
  return spawnSync(process.execPath, [writer, "publish-thread-traces"], {
    encoding: "utf8", input: JSON.stringify(batch), env: writerEnv,
  });
}

function receipt(batch: unknown) {
  const result = publish(batch);
  assert.equal(result.status, 0, result.stderr);
  return JSON.parse(result.stdout);
}

const cutoff = 1735689600234;
const timing = {
  id: "old", parent: "", name: "Codex tool call", source: "codex_history", evidenceId: "fixture-old",
  status: "", start: cutoff - 30, end: cutoff - 10, url: "",
};
const mixed = { ...timing, id: "new", evidenceId: "fixture-new", toolName: "exec_command", toolInput: "cargo test", classification: "Rust test" };

function batch(cutoffMs: number, spans: unknown[]) {
  return {
    version: 1, windowStartMs: cutoffMs - 172800000, cutoffMs, partial: false, ciPartial: false, unlinkedCodex: 0,
    threads: [{ threadKey: "fixture:trace", unknown: 0, spans }],
  };
}

const metadata = `SELECT json_agg(json_build_array(id, tool_name, tool_input, classification) ORDER BY id)
  FROM plow_read.thread_trace_spans`;
const previous = batch(cutoff, [timing]);
const previousReceipt = receipt(previous);
for (let attempt = 0; attempt < 2; attempt++) {
  execFileSync("bash", [migrate, "--schema-only", "-f", process.env.PLOW_LOAD_COMPOSE!], {
    stdio: "inherit",
  });
  assert.deepEqual(JSON.parse(read(metadata)), [["old", "", "", ""]]);
  assert.deepEqual(receipt(previous), previousReceipt);
}

const update = batch(cutoff + 1, [timing, mixed]);
const current = receipt(update);
const currentDetails = [["new", "exec_command", "cargo test", "Rust test"], ["old", "", "", ""]];
assert.deepEqual(JSON.parse(read(metadata)), currentDetails);
assert.deepEqual(receipt(previous), current);
assert.deepEqual(receipt(update), current);

for (const [invalid, state] of [
  [batch(cutoff + 1, [mixed]), /23505/],
  [batch(cutoff + 2, [{ ...mixed, toolInput: { cmd: "cargo test" } }]), /23502/],
  [batch(cutoff + 2, [{ ...mixed, toolInput: "é".repeat(1025) }]), /23514/],
  [batch(cutoff + 2, [{ ...mixed, classification: [] }]), /23502/],
  [batch(cutoff + 2, [{ ...mixed, classification: "x".repeat(129) }]), /23514/],
] as const) {
  const result = publish(invalid);
  assert.equal(result.status, 1);
  assert.match(result.stderr, state);
  assert.deepEqual(JSON.parse(read(metadata)), currentDetails);
  assert.deepEqual(receipt(update), current);
}
console.log("Verified thread trace tool metadata migration and replay");
