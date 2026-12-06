import { execFile } from "node:child_process";
import { readFileSync } from "node:fs";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { gzipSync, gunzipSync } from "node:zlib";
import type { Evidence, readThreadTraceHours } from "../../extract/loki.ts";
import { criticalPathStageTimeoutMs } from "./critical-path-limits.ts";
import { packCycleRunReceipts } from "./pr-cycle/wire.ts";

const threadTraceOutputLimit = 32 * 1024 * 1024;
const detailedTraceOutputLimit = 64 * 1024 * 1024;
const spendOutputLimit = 64 * 1024 * 1024;

function stage(program: string, args: string[], input: string | AsyncIterable<string>, env = process.env,
    maxBuffer = 16 * 1024 * 1024, timeout = typeof input === "string" ? 120_000 : 225_000): Promise<unknown> {
  return new Promise((resolve, reject) => {
    let inputError: Error | undefined;
    let sourceError: unknown;
    const child = execFile(program, args, {
      env, encoding: "utf8", maxBuffer, timeout,
    }, (error, output) => {
      if (sourceError !== undefined) {
        reject(sourceError);
        return;
      }
      if (error) {
        const status = error.killed && error.signal === "SIGTERM"
          ? `time limit ${timeout} ms` : error.signal ?? error.code ?? "unknown";
        reject(Error(`Stage process failed (${status})`));
        return;
      }
      if (inputError) {
        reject(inputError);
        return;
      }
      try { resolve(JSON.parse(output)); }
      catch { reject(Error("Stage returned an invalid JSON receipt")); }
    });
    if (typeof input === "string") {
      child.stdin!.on("error", error => { inputError = error; });
      child.stdin!.end(input);
    } else {
      async function* frames(stream: AsyncIterable<string>) {
        try { yield* stream; }
        catch (error) { sourceError = error; throw error; }
      }
      void pipeline(Readable.from(frames(input)), child.stdin!).catch(error => {
        inputError = error;
      });
    }
  });
}

function runTransform(payload: unknown, maxBuffer?: number, timeout?: number) {
  const binary = process.env.PLOW_TRANSFORM_BINARY;
  const input = JSON.stringify(payload);
  return binary
    ? stage(binary, [], input, process.env, maxBuffer, timeout)
    : stage(process.execPath, ["transform/cli/main.ts"], input, process.env, maxBuffer, timeout);
}

export function transform(cutoffMs: number, result: { evidence: unknown[]; partial: boolean },
    mode: "transform-v1" | "transform-overview-v1" = "transform-v1") {
  return runTransform({
    mode,
    cutoffMs,
    evidence: result.evidence,
    partial: result.partial,
  });
}

export function transformThreadMetadata(cutoffMs: number, result: { evidence: unknown[] }) {
  return stage(process.execPath, ["transform/cli/main.ts"], JSON.stringify({
    mode: "transform-thread-metadata", cutoffMs, evidence: result.evidence,
  }));
}

type CycleSlice = { evidence: Pick<Evidence, "reference" | "record">[]; partial: boolean };

function cycleInput(slices: CycleSlice[], { maxBytes = 16 * 1024 * 1024, packRuns = false } = {}): CycleSlice {
  const evidence: CycleSlice["evidence"] = [];
  let bytes = 0;
  for (const slice of slices) {
    for (const row of packRuns ? packCycleRunReceipts(slice.evidence) : slice.evidence) {
      bytes += Buffer.byteLength(JSON.stringify(row)) + 1;
      if (bytes > maxBytes) return { evidence, partial: true };
      evidence.push(row);
    }
  }
  return { evidence, partial: slices.some(slice => slice.partial) };
}

export function transformPullRequestCycleTime(windowStartMs: number, cutoffMs: number,
    merges: CycleSlice[], links: CycleSlice[], threads: CycleSlice[], usage?: CycleSlice[],
    recovery: CycleSlice[] = [], completions: CycleSlice[] = [], runRecovery: CycleSlice[] = []) {
  const merged = cycleInput(merges);
  const associations = cycleInput(links.toReversed());
  // Distinct run and trigger revisions retain their clocks for reconciliation.
  const lifecycle = cycleInput(threads.toReversed(), { maxBytes: 64 * 1024 * 1024, packRuns: true });
  // Supplemental reads get a separate budget so they cannot evict the clocks
  // and lifecycle evidence that the first Transform pass already accepted.
  const recovered = cycleInput(recovery.toReversed(), { packRuns: true });
  const completed = cycleInput(completions.toReversed(), { packRuns: true });
  const recoveredRuns = cycleInput(runRecovery.toReversed(), { packRuns: true });
  return runTransform({ mode: "transform-pr-cycle-time-v1", windowStartMs, cutoffMs,
    evidence: merged.evidence.concat(associations.evidence, lifecycle.evidence, recovered.evidence, completed.evidence, recoveredRuns.evidence),
    partial: merged.partial, t3WindowStartMs: windowStartMs,
    t3Partial: associations.partial || lifecycle.partial || recovered.partial || completed.partial || recoveredRuns.partial,
    ...(usage && { usageWindowStartMs: windowStartMs, usagePartial: usage.some(slice => slice.partial),
      usageEvidence: usage.toReversed().flatMap(slice => slice.evidence.map(spendReceipt)) }) });
}

