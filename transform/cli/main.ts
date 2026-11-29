import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { pathToFileURL } from "node:url";

type List<T> = { $: "Nil" } | { $: "Con"; head: T; tail: List<T> };
type MaybeNat = { $: "None" } | { $: "Some"; value: bigint };

type Run = {
  $: "Run";
  id: string;
  threadId: string;
  sessionId: string;
  startedMs: bigint;
  completedMs: bigint;
};

type ToolEvent = {
  $: "ToolEvent";
  eventId: string;
  sessionId: string;
  callId: string;
  kind: string;
  timestampMs: bigint;
};

type Interval = {
  callId: string;
  kind: string;
  startMs: MaybeNat;
  endMs: MaybeNat;
  durationMs: MaybeNat;
};

type Finding = { callId: string; reason: string };

type Report = { $: "Rejected" } | {
  $: "Report";
  runId: string;
  intervals: List<Interval>;
  findings: List<Finding>;
  events: bigint;
  paired: bigint;
  unknown: bigint;
};

const clockOffset = BigInt(Number.MAX_SAFE_INTEGER);

function object(value: unknown, field: string): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw Error(`Expected an object for ${field}`);
  }
  return value as Record<string, unknown>;
}

function string(row: Record<string, unknown>, field: string): string {
  const value = row[field];
  if (typeof value !== "string") throw Error(`Expected a string for ${field}`);
  return value;
}

function clock(row: Record<string, unknown>, field: string): bigint {
  const value = row[field];
  if (typeof value !== "number" || !Number.isSafeInteger(value)) {
    throw Error(`Expected a safe integer millisecond clock for ${field}`);
  }
  return BigInt(value) + clockOffset;
}

function decode(input: unknown) {
  const request = object(input, "request");
  const run = object(request.run, "run");
  if (!Array.isArray(request.events)) throw Error("Expected an events array");

  const events = bendList(request.events.map<ToolEvent>(value => {
    const row = object(value, "event");
    return {
      $: "ToolEvent",
      eventId: string(row, "eventId"),
      sessionId: string(row, "sessionId"),
      callId: string(row, "callId"),
      kind: string(row, "kind"),
      timestampMs: clock(row, "timestampMs"),
    };
  }));

  return {
    run: {
      $: "Run",
      id: string(run, "id"),
      threadId: string(run, "threadId"),
      sessionId: string(run, "sessionId"),
      startedMs: clock(run, "startedMs"),
      completedMs: clock(run, "completedMs"),
    } satisfies Run,
    events,
  };
}

function array<T, R>(list: List<T>, encode: (item: T) => R): R[] {
  const values: R[] = [];
  for (let row = list; row.$ === "Con"; row = row.tail) values.push(encode(row.head));
  return values;
}

function nullable(value: MaybeNat, offset = 0n) {
  return value.$ === "None" ? null : JSON.rawJSON(String(value.value - offset));
}

function nat(value: unknown): number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0 ? value : 0;
}

const field = (value: unknown) => typeof value === "string" && value.length <= 768 ? value : "";

