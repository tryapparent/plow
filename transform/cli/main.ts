import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createInterface } from "node:readline";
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

function evidence(source: string, value: unknown, syntax?: unknown) {
  const row = object(value, "evidence record");
  const run = object(row.run ?? {}, "run");
  const kind = field(row.kind);
  const kinds: Record<string, string[]> = {
    t3_history: ["t3_activity_run", "operation", "t3_ci_link", "t3_pr_link", "t3_human_input", "t3_notification",
      "t3_scheduled_trigger", "t3_agent_handoff", "t3_pr_watch_result"],
    github_history: ["github_actions_attempt", "github_actions_job", "github_actions_step"],
  };
  return {
    $: "Evidence", source,
    kind: kinds[source]?.includes?.(kind) ? (kind === "t3_activity_run" ? "run" : kind) : "",
    id: field(row.eventId ?? run.id),
    thread: field(row.threadKey ?? run.threadId ?? row.threadId),
    run: field(run.id ?? row.t3RunId ?? String(row.runId ?? "")), session: field(run.sessionId ?? row.sessionId ?? row.program),
    group: field(kind === "github_actions_job" ? row.jobName : row.operation ?? row.action ?? String(row.prNumber ?? "")),
    status: kind === "github_actions_job" && row.priorAttemptExecution === true
      ? "prior_attempt_execution" : field(run.status ?? row.conclusion ?? row.status),
    stamp: nat(row.timestampMs ?? run.completedMs), seen: nat(row.observedMs),
    revision: nat(row.revisionMs ?? row.sourceUpdatedMs ?? row.updatedMs ?? row.observedMs),
    first: nat(run.requestedMs ?? row.requestedMs ?? row.createdMs ?? row.oldestSourceMs ?? row.stepNumber),
    start: nat(run.startedMs ?? row.executionStartedMs ?? row.startedMs ?? row.cutoffMs),
    end: nat(run.completedMs ?? row.executionCompletedMs ?? row.completedMs),
    repository: field(row.repository), attempt: String(row.attempt ?? ""),
    sha: field(row.headSha), job: String(row.jobId ?? ""), toolInput: field(row.toolInput),
    command: { $: "ToolEvidence", commandMatch: field(row.commandMatch),
      syntax: wire(kind === "github_actions_step"
        ? { ...object(syntax ?? {}, "step command syntax"), stepName: field(row.stepName), scriptOperation: field(row.scriptOperation), scriptCommands: row.scriptCommands ?? null }
        : syntax ?? null) },
  };
}

function traceWindow(request: Record<string, unknown>) {
  const from = nat(request.windowStartMs);
  const to = nat(request.cutoffMs);
  if (from >= to) throw Error("Expected a bounded thread evidence window");
  return [from, to, nat(request.observedMs)] as const;
}

function compactRow(value: unknown) {
  return { $: "InputRow", encoded: "", value: wire(value) };
}

function traceBatch(request: Record<string, unknown>) {
  if (!Array.isArray(request.evidence)) throw Error("Expected a thread evidence array");
  const rows: ReturnType<typeof evidence>[] = [];
  const codex: ReturnType<typeof compactRow>[] = [];
  for (const value of request.evidence) {
    const row = object(value, "source evidence");
    const reference = object(row.reference, "reference");
    const source = field(object(reference.labels, "source labels").plow_source);
    if (source === "codex_history" || source === "codex_thread_observation") {
      codex.push(compactRow({ reference, record: row.record, syntax: row.syntax ?? null }));
    } else {
      rows.push(evidence(source, row.record, row.syntax));
    }
  }
  return { rows: bendList(rows), codex: bendList(codex), coverage: [
    request.partial === true, request.t3Partial === true, request.ciPartial === true,
  ] as const };
}

