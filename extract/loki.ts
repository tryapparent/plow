import { createHash } from "node:crypto";
import { bashSyntax, reviewedCommandSyntax, type BashSyntax } from "./syntax.ts";

export { readCiRetryAttempts } from "./readers/github/spend/read.ts";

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
const t3Trace = '{plow_source="t3_history"} | json trace_kind="kind" | ';
const traceActivitySelection = `${t3Trace}trace_kind=~"t3_activity_run|t3_human_input|t3_notification|t3_scheduled_trigger|t3_agent_handoff|t3_pr_watch_result" or __error__!=""`;
const selection = '{plow_source=~"' + [...sources].join("|") + '"}';
const pageLimit = 128;
const overviewPageLimit = 512;
const exactLimit = 1024;
const scanBudget = 64;
const maxResponseBytes = 16 * 1024 * 1024;
const maxScanBytes = 32 * 1024 * 1024;
const maxWindowNs = 8n * 24n * 60n * 60n * 1_000_000_000n;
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
  let partial = Array.isArray(wire.warnings) && wire.warnings.length > 0;
  for (const stream of wire.data.result) {
    if (!Array.isArray(stream?.values)) {
      partial = true;
      continue;
    }
    for (const tuple of stream.values) {
      count++;
      if (!labels(stream.stream) || !Array.isArray(tuple) || !timestamp(tuple[0]) || typeof tuple[1] !== "string") {
        partial = true;
        continue;
      }
      const [at, line, categories] = tuple;
      const instant = BigInt(at);
      if (instant < start || instant >= end) continue;
      const metadata = object(categories?.structuredMetadata) ? categories.structuredMetadata : {};
      entries.push({ reference: { version: 1, labels: stream.stream, timestampNs: at, lineSha256: sha256(line) }, line, metadata });
    }
  }
  return { entries, count, bytes, partial };
}

