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
const mixed = { ...timing, id: "new", evidenceId: "fixture-new", toolName: "exec_command", toolInput: "cargo test", classification: "Rust test", activityClassification: "command_execution" };

function batch(cutoffMs: number, spans: unknown[], criticalPath?: unknown[]) {
  return {
    version: 1, windowStartMs: cutoffMs - 172800000, cutoffMs, partial: false, ciPartial: false, unlinkedCodex: 0,
    threads: [{ threadKey: "fixture:trace", unknown: 0, spans, criticalPath }],
  };
}

const metadata = `SELECT json_agg(json_build_array(id, tool_name, tool_input, classification, activity_classification) ORDER BY id)
  FROM plow_read.thread_trace_spans`;
const path = `SELECT coalesce(json_agg(json_build_array(classification, start_ms, end_ms) ORDER BY start_ms), '[]')
  FROM plow_read.thread_critical_path`;
const previous = batch(cutoff, [timing]);
const previousReceipt = receipt(previous);
const storedTimingGaps = "SELECT timing_gaps FROM plow_read.thread_trace_threads";
const storedGapWindows = "SELECT timing_gap_windows FROM plow_read.thread_trace_threads";
const storedDiagnostics = "SELECT diagnostics FROM plow_read.thread_trace_publication";
for (let attempt = 0; attempt < 2; attempt++) {
  execFileSync("bash", [migrate, "--schema-only", "-f", process.env.PLOW_LOAD_COMPOSE!], {
    stdio: "inherit",
  });
  assert.deepEqual(JSON.parse(read(metadata)), [["old", "", "", "", ""]]);
  assert.deepEqual(receipt(previous), previousReceipt);
  assert.deepEqual(JSON.parse(read(path)), []);
  assert.equal(read(storedDiagnostics), "");
  assert.equal(read(storedTimingGaps), "");
  assert.equal(read(storedGapWindows), "");
}

const interval = { classification: "command_execution", start: mixed.start, end: mixed.end };
const diagnostics = { inputAvailable: true, inputGaps: [
  { source: "codex_calls", reason: "invalid_record", fromMs: cutoff - 3600000, toMs: cutoff },
], revisionConflicts: 0 };
const gaps = [{ reason: "codex_missing_request", count: 2 }];
const windows = [{ fromMs: 0, toMs: cutoff - 8 }, { fromMs: 0, toMs: cutoff - 6 }];
const next = batch(cutoff + 1, [timing, mixed], [interval]);
const update = { ...next, partial: true, diagnostics,
  threads: [{ ...next.threads[0], unknown: 2, timingGaps: gaps, timingGapWindows: windows }] };
const current = receipt(update);
for (const [cutoffMs, expected] of [[cutoff, current], [cutoff + 1, current], [cutoff + 2, null]] as const) {
  const found = spawnSync(process.execPath, [writer, "read-thread-trace-receipt"], {
    encoding: "utf8", input: JSON.stringify({ cutoffMs }), env: writerEnv,
  });
  assert.equal(found.status, 0, found.stderr);
  assert.deepEqual(JSON.parse(found.stdout), expected);
}
const viewerLookup = spawnSync(process.execPath, [writer, "read-thread-trace-receipt"], {
  encoding: "utf8", input: JSON.stringify({ cutoffMs: cutoff }), env: readerEnv,
});
assert.equal(viewerLookup.status, 1);
assert.match(viewerLookup.stderr, /42501/);
assert.deepEqual(JSON.parse(read(storedTimingGaps)), gaps);
assert.deepEqual(JSON.parse(read(storedGapWindows)), windows);
assert.deepEqual(JSON.parse(read(storedDiagnostics)), diagnostics);
const currentPath = [[interval.classification, interval.start, interval.end]];
assert.deepEqual(JSON.parse(read(path)), currentPath);
const currentDetails = [["new", "exec_command", "cargo test", "Rust test", "command_execution"], ["old", "", "", "", ""]];
assert.deepEqual(JSON.parse(read(metadata)), currentDetails);
assert.deepEqual(receipt(previous), current);
assert.deepEqual(receipt(update), current);