export function transformCiVerifier(windowStartMs: number, cutoffMs: number, slice: { evidence: unknown[]; partial: boolean }) {
  return stage(process.execPath, ["transform/cli/main.ts"], JSON.stringify({
    mode: "transform-ci-verifier-v1", windowStartMs, cutoffMs, ...slice,
  }));
}

type Merge = { repository: string; prNumber: string; mergedMs: number };
export type PlantScore = { repository: string; preceding: string; plantBps: number | null; qualityBps: number };
export type MergeDestination = "codex" | "webhook";
export type MergeTriggerScan = { repository: string; enabledAtMs: number; start: number; cutoff: number; samples: Merge[];
  scores?: PlantScore[]; scoreCovered?: boolean; destination?: MergeDestination };
type MergeTriggerDecision = { seen: Merge[]; remainder: string[]; batches: string[][] };

export function transformMergeTrigger(scan: MergeTriggerScan, previous: Pick<MergeTriggerDecision, "seen" | "remainder">) {
  return stage(process.execPath, ["transform/cli/main.ts"], JSON.stringify({
    mode: "transform-merge-trigger", ...scan, ...previous,
  })) as Promise<MergeTriggerDecision>;
}

export type NativeMergeRecovery = {
  status: "unavailable" | "missing" | "ambiguous" | "admitted" | "completed" | "interrupted" | "failed";
  turnId: string | null;
  submissionEventId: string | null;
  submittedMs: number | null;
  terminalEventId: string | null;
  finishedMs: number | null;
};

export function transformNativeMergeRecovery(input: { scope: string; sessionId: string; batchId: string;
    windowStartMs: number; cutoffMs: number; evidence: unknown[]; partial: boolean }) {
  return stage(process.execPath, ["transform/cli/main.ts"], JSON.stringify({
    mode: "recover-native-merge-dispatch", ...input,
  })) as Promise<NativeMergeRecovery>;
}

type SpendSlice = { evidence: Pick<Evidence, "reference" | "record">[]; partial: boolean };

function spendReceipt({ reference, record }: SpendSlice["evidence"][number]) {
  const supplemental = [record.retractedSha256, record.correctedSessionId, record.toolInputRevision, record.compactionResetMs, record.chargeMs, record.chargeSha256,
    record.priorUsageMs, record.priorUsageSha256, record.priorCumulative];
  while (supplemental.length && supplemental.at(-1) == null) supplemental.pop();
  return [
    reference.version, reference.labels.plow_hour, reference.timestampNs, reference.lineSha256,
    [record.kind, record.sessionId, record.eventId, record.timestampMs, record.callId, record.turnId,
      record.toolName, record.toolInput, record.provider, record.model, record.lastIncludesReasoning,
      record.forkedFromSessionId, record.last, record.cumulative, record.githubRunLookup, record.spendCommands, record.nestedOperations,
      ...supplemental],
  ];
}

export function spendInput(windowStartMs: number, cutoffMs: number, slices: SpendSlice[], ciRetries?: SpendSlice) {
  return { mode: "transform-spend-v2", windowStartMs, cutoffMs, partial: slices.some(slice => slice.partial),
    ...(ciRetries && {
      ciEvidence: ciRetries.evidence, ciRetriesPartial: ciRetries.partial, retryInvestigationEvidence: true,
      retryTargetPartial: slices.some(slice => slice.evidence.some(({ record }) => record.retryTargetPartial === true)),
    }),
    evidence: slices.flatMap(slice => slice.evidence.map(spendReceipt)),
  };
}

type Recovery = { runId: string };
type PreparedSpend = {
  windowStartMs: number;
  cutoffMs: number;
  partial: boolean;
  unresolvedReceipts: number;
  samples: unknown[];
  summary: { ciRecoveryEvidence?: Recovery[]; ciRecoveryChildren?: unknown; operationHistory?: unknown };
};

