import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const work = mkdtempSync("/tmp/apparent-dev-plow-cutover-proof-");
const entry = fileURLToPath(new URL("../../overview/cutover/compare.ts", import.meta.url));
const baseline = join(work, "baseline.json");
const candidate = join(work, "candidate.json");
const cutoffMs = 1_790_000_000_000;

function run(before, after) {
  writeFileSync(baseline, JSON.stringify(before));
  writeFileSync(candidate, JSON.stringify(after));
  return execFileSync(process.execPath, [entry, baseline, candidate], { encoding: "utf8" });
}

function sample(repository, number, status, sha) {
  return { repository, pr_number: String(number), merged_ms: cutoffMs - number, merge_sha: sha?.repeat(40) ?? null, status };
}

try {
  const original = { ...sample("fixture/repo", 11, "measured", "a"), thread_key: "fixture:legacy-owner",
    started_ms: cutoffMs - 20_000, human_wait_ms: 0, spend_status: "measured",
    estimated_usd_nano: JSON.rawJSON("9007199254740993") };
  const native = { ...original, status: "partial-human-wait", thread_key: "codex:fixture:native-owner",
    human_wait_ms: null, estimated_usd_nano: JSON.rawJSON("9007199254740992") };
  const ambiguous = sample("fixture/repo", 12, "ambiguous", "b");
  const unverified = sample("fixture/other", 11, "unlinked");
  const missing = sample("fixture/repo", 13, "unlinked", "c");
  const replaced = sample("fixture/repo", 14, "unlinked", "d");
  const before = { cutoffMs, coverage: { mergePartial: false, threadPartial: false, usagePartial: false }, rows: [original, ambiguous, missing, unverified] };
  const after = { cutoffMs, coverage: { mergePartial: false, threadPartial: true, usagePartial: null }, rows: [unverified, replaced, native, ambiguous] };
  const first = run(before, after);
  assert.equal(first, run({ ...before, rows: [...before.rows].reverse() }, { ...after, rows: [...after.rows].reverse() }));
  const report = JSON.parse(first);
  assert.equal(report.status, "compared");
  assert.equal(report.cutoffMs, cutoffMs);
  assert.deepEqual(report.coverage, { baseline: before.coverage, candidate: after.coverage });
  assert.deepEqual(report.pullRequests.map(row => [row.repository, row.prNumber, row.merge]), [
    ["fixture/other", "11", "unverified"], ["fixture/repo", "11", "same"], ["fixture/repo", "12", "same"],
    ["fixture/repo", "13", "missing-candidate"], ["fixture/repo", "14", "missing-baseline"],
  ]);
  const owner = report.pullRequests[1];
  assert.equal(owner.before.threadKey, "fixture:legacy-owner");
  assert.equal(owner.after.threadKey, "codex:fixture:native-owner");
  assert.deepEqual(owner.changes.find(change => change.field === "human_wait_ms"),
    { field: "human_wait_ms", before: 0, after: null });
  assert.match(first, /"field":"estimated_usd_nano","before":9007199254740993,"after":9007199254740992/);
  assert.equal(report.pullRequests[2].after.status, "ambiguous");
  assert.deepEqual(report.pullRequests[2].changes, []);
  const shifted = JSON.parse(run(before, { ...after, cutoffMs: cutoffMs + 1 }));
  assert.equal(shifted.status, "different-or-missing-cutoff");
  const duplicates = JSON.parse(run(before, { ...after, rows: [native, native, { ...ambiguous, merge_sha: "f".repeat(40) }, {}] }));
  assert.equal(duplicates.status, "invalid-rows");
  assert.equal(duplicates.invalidRows, 1);
  assert.equal(duplicates.pullRequests.find(row => row.repository === "fixture/repo" && row.prNumber === "11").merge, "duplicate");
  assert.equal(duplicates.pullRequests.find(row => row.prNumber === "12").merge, "different");
  console.log("Compared the exact PR roster, owner changes, and independent timing and spend coverage.");
} finally {
  rmSync(work, { recursive: true, force: true });
}