function evidence(source: string, value: unknown, view: unknown) {
  const row = object(value, "evidence record");
  const run = object(row.run ?? {}, "run");
  const kind = field(row.kind);
  const kinds: Record<string, string[]> = {
    t3: ["t3_run"],
    t3_history: ["t3_activity_run", "t3_coverage", "operation", "t3_ci_link", "t3_pr_link", "confirmed_delay"],
    github_history: ["github_pr", "github_actions_attempt", "github_actions_job", "github_actions_step", "github_release", "github_coverage"],
    codex_history: ["codex_coverage"],
  };
  return {
    $: "Evidence", source,
    kind: kinds[source]?.includes?.(kind) ? (kind === "t3_run" || kind === "t3_activity_run" ? "run" : kind) : "",
    id: field(row.eventId ?? run.id),
    thread: field(row.threadKey ?? run.threadId ?? row.threadId),
    run: field(run.id ?? row.t3RunId ?? String(row.runId ?? "")), session: field(run.sessionId ?? row.sessionId ?? row.program),
    group: field(view === "traceBinding" ? run.codexTurnId :
      (view === "threadTrace" && kind === "github_actions_job" ? row.jobName : row.operation ?? row.action ?? String(row.prNumber ?? ""))),
    status: field(run.status ?? row.conclusion ?? row.status),
    stamp: nat(row.timestampMs ?? run.completedMs), seen: nat(row.observedMs),
    revision: nat(row.revisionMs ?? row.sourceUpdatedMs ?? row.updatedMs ?? row.observedMs),
    first: nat(run.requestedMs ?? row.requestedMs ?? row.createdMs ?? row.oldestSourceMs ?? row.stepNumber),
    start: nat(run.startedMs ?? row.executionStartedMs ?? row.startedMs ?? (Object.hasOwn(row, "cutoffMs") ? row.cutoffMs : (kind.endsWith("_coverage") ? row.timestampMs : null))),
    end: nat(run.completedMs ?? row.executionCompletedMs ?? row.completedMs),
    repository: field(row.repository), attempt: String(row.attempt ?? ""),
    sha: field(row.headSha), job: String(row.jobId ?? ""),
  };
}

async function activity(request: Record<string, unknown>, module: string) {
  const { view } = request;
  const { default: policy } = await import(pathToFileURL(module).href);
  if (view === "operationQuery") {
    process.stdout.write(JSON.stringify(policy.operation_query(nat(request.to))));
    return;
  }
  const records = object(request.records, "source records");
  let input: List<ReturnType<typeof evidence>> = { $: "Nil" };
  let decodeGap = false;
  for (const [source, lines] of Object.entries(records)) {
    if (lines === null) continue;
    if (!Array.isArray(lines)) throw Error("Expected a bounded list of source records");
    for (const line of lines) {
      try {
        const head = evidence(source, JSON.parse(line), view);
        input = { $: "Con", head, tail: input };
      } catch {
        decodeGap = true;
      }
    }
  }
  const partial = request.partial === true || decodeGap;
  const threadTrace = view === "threadTrace";
  const lookup = view === "lookup" || view === "traceBinding";
  const summaries = view === "summaries";
  const report = summaries
    ? policy.summaries(input, nat(request.to), nat(request.observedMs), partial)
    : threadTrace
    ? policy.thread_trace(input, string(request, "threadId"), nat(request.from), nat(request.to), nat(request.observedMs), partial, request.ciPartial === true || decodeGap)
    : lookup
    ? policy.lookup(input, nat(request.to), string(request, "runId"), partial)
    : policy.activity(input, string(request, "range"), nat(request.to), partial, string(request, "operation"));
  const result = lookup || summaries || threadTrace || !decodeGap ? report : { ...report, decodeGap };
  process.stdout.write(JSON.stringify(result, (_key, value) => {
    if (_key === "turn" && view === "lookup") return undefined;
    if (typeof value === "bigint") return Number(value);
    if (view === "activity" && value?.$ === "Span") {
      return { a: value.first, b: value.last, n: value.operation, u: value.category === "CI" ? value.run : undefined };
    }
    return serialize(_key, value);
  }) + "\n");
}

async function activitySummary(request: Record<string, unknown>, module: string) {
  if (!Array.isArray(request.snapshots)) throw Error("Expected snapshot metadata");
  const snapshots = bendList(request.snapshots.map((value, index) => {
    const row = object(value, "snapshot");
    return {
      $: "Snapshot", index: index + 1, version: nat(row.version), period: string(row, "period"),
      cutoff: nat(row.cutoffMs), published: nat(row.publishedMs), watermark: nat(row.watermarkMs),
      revision: string(row, "revision"),
    };
  }));
  const { default: policy } = await import(pathToFileURL(module).href);
  const { index, status, partial } = policy.activity_summary(snapshots, string(request, "range"), nat(request.to), request.partial === true);
  process.stdout.write(JSON.stringify({ index: Number(index), status, partial }) + "\n");
}