async function threadTrace(module: string, request?: Record<string, unknown>, summary = false) {
  const { default: policy } = await import(pathToFileURL(module).href);
  const finish = (state: unknown) => {
    if (summary) return policy.time_finish(state);
    const { publication, diagnostics, fileReads, repositoryRevisits } = policy.trace_report_finish(state);
    return { ...publication, diagnostics, fileReads, repositoryRevisits };
  };
  const start = summary ? policy.time_start : policy.trace_report_start;
  const accept = (state: unknown, frame: Record<string, unknown>) => {
    if (summary && Array.isArray(frame.spendEvidence)) {
      return policy.time_usage(state, bendList(frame.spendEvidence.map(compactRow)), frame.partial === true);
    }
    const { rows, codex, coverage } = traceBatch(frame);
    if (summary) {
      const source = (frame.evidence as unknown[]).map(value => {
        const row = object(value, "source evidence");
        const record = object(row.record, "source record");
        return compactRow({reference: row.reference, record: {
          eventId: record.eventId ?? null, run: {id: object(record.run ?? {}, "run").id ?? null},
          kind: record.kind ?? null, sessionId: record.sessionId ?? null, callId: record.callId ?? null,
          jobName: record.jobName ?? null, stepName: record.stepName ?? null,
          repository: record.repository ?? null, runId: record.runId ?? null,
          attempt: record.attempt ?? null, headSha: record.headSha ?? null,
        }});
      });
      return policy.time_accept(state, rows, codex, ...coverage, bendList(source));
    }
    const diagnostics = Array.isArray(frame.diagnostics)
      ? { $: "Some", value: bendList(frame.diagnostics.map(value => {
        const row = object(value, "trace read diagnostic");
        return { $: "Gap", source: field(row.source), reason: field(row.reason), fromMs: nat(row.fromMs), toMs: nat(row.toMs) };
      })) }
      : { $: "None" };
    return policy.trace_report_accept(state, rows, codex, ...coverage, diagnostics);
  };
  if (request) {
    const state = accept(start(...traceWindow(request)), request);
    process.stdout.write(JSON.stringify(finish(state), serialize) + "\n");
    return;
  }
  let state: unknown;
  let complete = false;
  for await (const line of createInterface({ input: process.stdin, crlfDelay: Infinity })) {
    if (complete) throw Error("Unexpected frame after thread evidence completion");
    const frame = object(JSON.parse(line), "thread evidence frame");
    if (state === undefined) state = start(...traceWindow(frame));
    else if (frame.complete === true) complete = true;
    else state = accept(state, frame);
  }
  if (!complete) throw Error("Incomplete thread evidence stream");
  process.stdout.write(JSON.stringify(finish(state), serialize) + "\n");
}

type CompileMode = "--compile-thread-metadata" | "--compile-ci-verifier" | "--compile-merge-trigger" | "--compile-pr-cycle-time" | "--compile-thread-trace" | "--compile-transform" | "--compile-overview";

