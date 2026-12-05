import type { Evidence, LokiEndpoint, Window } from "../loki.ts";
import { codexSpendRecord } from "../harness/codex/spend/evidence.ts";

type CycleEvidence = Pick<Evidence, "reference" | "record">;
const t3LifecycleTimeoutMs = 150_000;
const t3NarrowScanTimeoutMs = 75_000;
const dayNs = 86_400_000_000_000n;
export type CycleReader = (input: Window, endpoint: LokiEndpoint, selector: string, deadline: AbortSignal) =>
  Promise<{ evidence: Evidence[]; partial: boolean }>;

type Scan = { evidence: Evidence[]; partial: boolean; unread: boolean; nextStart: bigint; issues: Set<string> };

// Keep any scanned prefix and subdivide only the unread interval.
export async function readT3Slice(scan: (input: Window) => Promise<Scan>, input: Window, deadline: AbortSignal,
    splits = 3): Promise<{ evidence: Evidence[]; partial: boolean }> {
  if (deadline.aborted) return { evidence: [], partial: true };
  let scanned: Scan | undefined;
  try {
    scanned = await scan(input);
    if (!scanned.unread) return scanned;
  } catch (error) {
    if (!(error instanceof DOMException) || error.name !== "TimeoutError") return { evidence: [], partial: true };
  }
  const from = scanned?.nextStart ?? BigInt(input.startNs);
  const end = BigInt(input.endNs);
  const prefix = scanned?.evidence ?? [];
  if (deadline.aborted || splits === 0 || end - from <= 1n) return { evidence: prefix, partial: true };
  const middle = String(from + (end - from) / 2n);
  const first = await readT3Slice(scan, { startNs: String(from), endNs: middle }, deadline, splits - 1);
  const second = await readT3Slice(scan, { startNs: middle, endNs: input.endNs }, deadline, splits - 1);
  const otherIssues = scanned !== undefined && [...scanned.issues].some(issue => issue !== "scan_budget");
  return { evidence: prefix.concat(first.evidence, second.evidence), partial: otherIssues || first.partial || second.partial };
}

// Start with UTC-aligned slices nearest the cutoff so an older busy
// interval cannot consume the entire scan before recent evidence is visited.
async function readBatch(read: CycleReader, input: Window, endpoint: LokiEndpoint, selectors: string[],
    deadline: AbortSignal, project: (rows: Evidence[]) => CycleEvidence[], sliceNs = dayNs) {
  const start = BigInt(input.startNs);
  const slices: Window[] = [];
  for (let until = BigInt(input.endNs); until > start;) {
    const boundary = (until - 1n) / sliceNs * sliceNs;
    const from = boundary > start ? boundary : start;
    slices.push({ startNs: String(from), endNs: String(until) });
    until = from;
  }
  const evidence: CycleEvidence[] = [];
  let partial = false;
  for (let offset = 0; offset < slices.length; offset += 2) {
    for (const selector of selectors) {
      if (deadline.aborted) return { evidence, partial: true };
      const pair = await Promise.all(slices.slice(offset, offset + 2).map(async slice => {
        const { evidence, partial } = await read(slice, endpoint, selector, deadline)
          .catch(() => ({ evidence: [], partial: true }));
        return { evidence: project(evidence), partial };
      }));
      for (const result of pair) {
        evidence.push(...result.evidence);
        partial ||= result.partial;
      }
    }
  }
  return { evidence, partial };
}

// Repeated T3 observations can describe the same wire claim thousands of
// times. Keep its earliest observation and exact locator. T3 link revisions
// carry an observation clock but no mutable state used by the cycle policy.
function compactT3(rows: CycleEvidence[]) {
  const claims = new Map<string, { row: CycleEvidence; seen: number }>();
  for (const row of rows) {
    const { observedMs, ...body } = row.record;
    const seen = typeof observedMs === "number" && Number.isSafeInteger(observedMs) && observedMs > 0 ? observedMs : 0;
    const key = body.kind === "t3_pr_link"
      ? JSON.stringify([body.kind, body.repository, body.prNumber, body.threadId, body.threadCreatedMs, body.linkSource])
      : JSON.stringify(body);
    const prior = claims.get(key);
    if (!prior || seen < prior.seen) claims.set(key, { row: { reference: row.reference, record: row.record }, seen });
  }
  return [...claims.values()].map(({ row }) => row);
}

