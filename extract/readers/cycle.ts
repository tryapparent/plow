import type { Evidence, LokiEndpoint, Window, readTraceSource } from "../loki.ts";
import { codexSpendRecord } from "../harness/codex/spend/evidence.ts";

export function readPullRequestLinks(read: typeof readTraceSource, input: Window, endpoint: LokiEndpoint) {
  return read(input, endpoint,
    '{plow_source="t3_history"} | json cycle_kind="kind", cycle_repository="repository", cycle_thread="threadId"'
    + ' | (cycle_kind="t3_pr_link" and cycle_repository!="" and cycle_thread!="") or __error__!=""');
}

type CycleEvidence = Pick<Evidence, "reference" | "record">;

async function readByKey(read: typeof readTraceSource, input: Window, endpoint: LokiEndpoint, keys: string[],
    selector: string, project: (row: Evidence) => CycleEvidence) {
  const evidence: CycleEvidence[] = [];
  let partial = false;
  for (let offset = 0; offset < keys.length; offset += 32) {
    const filter = keys.slice(offset, offset + 32)
      .map(key => `cycle_key=${JSON.stringify(key)}`).join(" or ");
    const page = await read(input, endpoint, `${selector} and (${filter}) or __error__!=""`);
    for (const row of page.evidence) evidence.push(project(row));
    partial ||= page.partial;
  }
  return { evidence, partial };
}

export function readPullRequestThreadEvidence(read: typeof readTraceSource, input: Window, endpoint: LokiEndpoint,
    threads: string[]) {
  return readByKey(read, input, endpoint, threads,
    '{plow_source="t3_history"} | json cycle_kind="kind", cycle_key="threadKey"'
    + ' | cycle_kind=~"t3_activity_run|t3_human_input|t3_notification|t3_scheduled_trigger|t3_agent_handoff"',
    ({ record, reference }) => ({ record, reference }));
}

export function readPullRequestUsage(read: typeof readTraceSource, input: Window, endpoint: LokiEndpoint, sessions: string[]) {
  return readByKey(read, input, endpoint, sessions,
    '{plow_source="codex_history"} | json cycle_kind="kind", cycle_key="sessionId" | cycle_kind="token_count"',
    ({ record, reference }) => ({ record: codexSpendRecord(record), reference }));
}
