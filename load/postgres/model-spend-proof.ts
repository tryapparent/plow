import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { read, receipt } from "./fixture-client.ts";

export function verifyModelSpend(previous: { cutoffMs: number; summary: object; pricingRevision: string; attributionRevision: string }) {
  const cutoffMs = previous.cutoffMs + 2;
  const windowStartMs = cutoffMs - 86400000;
  const responseMs = windowStartMs - 800;
  const timestampMs = responseMs + 200;
  const sourceResponse = { version: 1, plowSource: "codex_history", lineSha256: "model-response-fixture",
    timestampNs: String(BigInt(responseMs) * 1000000n) };
  const threadKey = "codex:fixture:model-session", runKey = "run:model", sessionId = "model-session";
  const eventId = "model-usage", estimatedUsdNano = 14721;
  const modelReceipt = { sessionId, eventId, timestampMs, estimatedUsdNano, status: "estimated", usageGap: false, sourceResponse };
  const compactionMs = timestampMs - 20;
  const compactionSource = {...sourceResponse,kind:"context_compaction",lineSha256:"compaction-fixture",
    timestampNs:String(BigInt(compactionMs)*1000000n)};
  const compactionReceipt = {...modelReceipt,eventId:"codex-compaction:fixture",timestampMs:compactionMs,
    estimatedUsdNano:2750,sourceResponse:compactionSource};
  const providerMs = windowStartMs + 10;
  const lateMs = windowStartMs + 20;
  const mergedMs = windowStartMs + 15;
  const invocationId = "merge-call";
  const callMs = windowStartMs+5;
  const spanId = "codex:"+sessionId.length+":"+sessionId+invocationId;
  const spanFingerprint = createHash("sha256").update(spanId).digest("hex").slice(0, 16);
  const sourceCharge = {...sourceResponse,lineSha256:"late-legacy-fixture",timestampNs:String(BigInt(providerMs)*1000000n)};
  const sourceAction = {invocationId,reference:{...sourceResponse,timestampNs:String(BigInt(callMs)*1000000n)}};
  const lateCharge = {sessionId,eventId:"late-usage",timestampMs:lateMs,estimatedUsdNano:4000,status:"estimated",
    usageGap:false,sourceCharge,sourceAction};
  const run = { threadKey, runKey, sessionId, startMs: responseMs - 50, endMs: windowStartMs + 50, complete: true };
  const trace = { version: 1, cutoffMs, windowStartMs: cutoffMs - 172800000, partial: false, ciPartial: false,
    unlinkedCodex: 0, runBindings: [run], threads: [{ threadKey, unknown: 0, spans: [
      { id: runKey, parent: "", name: "Agent run", source: "codex_history", evidenceId: "model-run", status: "completed",
        start: run.startMs, end: run.endMs, url: "" },
      { id: spanId, parent:runKey, name:"Merge pull request", source:"codex_history", evidenceId:invocationId, status:"",
        start:callMs,end:windowStartMs+24,url:"" },
    ], criticalPath: [{ classification: "tool_call", spanId, start: callMs, end: windowStartMs + 24 }] }] };
  const spend = { ...previous, cutoffMs, windowStartMs, partial: false, unresolvedReceipts: 0, samples: [lateCharge],
    summary: { ...previous.summary, operationHistory: { windowStartMs: trace.windowStartMs, cutoffMs: windowStartMs,
      partial: false, unresolvedReceipts: 0, samples: [modelReceipt,compactionReceipt] } } };
  const publishedTrace = receipt(trace, "publish-thread-traces");
  assert.deepEqual(receipt(trace, "publish-thread-traces"), publishedTrace);
  receipt(spend);
  const request = receipt({}, "read-operation-spend");
  assert.deepEqual(request.runBindings, [run]);
  assert.deepEqual(request.modelReceipts.toSorted((a, b) => a.timestampMs - b.timestampMs), [
    {...compactionReceipt,responseMs:compactionMs,hasAction:false},{...modelReceipt,responseMs,hasAction:false},
    {sessionId,eventId:lateCharge.eventId,timestampMs:lateMs,estimatedUsdNano:lateCharge.estimatedUsdNano,
      responseMs:null,status:"estimated",usageGap:false,hasAction:true,sourceResponse:null,chargeMs:providerMs,sourceCharge},
  ]);
  assert.equal(request.modelWindowStartMs, trace.windowStartMs);
  assert.equal(request.comparisonWindowStartMs, windowStartMs);
  assert.equal(read("SELECT count(*) FROM plow_read.operation_model_spend"), "0");

  const prepared = { traceCutoffMs: cutoffMs, spendCutoffMs: cutoffMs, modelAllocations: [
    { threadKey, runKey, sessionId, eventId, timestampMs, estimatedUsdNano, responseMs,
      operation: "Model response", sourceResponse },
    {...compactionReceipt,threadKey,runKey,operation:"Context compaction",responseMs:compactionMs},
  ], chargeClocks:[{threadKey,runKey,sessionId,eventId:lateCharge.eventId,timestampMs:lateMs,chargeMs:providerMs,sourceCharge}] };
  assert.deepEqual(receipt(prepared, "publish-operation-spend"), { published: true });
  assert.deepEqual(receipt(prepared, "publish-operation-spend"), { published: false });
  assert.equal(read(`SELECT concat_ws('|', event_id, thread_key, run_key, operation, estimated_usd_nano)
    FROM plow_read.span_operation_spend_allocated WHERE operation IS NOT NULL ORDER BY event_id`),
  "codex-compaction:fixture|codex:fixture:model-session|run:model|Context compaction|2750\nlate-usage|codex:fixture:model-session|run:model|Merge pull request|4000\nmodel-usage|codex:fixture:model-session|run:model|Model response|14721");
  assert.equal(read(`SELECT concat_ws('|', count(*), sum(estimated_usd_nano))
    FROM plow_read.span_operation_spend WHERE event_id = 'model-usage'`), "1|14721");
  assert.equal(read(`SELECT "sourceResponse"->>'lineSha256' FROM plow_read.operation_model_spend
    WHERE "eventId"='model-usage'`), sourceResponse.lineSha256);

  assert.equal(read("SELECT timestamp_ms || '|' || attribution_ms FROM plow_read.span_operation_spend_allocated WHERE event_id='late-usage'"),
    [lateMs,providerMs].join("|"));
  const repository = "fixture/model-response-spend";
  receipt({ cutoffMs: cutoffMs + 2, partial: false,
    days: Array.from({length: 28}, (_, day) => ({dayMs: 1795996800000 - day * 86400000, mergedCount: 0, sampleCount: 0})),
    deliveryCycle: {
      samples: [{ repository, prNumber: "1", openedMs: responseMs, startedMs: run.startMs, mergedMs,
        threadKey, spendStatus: "ambiguous", sequentialSpendCoverage: "sequential-estimate",
        sequentialSpendUsdNano: estimatedUsdNano+compactionReceipt.estimatedUsdNano+lateCharge.estimatedUsdNano, sequentialPricedRequests: 3 }],
      overviewSamples: [{ repository, prNumber: "1", rank: 1, startMs: run.startMs }],
    },
  }, "publish-pr-cycle-time");
  const coverage = "SELECT complete_spend FROM plow_read.pr_overview_spend_coverage('fixture/model-response-spend','50')";
  assert.equal(read(coverage), "t");
  assert.equal(read(`SELECT amount FROM plow_read.pr_overview_operations('${repository}','50','spend')
    WHERE operation='Merge pull request'`), String(lateCharge.estimatedUsdNano));
  assert.equal(read(`SELECT concat_ws('|', "Credited time", round(("Estimated API cost" * 1000000000)::numeric), "_span")
    FROM plow_read.operation_span_details(${callMs},${mergedMs},'${threadKey}','${threadKey}|${runKey}','Merge pull request')`),
  [mergedMs - callMs, lateCharge.estimatedUsdNano, spanFingerprint].join("|"));

  receipt({ ...spend, cutoffMs: cutoffMs + 1, windowStartMs: windowStartMs + 1, partial: true });
  assert.equal(read("SELECT count(*) FROM plow_read.operation_model_spend"), "0");
  assert.equal(read(coverage), "f");
}