export async function readPullRequestLinks(read: CycleReader, input: Window, endpoint: LokiEndpoint,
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
  const deadline = AbortSignal.timeout(t3NarrowScanTimeoutMs);
  const groups = [...repositories].sort((a, b) => b[1].size - a[1].size);
  for (const [repository, numbers] of groups) {
    const keys = [...numbers];
    const repo = JSON.stringify(repository);
    for (let offset = 0; offset < keys.length; offset += 512) {
      if (deadline.aborted) return { evidence: compactT3(evidence), partial: true };
      const pr = JSON.stringify(keys.slice(offset, offset + 512).join("|"));
      const selector = `{plow_source="t3_history"} |= "t3_pr_link" |= ${repo}`
        + ' | json cycle_kind="kind", cycle_repository="repository", cycle_pr="prNumber"'
        + ` | (cycle_kind="t3_pr_link" and cycle_repository=${repo} and cycle_pr=~${pr}) or __error__!=""`;
      const page = await readBatch(read, input, endpoint, [selector], deadline, compactT3);
      evidence.push(...page.evidence);
      partial ||= page.partial;
    }
  }
  return { evidence: compactT3(evidence), partial };
}

async function readByKey(read: CycleReader, input: Window, endpoint: LokiEndpoint, keys: string[],
    stream: string, predicate: string, project: (rows: Evidence[]) => CycleEvidence[],
    { batchSize = 256, timeoutMs = 45_000, sliceNs = dayNs } = {}) {
  const selectors: string[] = [];
  for (let offset = 0; offset < keys.length; offset += batchSize) {
    const batch = keys.slice(offset, offset + batchSize);
    const literals = batch.map(key => key.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join("|");
    const pattern = JSON.stringify(literals);
    selectors.push(`${stream} |~ ${pattern} ${predicate} and cycle_key=~${pattern} or __error__!=""`);
  }
  // Give every key batch the recent slices before any batch can spend the
  // remaining scan budget on older evidence.
  return readBatch(read, input, endpoint, selectors, AbortSignal.timeout(timeoutMs), project, sliceNs);
}

export async function readPullRequestThreadEvidence(read: CycleReader, input: Window, endpoint: LokiEndpoint,
    threads: string[], recovery: boolean | "completions" = false) {
  const lifecycle = '| json cycle_kind="kind", cycle_key="threadKey", cycle_pr_thread="threadId"'
    + ' | label_format cycle_key="{{if .cycle_key}}{{.cycle_key}}{{else}}{{.cycle_pr_thread}}{{end}}"'
    + ' | cycle_kind=~"t3_pr_link|t3_activity_run|t3_human_input|t3_notification|t3_scheduled_trigger|t3_agent_handoff"';
  const completions = '| json cycle_kind="kind", cycle_key="threadKey", cycle_completed="run.completedMs"'
    + ' | cycle_kind="t3_activity_run" and cycle_completed=~"[1-9][0-9]*"';
  const stream = '{plow_source="t3_history"}';
  const result = await readByKey(read, input, endpoint, threads,
    recovery === "completions" ? stream + ' |= "t3_activity_run"' : stream,
    recovery === "completions" ? completions : lifecycle, compactT3,
    { batchSize: recovery === true ? 8 : 256, timeoutMs: recovery ? t3NarrowScanTimeoutMs : t3LifecycleTimeoutMs,
      sliceNs: dayNs / 4n });
  return { evidence: compactT3(result.evidence), partial: result.partial };
}

export function readPullRequestUsage(read: CycleReader, input: Window, endpoint: LokiEndpoint, sessions: string[]) {
  return readByKey(read, input, endpoint, sessions,
    '{plow_source="codex_history"} |= "token_count"', '| json cycle_kind="kind", cycle_key="sessionId" | cycle_kind=~"token_count|token_count_retraction"',
    rows => rows.map(({ record, reference }) => ({ record: codexSpendRecord(record), reference })));
}