type CompileMode = "--compile" | "--compile-transform" | "--compile-overview";

async function compile(directory: string, mode: CompileMode) {
  const { buildPolicies } = await import("../../platform/enablement/bend/compiler.ts");
  switch (mode) {
    case "--compile-overview":
      return buildPolicies(directory, [[new URL("../overview/overview-v1.bend", import.meta.url), "overview-v1.mjs"]]);
    case "--compile-transform":
      return buildPolicies(directory, [[new URL("../runtime/transform-v1.bend", import.meta.url), "transform-v1.mjs"]]);
    case "--compile":
      return buildPolicies(directory, [[new URL("../run.bend", import.meta.url), "run.mjs"],
        [new URL("../activity.bend", import.meta.url), "activity.mjs"]]);
  }
}

function traceMatch(value: unknown) {
  const row = object(value, "Tempo match");
  return { $: "TraceMatch", id: field(row.id), session: field(row.session), turn: field(row.turn),
    start: nat(row.start), end: nat(row.end) };
}

function readCommand(line: string) {
  const row = object(JSON.parse(line), "command evidence");
  const item = object(row.item, "command item");
  const actions = (Array.isArray(item.commandActions) ? item.commandActions : []).reduceRight<List<{
    $: "Action"; kind: string; path: string;
  }>>((tail, value) => {
    const action = value && typeof value === "object" ? value : {};
    return { $: "Con", head: { $: "Action", kind: field(action.type),
      path: typeof action.path === "string" ? action.path : "" }, tail };
  }, { $: "Nil" });
  return {
    $: "Command", kind: field(row.kind), method: field(row.method), at: nat(row.timestampMs),
    session: field(row.threadId), turn: field(row.turnId), id: field(item.id), itemType: field(item.type), source: field(item.source),
    status: field(item.status), exitCode: Number.isSafeInteger(item.exitCode) ? String(item.exitCode) : "",
    cwd: typeof item.cwd === "string" ? item.cwd : "", actions,
  };
}

type FileReadPolicy = {
  file_reads(records: List<ReturnType<typeof readCommand>>, from: number, to: number, partial: boolean): unknown;
};

function fileReads(request: Record<string, unknown>, policy: FileReadPolicy) {
  if (!Array.isArray(request.records)) throw Error("Expected bounded command evidence");
  let input: List<ReturnType<typeof readCommand>> = { $: "Nil" };
  let partial = request.partial === true;
  for (const line of request.records) {
    try {
      input = { $: "Con", head: readCommand(line), tail: input };
    } catch {
      partial = true;
    }
  }
  const report = policy.file_reads(input, nat(request.from), nat(request.to), partial);
  process.stdout.write(JSON.stringify(report, serialize) + "\n");
}

function bendList<T>(values: T[]): List<T> {
  return values.reduceRight<List<T>>((tail, head) => ({ $: "Con", head, tail }), { $: "Nil" });
}

function wire(value: unknown, depth = 0): object {
  if (value === null || depth > 32) return { $: "NullValue" };
  if (typeof value === "string") return { $: "StringValue", text: value };
  if (typeof value === "number") return { $: "NumericValue", number: String(value) };
  if (typeof value === "boolean") return { $: "BoolValue", value };
  if (Array.isArray(value)) return { $: "ArrayValue", items: bendList(value.map(item => wire(item, depth + 1))) };
  return { $: "ObjectValue", fields: bendList(Object.entries(value as object).map(([key, item]) =>
    ({ $: "Field", key, value: wire(item, depth + 1) }))) };
}

async function etl(request: Record<string, unknown>, module: string, entry: "transform_v1" | "overview_v1") {
  if (!Array.isArray(request.evidence)) throw Error("Expected an evidence array");
  const { default: policy } = await import(pathToFileURL(module).href);
  const rows = bendList(request.evidence.map(row => ({ $: "InputRow", encoded: JSON.stringify(row), value: wire(row) })));
  const report = policy[entry](String(nat(request.cutoffMs)), request.partial === true, rows);
  if (report.$ === "Rejected") throw Error("Invalid Transform cutoff");
  process.stdout.write(JSON.stringify(report, serialize) + "\n");
}