export async function transformSpend(windowStartMs: number, cutoffMs: number, slices: SpendSlice[], ciRetries: SpendSlice,
    readChildren: (runIds: string[]) => Promise<SpendSlice>,
    readOperationHistory: () => Promise<{ start: number; slices: SpendSlice[] }>) {
  const prepared = await runTransform(spendInput(windowStartMs, cutoffMs, slices, ciRetries), spendOutputLimit) as PreparedSpend;
  try {
    const { start, slices: older } = await readOperationHistory();
    const history = await runTransform(spendInput(start, windowStartMs, older), spendOutputLimit) as PreparedSpend;
    prepared.summary.operationHistory = {
      windowStartMs: history.windowStartMs, cutoffMs: history.cutoffMs, partial: history.partial,
      unresolvedReceipts: history.unresolvedReceipts,
      samples: history.samples,
    };
  } catch {
    console.warn("Older operation spend evidence is unavailable at cutoff", cutoffMs);
  }
  const targets = prepared.summary.ciRecoveryEvidence?.slice(0, 24) ?? [];
  if (targets.length) {
    try {
      const { evidence, partial } = await readChildren(targets.map(({ runId }) => runId));
      prepared.summary.ciRecoveryChildren = await runTransform({
        mode: "transform-spend-child-evidence", evidence, ciEvidence: targets, partial,
      }, undefined, 15_000);
    } catch {
      prepared.summary.ciRecoveryChildren = [];
    }
  }
  const payload = JSON.stringify(prepared);
  if (Buffer.byteLength(payload) <= spendOutputLimit) return gzipSync(payload).toString("base64");
  delete prepared.summary.operationHistory;
  const dailyPayload = JSON.stringify(prepared);
  if (Buffer.byteLength(dailyPayload) <= spendOutputLimit) return gzipSync(dailyPayload).toString("base64");
  delete prepared.summary.ciRecoveryChildren;
  return gzipSync(JSON.stringify(prepared)).toString("base64");
}

function prepareThreadTraces(cutoffMs: number, windowStartMs: number, observedMs: number,
    hours: ReturnType<typeof readThreadTraceHours>, spending?: {evidence: unknown[]; partial: boolean}) {
  async function* frames() {
    yield JSON.stringify({ cutoffMs, windowStartMs, observedMs }) + "\n";
    for await (const hour of hours) yield JSON.stringify(hour) + "\n";
    if (spending) yield JSON.stringify({ spendEvidence: spending.evidence, partial: spending.partial }) + "\n";
    yield '{"complete":true}\n';
  }
  const args = spending
    ? ["--max-old-space-size=7168", "transform/cli/main.ts", "--critical-path-summary-stream"]
    : ["transform/cli/main.ts", "--thread-trace-stream"];
  return stage(process.execPath, args, frames(), process.env,
    spending ? threadTraceOutputLimit : detailedTraceOutputLimit,
    spending ? criticalPathStageTimeoutMs : undefined);
}

export async function transformThreadTraces(cutoffMs: number, windowStartMs: number, observedMs: number,
    hours: ReturnType<typeof readThreadTraceHours>, spending: {evidence: unknown[]; partial: boolean}) {
  const prepared = await prepareThreadTraces(cutoffMs, windowStartMs, observedMs, hours, spending);
  return gzipSync(JSON.stringify(prepared)).toString("base64");
}

export async function prepareAndPublishThreadTraces(cutoffMs: number, windowStartMs: number, observedMs: number,
    hours: () => ReturnType<typeof readThreadTraceHours>) {
  // A retry after a committed transaction can return its receipt without reading Loki again.
  const receipt = await publish("read-thread-trace-receipt", { cutoffMs });
  if (receipt !== null) return receipt;
  const prepared = await prepareThreadTraces(cutoffMs, windowStartMs, observedMs, hours());
  return publish("publish-thread-traces", prepared);
}

export function publishThreadTraces(compressed: string, summary = false) {
  const prepared = gunzipSync(Buffer.from(compressed, "base64"), { maxOutputLength: threadTraceOutputLimit });
  return publish(summary ? "publish-critical-path-summary" : "publish-thread-traces", JSON.parse(prepared.toString("utf8")));
}

export function publishSpend(compressed: string) {
  const prepared = gunzipSync(Buffer.from(compressed, "base64"), { maxOutputLength: spendOutputLimit });
  return publish("publish-spend", JSON.parse(prepared.toString("utf8")));
}

export async function publishOperationSpend() {
  const input = await publish("read-operation-spend", {});
  if (input === null) return { published: false };
  return publish("publish-operation-spend", await runTransform(input));
}

export function publish(operation: "publish-ci-verifier" | "upsert" | "publish" | "publish-overview" | "publish-spend" | "read-operation-spend" | "publish-operation-spend" | "publish-thread-traces" | "read-thread-trace-receipt" | "publish-thread-metadata" | "publish-critical-path-summary" | "publish-pr-cycle-time", prepared: unknown) {
  const passwordFile = process.env.PLOW_ETL_WRITER_PASSWORD_FILE;
  const env = passwordFile
    ? { ...process.env, PGPASSWORD: readFileSync(passwordFile, "utf8").trimEnd() }
    : process.env;
  return stage(process.execPath, ["load/postgres/publish.ts", operation], JSON.stringify(prepared), env);
}
