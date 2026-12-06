import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";

const writer = new Map([
  ["upsert", "upsert_executions"],
  ["publish-ci-verifier", "publish_ci_verifier"],
  ["publish", "publish_snapshot"],
  ["publish-pr-cycle-time", "publish_pr_cycle_time"],
  ["publish-overview", "publish_overview"],
  ["publish-spend", "publish_spend"],
  ["read-operation-spend", "read_operation_spend"],
  ["publish-operation-spend", "publish_operation_spend"],
  ["publish-critical-path-summary", "publish_critical_path_summary"],
  ["publish-thread-metadata", "publish_thread_metadata"],
  ["publish-thread-traces", "publish_thread_traces"],
  ["read-thread-trace-receipt", "read_thread_trace_receipt"],
]).get(process.argv[2]);
if (!writer) {
  console.error("Usage: node load/postgres/publish.ts <publication operation> < prepared.json");
  process.exit(2);
}

const operationSpendRead = writer === "read_operation_spend";
// PostgreSQL must stop this read even when the 120-second caller is interrupted.
const readDeadline = operationSpendRead ? `SELECT set_config('statement_timeout',
  least(coalesce(nullif(setting::integer, 0), 90000), 90000)::text, false) AS operation_spend_timeout
FROM pg_settings WHERE name = 'statement_timeout'
\\gset
` : "";

const payload = readFileSync(0).toString("hex");
const result = spawnSync("psql", [
  "-X", "-qAtw", "-v", "ON_ERROR_STOP=1", "-v", "VERBOSITY=sqlstate",
], {
  input: `${readDeadline}SELECT plow_load.${writer}(convert_from(decode($1, 'hex'), 'UTF8')::jsonb)\n\\bind '${payload}'\n\\g\n`,
  encoding: "utf8",
  maxBuffer: operationSpendRead ? 16 * 1024 * 1024 : undefined,
  env: { ...process.env, PGCLIENTENCODING: "UTF8" },
});

if (result.status !== 0 || !result.stdout?.trim()) {
  const state = /\bERROR:\s+([0-9A-Z]{5})\b/u.exec(result.stderr ?? "")?.[1];
  console.error(state ? `PostgreSQL write failed (${state})` : "PostgreSQL write receipt unavailable");
  process.exit(1);
}
process.stdout.write(result.stdout);
