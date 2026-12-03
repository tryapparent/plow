import type { Evidence, LokiEndpoint, Window, readTraceSource } from "../loki.ts";
import { codexSpendRecord } from "../harness/codex/spend/evidence.ts";

export function readPullRequestLinks(read: typeof readTraceSource, input: Window, endpoint: LokiEndpoint) {
  return read(input, endpoint,
    '{plow_source="t3_history"} |= "t3_pr_link" | json cycle_kind="kind", cycle_repository="repository", cycle_thread="threadId"'
    + ' | (cycle_kind="t3_pr_link" and cycle_repository!="" and cycle_thread!="") or __error__!=""', false, 0);
}

type CycleEvidence = Pick<Evidence, "reference" | "record">;

async function readByKey(read: typeof readTraceSource, input: Window, endpoint: LokiEndpoint, keys: string[],
    stream: string, predicate: string, project: (row: Evidence) => CycleEvidence) {
  const evidence: CycleEvidence[] = [];
  let partial = false;
  const deadline = Date.now() + 45_000;
  for (let offset = 0; offset < keys.length; offset += 32) {
    if (Date.now() >= deadline) return { evidence, partial: true };
    const batch = keys.slice(offset, offset + 32).map(key => JSON.stringify(key));
    const literals = batch.map(key => key.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join("|");
    const filter = batch.map(key => `cycle_key=${key}`).join(" or ");
    const page = await read(input, endpoint, `${stream} |~ ${JSON.stringify(literals)} ${predicate} and (${filter}) or __error__!=""`, false, 0);
    for (const row of page.evidence) evidence.push(project(row));
    partial ||= page.partial;
  }
  return { evidence, partial };
}

export function readPullRequestThreadEvidence(read: typeof readTraceSource, input: Window, endpoint: LokiEndpoint,
    threads: string[]) {
  return readByKey(read, input, endpoint, threads,
    '{plow_source="t3_history"}', '| json cycle_kind="kind", cycle_key="threadKey"'
    + ' | cycle_kind=~"t3_activity_run|t3_human_input|t3_notification|t3_scheduled_trigger|t3_agent_handoff"',
    ({ record, reference }) => ({ record, reference }));
}

export function readPullRequestUsage(read: typeof readTraceSource, input: Window, endpoint: LokiEndpoint, sessions: string[]) {
  return readByKey(read, input, endpoint, sessions,
    '{plow_source="codex_history"} |= "token_count"', '| json cycle_kind="kind", cycle_key="sessionId" | cycle_kind="token_count"',
    ({ record, reference }) => ({ record: codexSpendRecord(record), reference }));
}
