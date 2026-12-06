import { createHash } from "node:crypto";
import { readTraceSlice, threadTraceHourReader, sameTimestampLimit, type ReadIssue } from "./loki-trace.ts";
import { codexSpendRecord, codexSpendRecordWithRunTarget } from "./harness/codex/spend/evidence.ts";
import { type CycleReader, readPullRequestLinks as readCycleLinks, readPullRequestThreadEvidence as readCycleThreads, readPullRequestUsage as readCycleUsage, readT3Slice } from "./readers/cycle.ts";
import { addCommandSyntax, reviewedCommandPreview, type BashSyntax } from "./syntax.ts";

export { readCiVerifier } from "./readers/github/verifier/read.ts";
export { readCiRecoveryChildren, readCiRetryAttempts } from "./readers/github/spend/read.ts";

export type LokiEndpoint = { origin: string; tenant: string };
export type Window = { startNs: string; endNs: string };
export type Reference = { version: 1; labels: Record<string, string>; timestampNs: string; lineSha256: string };
export type Evidence = { reference: Reference; record: Record<string, unknown>; metadata: Record<string, unknown>; syntax?: BashSyntax };
type Entry = { reference: Reference; line: string; metadata: Record<string, unknown> };

const sources = new Set(["codex_history", "t3", "t3_history", "t3_file_actions", "github_history", "claude_code_history", "antigravity_history", "pi_history"]);
const threadObservations = "t3_thread_observation";
const observationSelection = '{plow_source="' + threadObservations + '"}';
const overviewSelection = '{plow_source=~"' + [...sources, threadObservations].join("|") + '"}';
const activitySelection = '{plow_source="t3_history"} | json overview_kind="kind" | overview_kind=~"t3_activity_run|operation" or __error__!=""';
const ciJobSelection = '{plow_source="github_history"} | json overview_kind="kind" | overview_kind="github_actions_job" or __error__!=""';
const selection = '{plow_source=~"' + [...sources].join("|") + '"}';
const pageLimit = 128;
const overviewPageLimit = 512;
const scanBudget = 64;
const maxResponseBytes = 16 * 1024 * 1024;
const maxScanBytes = 32 * 1024 * 1024;
const dayNs = 24n * 60n * 60n * 1_000_000_000n;
const maxWindowNs = 8n * dayNs;
const maxTimestampNs = 9_223_372_036_854_775_807n;

