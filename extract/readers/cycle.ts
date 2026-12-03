import type { Evidence, LokiEndpoint, Window, readTraceSource } from "../loki.ts";
import { codexSpendRecord } from "../harness/codex/spend/evidence.ts";

type CycleEvidence = Pick<Evidence, "reference" | "record">;

function readBatch(read: typeof readTraceSource, input: Window, endpoint: LokiEndpoint, selector: string) {
  return read(input, endpoint, selector, false, 0).catch(() => ({ evidence: [], partial: true }));
}

export async function readPullRequestLinks(read: typeof readTraceSource, input: Window, endpoint: LokiEndpoint,
    merges: Evidence["record"][]) {
  const repositories = new Map<string, Set<string>>();
  for (const { repository, prNumber } of merges) {
    if (typeof repository !== "string" || typeof prNumber !== "string" || !/^\d+$/.test(prNumber)) continue;
    const numbers = repositories.get(repository) ?? new Set<string>();
    numbers.add(prNumber);
    repositories.set(repository, numbers);
  }
  const evidence: CycleEvidence[] = [];
  let partial = false;
  const deadline = Date.now() + 45_000;
  const groups = [...repositories].sort((a, b) => b[1].size - a[1].size);
  for (const [repository, numbers] of groups) {
    const keys = [...numbers];
    const repo = JSON.stringify(repository);
    for (let offset = 0; offset < keys.length; offset += 512) {
      if (Date.now() >= deadline) return { evidence, partial: true };
      const pr = JSON.stringify(keys.slice(offset, offset + 512).join("|"));
      const selector = `{plow_source="t3_history"} |= "t3_pr_link" |= ${repo}`
        + ' | json cycle_kind="kind", cycle_repository="repository", cycle_pr="prNumber"'
        + ` | (cycle_kind="t3_pr_link" and cycle_repository=${repo} and cycle_pr=~${pr}) or __error__!=""`;
      const page = await readBatch(read, input, endpoint, selector);
      for (const { reference, record } of page.evidence) evidence.push({ reference, record });
      partial ||= page.partial;
    }
  }
  return { evidence, partial };
}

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
    const page = await readBatch(read, input, endpoint, `${stream} |~ ${JSON.stringify(literals)} ${predicate} and (${filter}) or __error__!=""`);
    for (const row of page.evidence) evidence.push(project(row));
    partial ||= page.partial;
  }
  return { evidence, partial };
}

export function readPullRequestThreadEvidence(read: typeof readTraceSource, input: Window, endpoint: LokiEndpoint,
    threads: string[]) {
  return readByKey(read, input, endpoint, threads,
    '{plow_source="t3_history"}', '| json cycle_kind="kind", cycle_key="threadKey", cycle_pr_thread="threadId"'
    + ' | label_format cycle_key="{{if .cycle_key}}{{.cycle_key}}{{else}}{{.cycle_pr_thread}}{{end}}"'
    + ' | cycle_kind=~"t3_pr_link|t3_activity_run|t3_human_input|t3_notification|t3_scheduled_trigger|t3_agent_handoff"',
    ({ record, reference }) => ({ record, reference }));
}

export function readPullRequestUsage(read: typeof readTraceSource, input: Window, endpoint: LokiEndpoint, sessions: string[]) {
  return readByKey(read, input, endpoint, sessions,
    '{plow_source="codex_history"} |= "token_count"', '| json cycle_kind="kind", cycle_key="sessionId" | cycle_kind="token_count"',
    ({ record, reference }) => ({ record: codexSpendRecord(record), reference }));
}