const invalidGaps = (timingGaps: unknown) => ({
  ...update, cutoffMs: cutoff + 2, windowStartMs: cutoff + 2 - 172800000,
  threads: [{ ...update.threads[0], timingGaps }],
});
const invalidWindows = (timingGapWindows: unknown) => ({
  ...update, cutoffMs: cutoff + 2, windowStartMs: cutoff + 2 - 172800000,
  threads: [{ ...update.threads[0], timingGapWindows }],
});
for (const [invalid, state] of [
  [batch(cutoff + 1, [mixed]), /23505/],
  [invalidGaps(null), /22023/],
  [invalidGaps([{ reason: "codex_missing_request", count: 1 }]), /22023/],
  [invalidGaps([{ ...gaps[0], payload: "private fixture" }]), /22023/],
  [invalidGaps([{ ...gaps[0], reason: "private fixture" }]), /22023/],
  [invalidGaps([gaps[0], { ...gaps[0], count: 1 }]), /22023/],
  [invalidWindows([windows[0]]), /22023/],
  [invalidWindows([windows[0], { fromMs: cutoff, toMs: cutoff - 1 }]), /22023/],
  [batch(cutoff + 2, [mixed], [{ ...interval, end: interval.start }]), /23514/],
  [batch(cutoff + 2, [{ ...mixed, toolInput: { cmd: "cargo test" } }]), /23502/],
  [batch(cutoff + 2, [{ ...mixed, toolInput: "é".repeat(1025) }]), /23514/],
  [batch(cutoff + 2, [{ ...mixed, classification: [] }]), /23502/],
  [batch(cutoff + 2, [{ ...mixed, activityClassification: [] }]), /23502/],
  [batch(cutoff + 2, [{ ...mixed, classification: "x".repeat(129) }]), /23514/],
  [{ ...batch(cutoff + 2, [mixed]), diagnostics: {
    ...diagnostics, inputGaps: [{ ...diagnostics.inputGaps[0], unexpected: "private fixture" }],
  } }, /22023/],
] as const) {
  const result = publish(invalid);
  assert.equal(result.status, 1);
  assert.match(result.stderr, state);
  assert.deepEqual(JSON.parse(read(metadata)), currentDetails);
  assert.deepEqual(receipt(update), current);
  assert.deepEqual(JSON.parse(read(path)), currentPath);
  assert.deepEqual(JSON.parse(read(storedDiagnostics)), diagnostics);
  assert.deepEqual(JSON.parse(read(storedTimingGaps)), gaps);
}
const replacement = batch(cutoff + 2, [timing], [{ ...interval, classification: "unlabeled" }]);
assert.deepEqual(receipt(replacement), receipt(replacement));
assert.deepEqual(JSON.parse(read(path)), [["unlabeled", interval.start, interval.end]]);
assert.equal(read(storedDiagnostics), "");
assert.equal(read(storedTimingGaps), "");
console.log("Verified thread trace metadata, timing gap rollback, critical-path replacement, and replay");

const scaleCutoff = cutoff + 3;
const scaled = {
  ...batch(scaleCutoff, []),
  threads: Array.from({ length: 60 }, (_, threadIndex) => {
    const spans = Array.from({ length: 750 }, (_, spanIndex) => {
      const start = scaleCutoff - 4000 + spanIndex * 4;
      return {
        ...mixed, id: `span-${spanIndex}`, start, end: start + 2,
        toolInput: `synthetic tool input for ${threadIndex}/${spanIndex} ${"x".repeat(256)}`,
      };
    });
    const criticalPath = spans.map((span, index) => ({
      classification: "command_execution", start: span.start, end: span.end,
      spanId: index === 0 ? "missing" : span.id,
    }));
    return { threadKey: `fixture:scale:${threadIndex}`, unknown: 0, spans, criticalPath };
  }),
};
const scaledReceipt = receipt(scaled);
assert.equal(read(`SELECT count(*) || ',' || count(span_id) || ',' || count(span_start_ms)
  FROM plow_read.span_operation_time`), "45000,44940,44940");
assert.deepEqual(receipt(scaled), scaledReceipt);
console.log("Verified bounded publication and replay of 45,000 critical-path intervals and their scoped spans");