function object(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function timestamp(value: unknown): value is string {
  return typeof value === "string" && /^(0|[1-9][0-9]{0,18})$/.test(value) && BigInt(value) <= maxTimestampNs;
}

function labels(value: unknown): value is Record<string, string> {
  return object(value) && typeof value.plow_source === "string" && (sources.has(value.plow_source) || value.plow_source === threadObservations) &&
    Object.keys(value).length <= 20 && Object.entries(value).every(([key, item]) =>
      /^[A-Za-z_][A-Za-z0-9_]{0,127}$/.test(key) && typeof item === "string" && item.length <= 2048);
}

function sha256(value: string) {
  return createHash("sha256").update(value).digest("hex");
}

export function referenceKey(reference: Reference) {
  return sha256(JSON.stringify([reference.version, Object.keys(reference.labels).sort().map(key => [key, reference.labels[key]]),
    reference.timestampNs, reference.lineSha256]));
}

function interval(input: Window): [bigint, bigint] {
  if (!timestamp(input.startNs) || !timestamp(input.endNs)) throw Error("Expected decimal Loki nanosecond bounds");
  const start = BigInt(input.startNs);
  const end = BigInt(input.endNs);
  if (end <= start || end - start > maxWindowNs) throw Error("Expected a nonempty Loki window of at most eight days");
  return [start, end];
}

export function validReference(reference: unknown, includeThreadObservations = false): reference is Reference {
  return object(reference) && Object.keys(reference).length === 4 && reference.version === 1 && labels(reference.labels) &&
    (includeThreadObservations || reference.labels.plow_source !== threadObservations) &&
    timestamp(reference.timestampNs) && typeof reference.lineSha256 === "string" && /^[a-f0-9]{64}$/.test(reference.lineSha256);
}

async function fetchPage(endpoint: LokiEndpoint, selector: string, start: bigint, end: bigint, limit: number,
    deadline: AbortSignal) {
  const url = new URL("/loki/api/v1/query_range", endpoint.origin);
  if (!/^https?:$/.test(url.protocol) || !/^[A-Za-z0-9._-]{1,150}$/.test(endpoint.tenant)) {
    throw Error("Expected an HTTP Loki origin and a single tenant");
  }
  url.search = new URLSearchParams({ query: selector, start: start.toString(), end: end.toString(),
    limit: String(limit), direction: "forward" }).toString();
  const response = await fetch(url, {
    headers: { "X-Scope-OrgID": endpoint.tenant, "X-Loki-Response-Encoding-Flags": "categorize-labels" },
    redirect: "error", signal: AbortSignal.any([deadline, AbortSignal.timeout(10_000)]),
  });
  if (!response.ok || !response.body) {
    await response.body?.cancel();
    throw Error("Loki query failed with HTTP " + response.status);
  }
  const chunks: Buffer[] = [];
  let bytes = 0;
  for await (const chunk of response.body) {
    bytes += chunk.length;
    if (bytes > maxResponseBytes) throw Error("Loki response exceeded byte limit");
    chunks.push(Buffer.from(chunk));
  }
  let wire;
  try {
    wire = JSON.parse(Buffer.concat(chunks).toString("utf8"));
  } catch {
    throw Error("Invalid JSON from Loki");
  }
  if (wire?.status !== "success" || wire.data?.resultType !== "streams" || !Array.isArray(wire.data.result)) {
    throw Error("Invalid Loki query response");
  }
  const entries: Entry[] = [];
  let count = 0;
  const issues = new Set<ReadIssue>();
  if (Array.isArray(wire.warnings) && wire.warnings.length > 0) issues.add("loki_warning");
  for (const stream of wire.data.result) {
    if (!Array.isArray(stream?.values)) {
      issues.add("invalid_loki_entry");
      continue;
    }
    for (const tuple of stream.values) {
      count++;
      if (!labels(stream.stream) || !Array.isArray(tuple) || !timestamp(tuple[0]) || typeof tuple[1] !== "string") {
        issues.add("invalid_loki_entry");
        continue;
      }
      const [at, line, categories] = tuple;
      const instant = BigInt(at);
      if (instant < start || instant >= end) continue;
      const metadata = object(categories?.structuredMetadata) ? categories.structuredMetadata : {};
      entries.push({ reference: { version: 1, labels: stream.stream, timestampNs: at, lineSha256: sha256(line) }, line, metadata });
    }
  }
  return { entries, count, bytes, issues };
}

async function scan(endpoint: LokiEndpoint, start: bigint, end: bigint, selector = selection, batchSize = pageLimit,
    deadline = AbortSignal.timeout(30_000), byteBudget = maxScanBytes) {
  const entries = new Map<string, Entry>();
  let from = start;
  let bytes = 0;
  const issues = new Set<ReadIssue>();
  const exact = Math.max(batchSize, sameTimestampLimit(selector));
  const pageAt = (to: bigint, limit: number) => fetchPage(endpoint, selector, from, to, limit, deadline).catch(error => {
    if (entries.size && error instanceof DOMException && error.name === "TimeoutError") return undefined;
    throw error;
  });
  for (let queries = 0; from < end && queries < scanBudget && bytes < byteBudget; queries++) {
    // Loki can divide one page's limit across UTC days. Paginate inside one
    // day so its last returned clock is a valid cursor for that page.
    const midnight = (from / dayNs + 1n) * dayNs;
    const to = midnight < end ? midnight : end;
    const limit = to - from === 1n ? exact : batchSize;
    let page = await pageAt(to, limit);
    if (!page) break;
    bytes += page.bytes;
    for (const issue of page.issues) issues.add(issue);
    let next = to;
    if (page.count >= limit) {
      const latest = page.entries.reduce((max, entry) => {
        const at = BigInt(entry.reference.timestampNs);
        return at > max ? at : max;
      }, from);
      if (latest > from) {
        next = latest;
      } else {
        next = from + 1n;
        if (limit < exact && queries + 1 < scanBudget && bytes < byteBudget) {
          page = await pageAt(next, exact);
          if (!page) break;
          queries++;
          bytes += page.bytes;
          for (const issue of page.issues) issues.add(issue);
          if (page.count >= exact) issues.add("timestamp_limit");
        } else {
          issues.add(limit === exact ? "timestamp_limit" : "scan_budget");
        }
      }
    }
    for (const entry of page.entries) {
      if (BigInt(entry.reference.timestampNs) >= next) continue;
      const key = referenceKey(entry.reference);
      if (!entries.has(key)) entries.set(key, entry);
    }
    from = next;
  }
  const unread = from < end;
  if (unread) issues.add("scan_budget");
  return { entries, partial: issues.size > 0, unread, nextStart: from, issues };
}

export async function discover(input: Window, endpoint: LokiEndpoint) {
  const [start, end] = interval(input);
  const result = await scan(endpoint, start, end);
  return { references: [...result.entries.values()].map(entry => entry.reference), partial: result.partial };
}

type EvidenceWindow = Window & {
  reference?: Reference;
  includeThreadObservations?: boolean;
  threadObservationStartNs?: string;
};

function publicEvidence({ evidence, partial, referenceFound, unread }: Awaited<ReturnType<typeof readEvidence>>) {
  return { evidence, partial, referenceFound, unread };
}

export function read(input: EvidenceWindow, endpoint: LokiEndpoint) {
  return readEvidence(input, endpoint, selection).then(publicEvidence);
}

export function readOverview(input: Window & { threadObservationStartNs: string }, endpoint: LokiEndpoint) {
  return readEvidence({ ...input, includeThreadObservations: true }, endpoint, activitySelection, overviewPageLimit, ciJobSelection).then(publicEvidence);
}

export function readThreadObservations(input: Window, endpoint: LokiEndpoint) {
  return readEvidence(input, endpoint, observationSelection).then(publicEvidence);
}

export function readPullRequestMerges(input: Window, endpoint: LokiEndpoint) {
  return readEvidence(input, endpoint,
    '{plow_source="github_history"} |= "github_pr" | json pr_kind="kind", pr_status="status" | (pr_kind="github_pr" and pr_status="merged") or __error__!=""',
    overviewPageLimit).then(publicEvidence);
}

export function readPullRequestLinks(input: Window, endpoint: LokiEndpoint, merges: Evidence["record"][]) {
  return readCycleLinks(readCycleT3Source, input, endpoint, merges);
}

export function readPullRequestThreadEvidence(input: Window, endpoint: LokiEndpoint, threads: string[],
    recovery: boolean | "completions" = false) {
  return readCycleThreads(readCycleT3Source, input, endpoint, threads, recovery);
}

export function readPullRequestUsage(input: Window, endpoint: LokiEndpoint, sessions: string[]) {
  return readCycleUsage(readCycleSource, input, endpoint, sessions);
}

const readCycleSource: CycleReader = (input, endpoint, selector, deadline) =>
  readEvidence(input, endpoint, selector, 2048, undefined, false, deadline);

const readCycleT3Source: CycleReader = (input, endpoint, selector, deadline) =>
  readT3Slice(window => readEvidence(window, endpoint, selector, 2048, undefined, false, deadline, 128 * 1024 * 1024),
    input, deadline);

async function readCodexSpend(input: Window, endpoint: LokiEndpoint, kinds: string, includeRunTargets = false) {
  const { evidence, partial } = await readTraceSource(input, endpoint,
    `{plow_source="codex_history"} | json spend_kind="kind" | spend_kind=~"${kinds}" or __error__!=""`);
  const records = includeRunTargets
    ? await Promise.all(evidence.map(({ record, reference }) => codexSpendRecordWithRunTarget(record).then(record => ({ reference, record }))))
    : evidence.map(({ record, reference }) => ({ reference, record: codexSpendRecord(record) }));
  return { evidence: records, partial };
}

export function readCodexUsage(input: Window, endpoint: LokiEndpoint, provider = false) {
  return readCodexSpend(input, endpoint, `token_count(_retraction|_compaction${provider ? "|_provider" : ""})?`);
}

export function readCodexActions(input: Window, endpoint: LokiEndpoint,
    options: { githubRunLookups?: boolean; assistantResponses?: boolean } = {}) {
  const kinds = options.assistantResponses ? "function_call|assistant_response" : "function_call";
  return readCodexSpend(input, endpoint, kinds, options.githubRunLookups);
}

export function createThreadTraceHourReader(now = () => performance.now()) {
  return threadTraceHourReader(interval, readTraceSourceWithIssues, now);
}

export const readThreadTraceHours = createThreadTraceHourReader();

export function readTraceSource(input: Window, endpoint: LokiEndpoint, selector: string, commandSyntax = false, splits = 6):
    Promise<{ evidence: Evidence[]; partial: boolean }> {
  return readTraceSourceWithIssues(input, endpoint, selector, commandSyntax, splits).then(({ evidence, partial }) => ({ evidence, partial }));
}

async function readTraceSourceWithIssues(input: Window, endpoint: LokiEndpoint, selector: string, syntax: boolean, splits?: number) {
  interval(input);
  return readTraceSlice(input, window => readEvidence(window, endpoint, selector, overviewPageLimit, undefined, syntax), splits);
}

async function readEvidence(input: EvidenceWindow, endpoint: LokiEndpoint, historySelection: string,
    historyPageLimit = pageLimit, additionalSelection?: string, commandSyntax = false, budget?: AbortSignal,
    scanBytes?: number) {
  const [start, end] = interval(input);
  const reference = input.reference;
  if (reference !== undefined && !validReference(reference, input.includeThreadObservations)) {
    throw Error("Invalid Loki source reference");
  }
  let observationStart: bigint | undefined;
  if (input.threadObservationStartNs !== undefined) {
    if (input.includeThreadObservations !== true) {
      throw Error("threadObservationStartNs requires includeThreadObservations");
    }
    [observationStart] = interval({ startNs: input.threadObservationStartNs, endNs: input.endNs });
  }
  const selector = input.includeThreadObservations && observationStart === undefined ? overviewSelection : historySelection;
  const [result, observations, additional] = await Promise.all([
    scan(endpoint, start, end, selector, historyPageLimit, budget, scanBytes),
    observationStart === undefined ? undefined : scan(endpoint, observationStart, end, observationSelection),
    additionalSelection === undefined ? undefined : scan(endpoint, start, end, additionalSelection, historyPageLimit),
  ]);
  for (const source of [observations, additional]) {
    if (source === undefined) continue;
    for (const [key, entry] of source.entries) result.entries.set(key, entry);
    result.partial ||= source.partial;
  }
  let referenceFound: boolean | undefined;
  if (reference) {
    const key = referenceKey(reference);
    const at = BigInt(reference.timestampNs);
    referenceFound = result.entries.has(key);
    if (!referenceFound) {
      const query = "{" + Object.entries(reference.labels).map(([name, value]) => name + "=" + JSON.stringify(value)).join(",") + "}";
      const exact = await scan(endpoint, at, at + 1n, query);
      const matching = exact.entries.get(key);
      referenceFound = matching !== undefined;
      if (matching) result.entries.set(key, matching);
      result.partial ||= exact.partial || !referenceFound;
    }
  }
  const evidence: Evidence[] = [];
  for (const { reference, line, metadata } of result.entries.values()) {
    let record: unknown;
    try {
      record = JSON.parse(line);
    } catch {
      result.partial = true;
      result.issues.add("invalid_record");
      continue;
    }
    if (!object(record)) {
      result.partial = true;
      result.issues.add("invalid_record");
      continue;
    }
    if (reference.labels.plow_source === threadObservations && record.kind === "t3_thread_observation_coverage" &&
        record.schemaVersion === 2 && record.partial === true) {
      result.partial = true;
    }
    evidence.push({ reference, record, metadata });
  }
  const syntaxPartial = await addCommandSyntax(evidence,
    ({ reference, record }) => commandSyntax ? reviewedCommandPreview(reference.labels.plow_source, record) : undefined,
    ({ reference, record }) => reference.labels.plow_source === "t3_file_actions" && object(record.item) ? record.item.command : undefined);
  if (syntaxPartial) result.issues.add("syntax_budget");
  return { evidence, partial: result.partial || syntaxPartial, referenceFound, unread: result.unread,
    nextStart: result.nextStart, syntaxPartial, issues: result.issues };
}
