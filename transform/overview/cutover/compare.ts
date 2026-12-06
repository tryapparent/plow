import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { buildPolicy, loadPolicy } from "../../../platform/enablement/bend/compiler.ts";

// The host handles files and compiler I/O. Bend2 reconciles and compares receipts.
const [baseline, candidate, ...extra] = process.argv.slice(2);
if (!baseline || !candidate || extra.length) throw Error("Usage: compare.ts BASELINE.json CANDIDATE.json");
const dir = mkdtempSync("/tmp/apparent-dev-plow-cutover-");
try {
  const path = await buildPolicy(dir, new URL("./compare.bend", import.meta.url), "cutover.mjs");
  const policy = await loadPolicy<{ compare_cutover(before: string, after: string): string }>(path);
  console.log(policy.compare_cutover(readFileSync(baseline, "utf8"), readFileSync(candidate, "utf8")));
} finally {
  rmSync(dir, { recursive: true, force: true });
}