async function scan(endpoint: LokiEndpoint, start: bigint, end: bigint, selector = selection, batchSize = pageLimit) {
  const entries = new Map<string, Entry>();
  let from = start;
  let bytes = 0;
  let partial = false;
  const deadline = AbortSignal.timeout(30_000);
  for (let queries = 0; from < end && queries < scanBudget && bytes < maxScanBytes; queries++) {
    const limit = end - from === 1n ? exactLimit : batchSize;
    let page = await fetchPage(endpoint, selector, from, end, limit, deadline);
    bytes += page.bytes;
    partial ||= page.partial;
    let next = end;
    if (page.count >= limit) {
      const latest = page.entries.reduce((max, entry) => {
        const at = BigInt(entry.reference.timestampNs);
        return at > max ? at : max;
      }, from);
      if (latest > from) {
        next = latest;
      } else {
        next = from + 1n;
        if (limit !== exactLimit && queries + 1 < scanBudget && bytes < maxScanBytes) {
          page = await fetchPage(endpoint, selector, from, next, exactLimit, deadline);
          queries++;
          bytes += page.bytes;
          partial ||= page.partial || page.count >= exactLimit;
        } else {
          partial = true;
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
  return { entries, partial: partial || unread, unread };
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

export function read(input: EvidenceWindow, endpoint: LokiEndpoint) {
  return readEvidence(input, endpoint, selection);
}

export function readOverview(input: Window & { threadObservationStartNs: string }, endpoint: LokiEndpoint) {
  return readEvidence({ ...input, includeThreadObservations: true }, endpoint, activitySelection, overviewPageLimit, ciJobSelection);
}

export function readPullRequestMerges(input: Window, endpoint: LokiEndpoint) {
  return readEvidence(input, endpoint,
    '{plow_source="github_history"} | json pr_kind="kind", pr_status="status" | (pr_kind="github_pr" and pr_status="merged") or __error__!=""',
    overviewPageLimit);
}

const codexSpendFields = ["kind", "sessionId", "eventId", "timestampMs", "callId", "turnId", "toolName", "toolInput",
  "provider", "model", "lastIncludesReasoning", "forkedFromSessionId", "last"];

function selectFields(record: unknown, fields: readonly string[]) {
  return object(record) ? Object.fromEntries(fields.map(field => [field, record[field]])) : undefined;
}

function spendFields({ evidence, partial }: Awaited<ReturnType<typeof readTraceSource>>) {
  return { partial, evidence: evidence.map(({ reference, record }) => ({
    reference,
    record: {
      ...selectFields(record, codexSpendFields),
      cumulative: selectFields(record.cumulative, ["total_tokens"]),
    },
  })) };
}

function readCodexSpend(input: Window, endpoint: LokiEndpoint, kind: "token_count" | "function_call") {
  return readTraceSource(input, endpoint,
    `{plow_source="codex_history"} | json spend_kind="kind" | spend_kind="${kind}" or __error__!=""`).then(spendFields);
}

export function readCodexUsage(input: Window, endpoint: LokiEndpoint) {
  return readCodexSpend(input, endpoint, "token_count");
}

export function readCodexActions(input: Window, endpoint: LokiEndpoint) {
  return readCodexSpend(input, endpoint, "function_call");
}

export async function* readThreadTraceHours(input: Window, endpoint: LokiEndpoint) {
  const [start, end] = interval(input);
  const hour = 3_600_000_000_000n;
  for (let from = start; from < end;) {
    const boundary = (from / hour + 1n) * hour;
    const to = boundary < end ? boundary : end;
    yield await readThreadTraceSlice({ startNs: String(from), endNs: String(to) }, endpoint);
    from = to;
  }
}

export async function readTraceSource(input: Window, endpoint: LokiEndpoint, selector: string, commandSyntax = false, splits = 6):
    Promise<{ evidence: Evidence[]; partial: boolean }> {
  const [start, end] = interval(input);
  const canSplit = splits > 0 && end - start > 1n;
  try {
    const result = await readEvidence(input, endpoint, selector, overviewPageLimit, undefined, commandSyntax);
    if (!result.unread || !canSplit) return result;
  } catch (error) {
    if (!canSplit || !(error instanceof DOMException) || error.name !== "TimeoutError") throw error;
  }
  const middle = String(start + (end - start) / 2n);
  const first = await readTraceSource({ startNs: input.startNs, endNs: middle }, endpoint, selector, commandSyntax, splits - 1);
  const second = await readTraceSource({ startNs: middle, endNs: input.endNs }, endpoint, selector, commandSyntax, splits - 1);
  return { evidence: [...first.evidence, ...second.evidence], partial: first.partial || second.partial };
}

async function readThreadTraceSlice(input: Window, endpoint: LokiEndpoint) {
  const activity = await readTraceSource(input, endpoint, traceActivitySelection);
  const commands = await readTraceSource(input, endpoint,
    `${t3Trace}trace_kind="operation" or __error__!=""`, true);
  const links = await readTraceSource(input, endpoint,
    `${t3Trace}trace_kind=~"t3_ci_link|t3_pr_link" or __error__!=""`);
  const github = await readTraceSource(input, endpoint,
    '{plow_source="github_history"} | json trace_kind="kind" | trace_kind=~"github_actions_attempt|github_actions_job|github_actions_step" or __error__!=""', true);
  const codex = await readTraceSource(input, endpoint,
    '{plow_source="codex_history"} | json trace_kind="kind" | trace_kind=~"function_call|function_call_output" or __error__!=""');
  const ciPartial = links.partial || github.partial;
  return {
    evidence: [activity, commands, links, github, codex].flatMap(({ evidence }) =>
      evidence.map(({ reference, record, syntax }) => ({ reference, record, syntax }))),
    partial: activity.partial || commands.partial || ciPartial || codex.partial,
    t3Partial: activity.partial,
    ciPartial,
  };
}

async function readEvidence(input: EvidenceWindow, endpoint: LokiEndpoint, historySelection: string,
    historyPageLimit = pageLimit, additionalSelection?: string, commandSyntax = false) {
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
    scan(endpoint, start, end, selector, historyPageLimit),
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
  let syntaxNodes = 0;
  for (const { reference, line, metadata } of result.entries.values()) {
    let record: unknown;
    try {
      record = JSON.parse(line);
    } catch {
      result.partial = true;
      continue;
    }
    if (!object(record)) {
      result.partial = true;
      continue;
    }
    if (reference.labels.plow_source === threadObservations && record.kind === "t3_thread_observation_coverage" &&
        record.schemaVersion === 2 && record.partial === true) {
      result.partial = true;
    }
    const row: Evidence = { reference, record, metadata };
    const providerInput = reference.labels.plow_source === "t3_file_actions" && object(record.item) ? record.item.command : undefined;
    const reviewed = (reference.labels.plow_source === "t3_history" && record.kind === "operation" &&
      record.operation === "command_execution") ||
      (reference.labels.plow_source === "github_history" && record.kind === "github_actions_step");
    const reviewedInput = commandSyntax && reviewed ? record.toolInput : undefined;
    const command = reviewedInput ?? providerInput;
    if (typeof command === "string") {
      if (syntaxNodes < 100_000) {
        row.syntax = typeof reviewedInput === "string" ? await reviewedCommandSyntax(command) : await bashSyntax(command);
        syntaxNodes += row.syntax?.nodes.length ?? 0;
        if (syntaxNodes > 100_000) {
          row.syntax = undefined;
          result.partial = true;
        }
      } else {
        result.partial = true;
      }
    }
    evidence.push(row);
  }
  return { evidence, partial: result.partial, referenceFound, unread: result.unread };
}
