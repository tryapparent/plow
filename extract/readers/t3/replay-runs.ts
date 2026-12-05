import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { DatabaseSync, type StatementSync } from "node:sqlite";
import { object, reconcileRuns, text, type RevisionPolicy } from "./history.ts";
import { historyReceipts } from "./receipts.ts";
import { capturePolicy, scopeArg } from "../spool.ts";

function payloads(query: StatementSync, limit: number, ...parameters: string[]) {
  const rows = query.all(...parameters, limit + 1);
  if (rows.length > limit) throw Error("T3 projection exceeds the replay limit");
  return rows.map(({ payload_json }) => object(JSON.parse(String(payload_json))));
}

async function replay() {
  const [file, from, to, ...threads] = process.argv.slice(2);
  const { PLOW_CAPTURE_STATE: state, PLOW_CAPTURE_SPOOL: spool } = process.env;
  const scope = scopeArg(process.env.PLOW_CAPTURE_SCOPE);
  if (!file || !state || !spool || Date.parse(from) >= Date.parse(to) ||
      ![from, to].every(value => Number.isFinite(Date.parse(value)) && new Date(value).toISOString() === value) ||
      threads.length === 0 || threads.length > 16 || new Set(threads).size !== threads.length) {
    throw Error("Pass a T3 SQLite projection, two increasing ISO UTC clocks, and 1–16 distinct thread IDs");
  }
  const scratch = mkdtempSync(join(tmpdir(), "apparent-dev-plow-t3-replay-"));
  const observed = Date.now();
  try {
    const policy = await capturePolicy(scratch) as RevisionPolicy;
    const source = new DatabaseSync(file, { readOnly: true });
    const lines: string[] = [];
    try {
      source.exec("BEGIN");
      const owner = source.prepare("SELECT payload_json FROM orchestration_v2_projection_threads WHERE thread_id = ?");
      const runs = source.prepare(`SELECT payload_json FROM orchestration_v2_projection_runs
        WHERE thread_id = ? AND requested_at >= ? AND requested_at < ? ORDER BY ordinal LIMIT ?`);
      const providers = source.prepare(`SELECT payload_json FROM orchestration_v2_projection_provider_threads
        WHERE thread_id = ? ORDER BY provider_thread_id LIMIT ?`);
      const attempts = source.prepare(`SELECT a.payload_json FROM orchestration_v2_projection_run_attempts a
        JOIN orchestration_v2_projection_runs r ON r.run_id = a.run_id AND r.thread_id = a.thread_id
        WHERE r.thread_id = ? AND r.requested_at >= ? AND r.requested_at < ? ORDER BY a.attempt_id LIMIT ?`);
      const turns = source.prepare(`SELECT t.payload_json FROM orchestration_v2_projection_provider_turns t
        JOIN orchestration_v2_projection_run_attempts a ON a.attempt_id = t.run_attempt_id AND a.thread_id = t.thread_id
        JOIN orchestration_v2_projection_runs r ON r.run_id = a.run_id AND r.thread_id = a.thread_id
        WHERE r.thread_id = ? AND r.requested_at >= ? AND r.requested_at < ? ORDER BY t.provider_turn_id LIMIT ?`);
      for (const id of threads) {
        const head = owner.get(id);
        if (!head) throw Error("Requested thread is absent from the T3 projection");
        const thread = object(JSON.parse(String(head.payload_json)));
        const selected = payloads(runs, 512, id, from, to);
        const projection = {
          thread, runs: selected, providerThreads: payloads(providers, 64, id),
          attempts: payloads(attempts, 4096, id, from, to), providerTurns: payloads(turns, 4096, id, from, to),
        };
        const result = await reconcileRuns(policy, scope, id, observed, [], selected.map(row => text(row.id)),
          false, async () => ({ projection }));
        lines.push(...result.lines);
      }
    } finally { source.close(); }
    const receipts = historyReceipts(join(state, "t3-" + scope + "-receipts.sqlite"), join(spool, "t3"), scope);
    console.log(JSON.stringify({ replayed: receipts.stage("backfill", lines), terminalRuns: lines.length, threads: threads.length }));
  } finally { rmSync(scratch, { recursive: true, force: true }); }
}

if (import.meta.main) await replay();
