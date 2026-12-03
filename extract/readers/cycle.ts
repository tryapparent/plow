import { readTraceSource, type Evidence, type LokiEndpoint, type Window } from "../loki.ts";
import { codexSpendRecord } from "../harness/codex/spend/evidence.ts";

export function readPullRequestThreadEvidence(input: Window, endpoint: LokiEndpoint) {
  return readTraceSource(input, endpoint,
    '{plow_source="t3_history"} | json cycle_kind="kind", cycle_repository="repository", cycle_thread="threadId"'
    + ' | (cycle_kind="t3_pr_link" and cycle_repository!="" and cycle_thread!="")'
    + ' or cycle_kind=~"t3_activity_run|t3_human_input|t3_notification|t3_scheduled_trigger|t3_agent_handoff" or __error__!=""');
}

export async function readPullRequestUsage(input: Window, endpoint: LokiEndpoint, sessions: string[]) {
  const evidence: Pick<Evidence, "reference" | "record">[] = [];
  let partial = false;
  for (let offset = 0; offset < sessions.length; offset += 32) {
    const filter = sessions.slice(offset, offset + 32)
      .map(session => `cycle_session=${JSON.stringify(session)}`).join(" or ");
    const selector = '{plow_source="codex_history"} | json cycle_kind="kind", cycle_session="sessionId"'
      + ` | (cycle_kind="token_count" and (${filter})) or __error__!=""`;
    const page = await readTraceSource(input, endpoint, selector);
    for (const { record, reference } of page.evidence) {
      evidence.push({ record: codexSpendRecord(record), reference });
    }
    partial ||= page.partial;
  }
  return { evidence, partial };
}
