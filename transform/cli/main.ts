import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { pathToFileURL } from "node:url";

type List<T> = { $: "Nil" } | { $: "Con"; head: T; tail: List<T> };
function object(value: unknown, field: string): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw Error(`Expected an object for ${field}`);
  }
  return value as Record<string, unknown>;
}

function array<T, R>(list: List<T>, encode: (item: T) => R): R[] {
  const values: R[] = [];
  for (let row = list; row.$ === "Con"; row = row.tail) values.push(encode(row.head));
  return values;
}

function nat(value: unknown): number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0 ? value : 0;
}

const field = (value: unknown) => typeof value === "string" && value.length <= 768 ? value : "";

function evidence(source: string, value: unknown) {
  const row = object(value, "evidence record");
  const run = object(row.run ?? {}, "run");
  const kind = field(row.kind);
  const kinds: Record<string, string[]> = {
    t3_history: ["t3_activity_run", "operation", "t3_ci_link", "t3_pr_link", "t3_human_input", "t3_notification"],
    github_history: ["github_actions_attempt", "github_actions_job", "github_actions_step"],
  };
  return {
    $: "Evidence", source,
    kind: kinds[source]?.includes?.(kind) ? (kind === "t3_activity_run" ? "run" : kind) : "",
    id: field(row.eventId ?? run.id),
    thread: field(row.threadKey ?? run.threadId ?? row.threadId),
    run: field(run.id ?? row.t3RunId ?? String(row.runId ?? "")), session: field(run.sessionId ?? row.sessionId ?? row.program),
    group: field(kind === "github_actions_job" ? row.jobName : row.operation ?? row.action ?? String(row.prNumber ?? "")),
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

async function threadTrace(request: Record<string, unknown>, module: string) {
  const from = nat(request.windowStartMs);
  const to = nat(request.cutoffMs);
  if (from >= to || !Array.isArray(request.evidence)) throw Error("Expected a bounded thread evidence window");
  const rows: ReturnType<typeof evidence>[] = [];
  const codex: { $: string; encoded: string; value: object }[] = [];
  for (const value of request.evidence) {
    const row = object(value, "source evidence");
    const reference = object(row.reference, "reference");
    const source = field(object(reference.labels, "source labels").plow_source);
    if (source === "codex_history") {
      codex.push({ $: "InputRow", encoded: JSON.stringify(row), value: wire(row) });
    } else {
      rows.push(evidence(source, row.record));
    }
  }
  const { default: policy } = await import(pathToFileURL(module).href);
  const result = policy.thread_traces(bendList(rows), bendList(codex), from, to, nat(request.observedMs),
    request.partial === true, request.t3Partial === true, request.ciPartial === true);
  process.stdout.write(JSON.stringify(result, serialize) + "\n");
}

type CompileMode = "--compile-thread-trace" | "--compile-transform" | "--compile-overview";

async function compile(directory: string, mode: CompileMode) {
  const { buildPolicies } = await import("../../platform/enablement/bend/compiler.ts");
  switch (mode) {
    case "--compile-thread-trace":
      return buildPolicies(directory, [[new URL("../activity.bend", import.meta.url), "thread-trace.mjs"]]);
    case "--compile-overview":
      return buildPolicies(directory, [[new URL("../overview/overview-v1.bend", import.meta.url), "overview-v1.mjs"]]);
    case "--compile-transform":
      return buildPolicies(directory, [[new URL("../runtime/transform-v1.bend", import.meta.url), "transform-v1.mjs"]]);
  }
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
  if (mode === "--compile-native" && directory && !extra.length) {
    const { buildPolicies } = await import("../../platform/enablement/bend/compiler.ts");
    await buildPolicies(directory, [[new URL("../native/main.bend", import.meta.url), "transform"]], undefined, true);
    return;
  }
  if ((mode === "--compile-transform" || mode === "--compile-overview" || mode === "--compile-thread-trace") && directory && !extra.length) {
    await compile(directory, mode);
    return;
  }
  if (mode !== undefined) throw Error("Expected a compile command with an output directory or a JSON request on stdin");
  const request = object(JSON.parse(readFileSync(0, "utf8")), "request");
  const trace = request.mode === "transform-thread-traces";
  if (!trace && request.mode !== "transform-v1" && request.mode !== "transform-overview-v1") {
    throw Error("Expected transform-v1, transform-overview-v1 or transform-thread-traces mode");
  }
  const overview = request.mode === "transform-overview-v1";
  const configured = trace ? process.env.PLOW_THREAD_TRACE_MODULE : overview ? process.env.PLOW_OVERVIEW_MODULE : process.env.PLOW_TRANSFORM_MODULE;
  const scratch = configured ? undefined : mkdtempSync("/tmp/apparent-dev-plow-policy-");
  try {
    const compileMode = trace ? "--compile-thread-trace" : overview ? "--compile-overview" : "--compile-transform";
    const module = scratch ? (await compile(scratch, compileMode))[0] : configured!;
    if (trace) return await threadTrace(request, module);
    await etl(request, module, overview ? "overview_v1" : "transform_v1");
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