async function compile(directory: string, mode: CompileMode) {
  const { buildPolicies } = await import("../../platform/enablement/bend/compiler.ts");
  switch (mode) {
    case "--compile-thread-metadata":
      return buildPolicies(directory, [[new URL("../overview/lifecycle.bend", import.meta.url), "thread-metadata.mjs"]]);
    case "--compile-ci-verifier":
      return buildPolicies(directory, [[new URL("../ci-verifier/publication.bend", import.meta.url), "ci-verifier.mjs"]]);
    case "--compile-merge-trigger":
      return buildPolicies(directory, [[new URL("../overview/delivery-cycle/trigger.bend", import.meta.url), "merge-trigger.mjs"]]);
    case "--compile-thread-trace":
      return buildPolicies(directory, [[new URL("../critical-path/publication.bend", import.meta.url), "thread-trace.mjs"]]);
    case "--compile-overview":
      return buildPolicies(directory, [[new URL("../overview/overview-v1.bend", import.meta.url), "overview-v1.mjs"]]);
    case "--compile-pr-cycle-time":
      return buildPolicies(directory, [[new URL("../overview/pr-cycle-time.bend", import.meta.url), "pr-cycle-time.mjs"]]);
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

async function etl(request: Record<string, unknown>, module: string, entry: "metadata" | "transform_v1" | "overview_v1" | "cycle_time_v1" | "ci_verifier_v1") {
  if (!Array.isArray(request.evidence)) throw Error("Expected an evidence array");
  const { default: policy } = await import(pathToFileURL(module).href);
  const encodeRows = (items: unknown[]) =>
    bendList(items.map(row => ({ $: "InputRow", encoded: JSON.stringify(row), value: wire(row) })));
  const rows = encodeRows(request.evidence);
  const cutoff = nat(request.cutoffMs);
  const args = entry === "metadata" ? [cutoff, rows] : [String(cutoff), request.partial === true, rows];
  if (entry === "cycle_time_v1" || entry === "ci_verifier_v1") args.unshift(String(nat(request.windowStartMs)));
  const cycleArgs = entry === "cycle_time_v1" && request.t3WindowStartMs !== undefined
    ? [...args, String(nat(request.t3WindowStartMs)), request.t3Partial === true] : undefined;
  const report = cycleArgs && Array.isArray(request.usageEvidence)
    ? policy.cycle_time_t3_spend_v1(...cycleArgs, String(nat(request.usageWindowStartMs)), request.usagePartial === true,
      encodeRows(request.usageEvidence))
    : cycleArgs ? policy.cycle_time_t3_v1(...cycleArgs) : policy[entry](...args);
  if (report.$ === "Rejected") throw Error("Invalid Transform cutoff");
  process.stdout.write(JSON.stringify(report, serialize) + "\n");
}

async function mergeTrigger(request: Record<string, unknown>, module: string) {
  const { default: policy } = await import(pathToFileURL(module).href);
  const merges = (values: unknown) => bendList((values as unknown[]).map(value => {
    const row = object(value, "merge");
    return { $: "Merge", repository: field(row.repository), prNumber: field(row.prNumber), mergedMs: nat(row.mergedMs) };
  }));
  const scores = bendList((Array.isArray(request.scores) ? request.scores : []).map(value => {
    const row = object(value, "Plant score");
    const plant = typeof row.plantBps === "number" && Number.isSafeInteger(row.plantBps) &&
      row.plantBps >= 0 && row.plantBps <= 10000 ? { $: "Some", value: row.plantBps } : { $: "None" };
    return { $: "Score", repository: field(row.repository), preceding: field(row.preceding), plant, quality: nat(row.qualityBps) };
  }));
  const decision = policy.trigger(field(request.repository), nat(request.enabledAtMs), nat(request.start),
    nat(request.cutoff), merges(request.seen), bendList(request.remainder as string[]), merges(request.samples),
    scores, request.scoreCovered === true);
  process.stdout.write(JSON.stringify(decision, serialize) + "\n");
}

function serialize(key: string, value: any) {
  if (key === "$" || key === "commandMatch") return undefined;
  if (typeof value === "bigint") return JSON.rawJSON(String(value));
  if (value?.$ === "Decimal") return JSON.rawJSON(value.number);
  if (value?.$ === "None") return null;
  if (value?.$ === "Some") return serialize(key, value.value);
  if (value?.$ === "Con" || value?.$ === "Nil") return array(value, row => row);
  return value;
}

async function withPolicy(mode: CompileMode, configured: string | undefined, run: (module: string) => Promise<void>) {
  const scratch = configured ? undefined : mkdtempSync("/tmp/apparent-dev-plow-policy-");
  try {
    const module = scratch ? (await compile(scratch, mode))[0] : configured!;
    await run(module);
  } finally {
    if (scratch) rmSync(scratch, { recursive: true, force: true });
  }
}

async function main() {
  const [mode, directory, ...extra] = process.argv.slice(2);
  if ((mode === "--compile-native" || mode === "--compile-native-source") && directory && !extra.length) {
    const { buildPolicies } = await import("../../platform/enablement/bend/compiler.ts");
    const sourceOnly = mode === "--compile-native-source";
    await buildPolicies(directory, [[new URL("../native/main.bend", import.meta.url), sourceOnly ? "policy.c" : "transform"]],
      undefined, sourceOnly ? "source" : true);
    return;
  }
  if (mode === "--link-native" && directory && !extra.length) {
    const { linkNativePolicy } = await import("../../platform/enablement/bend/compiler.ts");
    linkNativePolicy(directory, "policy.c", "transform");
    return;
  }
  if ((mode === "--compile-thread-metadata" || mode === "--compile-ci-verifier" || mode === "--compile-merge-trigger" || mode === "--compile-pr-cycle-time" || mode === "--compile-transform" || mode === "--compile-overview" || mode === "--compile-thread-trace") && directory && !extra.length) {
    await compile(directory, mode);
    return;
  }
  if ((mode === "--thread-trace-stream" || mode === "--critical-path-summary-stream") && directory === undefined) {
    return withPolicy("--compile-thread-trace", process.env.PLOW_THREAD_TRACE_MODULE,
      module => threadTrace(module, undefined, mode === "--critical-path-summary-stream"));
  }
  if (mode !== undefined) throw Error("Expected a compile command with an output directory or a JSON request on stdin");
  const request = object(JSON.parse(readFileSync(0, "utf8")), "request");
  const trace = request.mode === "transform-thread-traces";
  const cycle = request.mode === "transform-pr-cycle-time-v1";
  if (request.mode === "transform-thread-metadata") {
    return withPolicy("--compile-thread-metadata", process.env.PLOW_THREAD_METADATA_MODULE, module => etl(request, module, "metadata"));
  }
  if (request.mode === "transform-ci-verifier-v1") {
    return withPolicy("--compile-ci-verifier", process.env.PLOW_CI_VERIFIER_MODULE, module => etl(request, module, "ci_verifier_v1"));
  }
  if (request.mode === "transform-merge-trigger") {
    return withPolicy("--compile-merge-trigger", process.env.PLOW_MERGE_TRIGGER_MODULE, module => mergeTrigger(request, module));
  }
  if (!trace && !cycle && request.mode !== "transform-v1" && request.mode !== "transform-overview-v1") {
    throw Error("Expected a supported Transform mode");
  }
  const overview = request.mode === "transform-overview-v1";
  if (cycle) return withPolicy("--compile-pr-cycle-time", undefined, module => etl(request, module, "cycle_time_v1"));
  const configured = trace ? process.env.PLOW_THREAD_TRACE_MODULE : overview ? process.env.PLOW_OVERVIEW_MODULE : process.env.PLOW_TRANSFORM_MODULE;
  const compileMode = trace ? "--compile-thread-trace" : overview ? "--compile-overview" : "--compile-transform";
  return withPolicy(compileMode, configured, module => trace
    ? threadTrace(module, request)
    : etl(request, module, overview ? "overview_v1" : "transform_v1"));
}

try {
  await main();
} catch (error) {
  process.stderr.write(`${error instanceof Error ? error.message : String(error)}\n`);
  process.exitCode = 1;
}
