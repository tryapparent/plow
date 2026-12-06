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

// Link revisions share the same ownership claim. Keep the clock of each
// distinct run observation because Bend2 clips it to the cutoff.
function compactClaims(rows: CycleEvidence[]) {
  const claims = new Map<string, { row: CycleEvidence; seen: number }>();
  for (const row of rows) {
    const { observedMs, ...body } = row.record;
    const seen = typeof observedMs === "number" && Number.isSafeInteger(observedMs) && observedMs > 0 ? observedMs : 0;
    const key = body.kind === "t3_pr_link" || body.kind === "codex_pr_link"
      ? JSON.stringify([row.reference.labels.plow_source, body.kind, body.repository, body.prNumber,
        body.threadId, body.threadCreatedMs, body.linkSource])
      : JSON.stringify(body.kind === "t3_activity_run" ? row.record : body);
    const prior = claims.get(key);
    if (!prior || seen < prior.seen) claims.set(key, { row: { reference: row.reference, record: row.record }, seen });
  }
  return [...claims.values()].map(({ row }) => row);
}

// GitHub repository 1473191494 changed names between PRs 95 and 96.
// The pull number bound keeps this translation confined to retained claims
// from before the rename. Loki still indexes their original repository name.
const renamedRepository = { current: "tryapparent/plow", prior: "tryapparent/barnacles", lastPriorPull: 95 };

export async function readPullRequestLinks(read: CycleReader, input: Window, endpoint: LokiEndpoint,
    merges: Evidence["record"][]) {
  const repositories = new Map<string, Set<string>>();
  const priorMerges = new Map<string, number>();
  for (const { repository, prNumber, mergedMs } of merges) {
    if (typeof repository !== "string" || typeof prNumber !== "string" || !/^\d+$/.test(prNumber)) continue;
    const numbers = repositories.get(repository) ?? new Set<string>();
    numbers.add(prNumber);
    repositories.set(repository, numbers);
    if (repository === renamedRepository.current && Number(prNumber) > 0 &&
      Number(prNumber) <= renamedRepository.lastPriorPull && typeof mergedMs === "number" &&
      Number.isSafeInteger(mergedMs) && mergedMs > 0) {
      priorMerges.set(prNumber, Math.min(mergedMs, priorMerges.get(prNumber) ?? mergedMs));
    }
  }
  const evidence: CycleEvidence[] = [];
  let partial = false;
  const deadline = AbortSignal.timeout(t3NarrowScanTimeoutMs);
  const groups = [...repositories].map(([repository, numbers]) => ({ repository, source: repository, keys: [...numbers] }));
  const priorKeys = [...priorMerges.keys()];
  if (priorKeys.length) groups.push({ repository: renamedRepository.current, source: renamedRepository.prior, keys: priorKeys });
  groups.sort((a, b) => b.keys.length - a.keys.length);
  for (const { repository, source, keys } of groups) {
    const repo = JSON.stringify(source);
    const sources = repository === source ? 'plow_source=~"t3_history|codex_history"' : 'plow_source="t3_history"';
    const kinds = repository === source ? '"t3_pr_link|codex_pr_link"' : '"t3_pr_link"';
    for (let offset = 0; offset < keys.length; offset += 512) {
      if (deadline.aborted) return { evidence: compactClaims(evidence), partial: true };
      const selected = new Set(keys.slice(offset, offset + 512));
      const pr = JSON.stringify([...selected].join("|"));
      const selector = `{${sources}} |~ ${kinds} |= ${repo}`
        + ' | json cycle_kind="kind", cycle_repository="repository", cycle_pr="prNumber"'
        + ` | (cycle_kind=~${kinds} and cycle_repository=${repo} and cycle_pr=~${pr}) or __error__!=""`;
      const page = await readBatch(read, input, endpoint, [selector], deadline, compactClaims);
      for (const row of page.evidence) {
        if (source === repository) evidence.push(row);
        else if (row.record.kind === "t3_pr_link" && row.record.repository === source &&
          typeof row.record.prNumber === "string" && selected.has(row.record.prNumber)) {
          const anchored = row.record.threadCreatedMs ?? row.record.timestampMs;
          if (typeof anchored === "number" && Number.isSafeInteger(anchored) && anchored > 0 &&
            anchored <= (priorMerges.get(row.record.prNumber) ?? 0)) {
            evidence.push({ ...row, record: { ...row.record, repository } });
          }
        }
      }
      partial ||= page.partial;
    }
  }
  return { evidence: compactClaims(evidence), partial };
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
    + ' | cycle_kind=~"codex_turn|codex_pr_link|t3_pr_link|t3_activity_run|t3_human_input|t3_notification|t3_scheduled_trigger|t3_agent_handoff"';
  const completions = '| json cycle_kind="kind", cycle_key="threadKey", cycle_completed="run.completedMs", cycle_phase="phase"'
    + ' | ((cycle_kind="t3_activity_run" and cycle_completed=~"[1-9][0-9]*")'
    + ' or (cycle_kind="codex_turn" and cycle_phase=~"completed|interrupted"))';
  const stream = '{plow_source=~"t3_history|codex_history"}';
  const result = await readByKey(read, input, endpoint, threads,
    recovery === "completions" ? stream + ' |~ "t3_activity_run|codex_turn"' : stream,
    recovery === "completions" ? completions : lifecycle, compactClaims,
    { batchSize: recovery === true ? 8 : 256, timeoutMs: recovery ? t3NarrowScanTimeoutMs : t3LifecycleTimeoutMs,
      sliceNs: dayNs / 4n });
  return { evidence: compactClaims(result.evidence), partial: result.partial };
}

export function readPullRequestUsage(read: CycleReader, input: Window, endpoint: LokiEndpoint, sessions: string[]) {
  return readByKey(read, input, endpoint, sessions,
    '{plow_source="codex_history"} |= "token_count"', '| json cycle_kind="kind", cycle_key="sessionId" | cycle_kind=~"token_count(_retraction|_compaction|_provider)?"',
    rows => rows.map(({ record, reference }) => ({ record: codexSpendRecord(record), reference })));
}