function serialize(key: string, value: any) {
  if (key === "$") return undefined;
  if (typeof value === "bigint") return JSON.rawJSON(String(value));
  if (value?.$ === "Decimal") return JSON.rawJSON(value.number);
  if (value?.$ === "None") return null;
  if (value?.$ === "Some") return serialize(key, value.value);
  if (value?.$ === "Con" || value?.$ === "Nil") return array(value, row => row);
  return value;
}

async function main() {
  const [mode, directory, ...extra] = process.argv.slice(2);
  if ((mode === "--compile" || mode === "--compile-transform" || mode === "--compile-overview") && directory && !extra.length) {
    await compile(directory, mode);
    return;
  }
  if (mode !== undefined) throw Error("Expected --compile DIRECTORY or a JSON request on stdin");
  const request = object(JSON.parse(readFileSync(0, "utf8")), "request");
  const range = typeof request.range === "string" || request.view === "summaries" || request.view === "threadTrace";
  const transform = request.mode === "transform-v1";
  const overview = request.mode === "transform-overview-v1";
  const configured = overview ? process.env.PLOW_OVERVIEW_MODULE : transform ? process.env.PLOW_TRANSFORM_MODULE :
    range ? process.env.PLOW_ACTIVITY_MODULE : process.env.PLOW_POLICY_MODULE;
  const scratch = configured ? undefined : mkdtempSync("/tmp/apparent-dev-plow-policy-");
  try {
    const compileMode = overview ? "--compile-overview" : transform ? "--compile-transform" : "--compile";
    const module = scratch ? (await compile(scratch, compileMode))[compileMode === "--compile" && range ? 1 : 0] : configured!;
    if (overview || transform) return await etl(request, module, overview ? "overview_v1" : "transform_v1");
    if (request.view === "activity_summary") return await activitySummary(request, module);
    if (range) return await activity(request, module);
    const { default: policy } = await import(pathToFileURL(module).href) as {
      default: FileReadPolicy & { analyze(run: Run, events: List<ToolEvent>): Report; evidence_gap(events: bigint): string;
        trace(session: string, turn: string, complete: boolean, matches: List<ReturnType<typeof traceMatch>>): unknown };
    };
    if (request.view === "fileReads") return fileReads(request, policy);
    if (request.view === "exactTrace") {
      if (!Array.isArray(request.matches) || request.matches.length > 8) throw Error("Expected bounded Tempo matches");
      const matches = bendList(request.matches.map(traceMatch));
      const result = policy.trace(string(request, "session"), string(request, "turn"), request.complete === true, matches);
      process.stdout.write(JSON.stringify(result, (key, value) => key === "$" ? undefined :
        typeof value === "bigint" ? Number(value) : value) + "\n");
      return;
    }
    const { run, events } = decode(request);
    const report = policy.analyze(run, events);
    if (report.$ === "Rejected") throw Error("Policy rejected the run identity or clock window");

    process.stdout.write(JSON.stringify({
      runId: report.runId,
      intervals: array(report.intervals, ({ callId, kind, startMs, endMs, durationMs }) => ({
        callId, kind,
        startMs: nullable(startMs, clockOffset),
        endMs: nullable(endMs, clockOffset),
        durationMs: nullable(durationMs),
      })),
      findings: array(report.findings, ({ callId, reason }) => ({ callId, reason })),
      coverage: { events: Number(report.events), paired: Number(report.paired), unknown: Number(report.unknown),
        gap: request.history === true ? policy.evidence_gap(report.events) || undefined : undefined },
    }) + "\n");
  } finally {
    if (scratch) rmSync(scratch, { recursive: true, force: true });
  }
}

try {
  await main();
} catch (error) {
  process.stderr.write(`${error instanceof Error ? error.message : String(error)}\n`);
  process.exitCode = 1;
}
