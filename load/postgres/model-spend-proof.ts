import assert from "node:assert/strict";
import { read, receipt } from "./fixture-client.ts";

export function verifyModelSpend(previous: { cutoffMs: number; summary: object; pricingRevision: string; attributionRevision: string }) {
  const cutoffMs = previous.cutoffMs + 2;
  const windowStartMs = cutoffMs - 86400000;
  const responseMs = windowStartMs - 800;
  const timestampMs = responseMs + 200;
  const sourceResponse = { version: 1, plowSource: "codex_history", lineSha256: "model-response-fixture",
    timestampNs: String(BigInt(responseMs) * 1000000n) };
  const threadKey = "fixture:model-operation", runKey = "run:model", sessionId = "model-session";
  const eventId = "model-usage", estimatedUsdNano = 14721;
  const modelReceipt = { sessionId, eventId, timestampMs, estimatedUsdNano, status: "estimated", usageGap: false, sourceResponse };
  const compactionMs = timestampMs - 20;
  const compactionSource = {...sourceResponse,kind:"context_compaction",lineSha256:"compaction-fixture",
    timestampNs:String(BigInt(compactionMs)*1000000n)};
  const compactionReceipt = {...modelReceipt,eventId:"codex-compaction:fixture",timestampMs:compactionMs,
    estimatedUsdNano:2750,sourceResponse:compactionSource};
  const run = { threadKey, runKey, sessionId, startMs: responseMs - 50, endMs: timestampMs + 50, complete: true };
  const trace = { version: 1, cutoffMs, windowStartMs: cutoffMs - 172800000, partial: false, ciPartial: false,
    unlinkedCodex: 0, runBindings: [run], threads: [{ threadKey, unknown: 0, spans: [
      { id: runKey, parent: "", name: "Agent run", source: "t3_history", evidenceId: "model-run", status: "completed",
        start: run.startMs, end: run.endMs, url: "" },
    ] }] };
  const spend = { ...previous, cutoffMs, windowStartMs, partial: false, unresolvedReceipts: 0, samples: [],
    summary: { ...previous.summary, operationHistory: { windowStartMs: trace.windowStartMs, cutoffMs: windowStartMs,
      partial: false, unresolvedReceipts: 0, samples: [modelReceipt,compactionReceipt] } } };
  const publishedTrace = receipt(trace, "publish-thread-traces");
  assert.deepEqual(receipt(trace, "publish-thread-traces"), publishedTrace);
  receipt(spend);
  const request = receipt({}, "read-operation-spend");
  assert.deepEqual(request.runBindings, [run]);
  assert.deepEqual(request.modelReceipts.toSorted((a, b) => a.timestampMs - b.timestampMs), [
    {...compactionReceipt,responseMs:compactionMs,hasAction:false},{...modelReceipt,responseMs,hasAction:false},
  ]);
  assert.equal(request.modelWindowStartMs, trace.windowStartMs);
  assert.equal(request.comparisonWindowStartMs, windowStartMs);
  assert.equal(read("SELECT count(*) FROM plow_read.operation_model_spend"), "0");

  const prepared = { traceCutoffMs: cutoffMs, spendCutoffMs: cutoffMs, modelAllocations: [
    { threadKey, runKey, sessionId, eventId, timestampMs, estimatedUsdNano, responseMs,
      operation: "Model response", sourceResponse },
    {...compactionReceipt,threadKey,runKey,operation:"Context compaction",responseMs:compactionMs},
  ] };
  assert.deepEqual(receipt(prepared, "publish-operation-spend"), { published: true });
  assert.deepEqual(receipt(prepared, "publish-operation-spend"), { published: false });
  assert.equal(read(`SELECT concat_ws('|', event_id, thread_key, run_key, operation, estimated_usd_nano)
    FROM plow_read.span_operation_spend_allocated WHERE operation IS NOT NULL ORDER BY event_id`),
  "codex-compaction:fixture|fixture:model-operation|run:model|Context compaction|2750\nmodel-usage|fixture:model-operation|run:model|Model response|14721");
  assert.equal(read(`SELECT concat_ws('|', count(*), sum(estimated_usd_nano))
    FROM plow_read.span_operation_spend WHERE event_id = 'model-usage'`), "1|14721");
  assert.equal(read(`SELECT "sourceResponse"->>'lineSha256' FROM plow_read.operation_model_spend
    WHERE "eventId"='model-usage'`), sourceResponse.lineSha256);

  const repository = "fixture/model-response-spend";
  receipt({ cutoffMs: cutoffMs + 2, partial: false,
    days: Array.from({length: 28}, (_, day) => ({dayMs: 1795996800000 - day * 86400000, mergedCount: 0, sampleCount: 0})),
    deliveryCycle: {
      samples: [{ repository, prNumber: "1", openedMs: responseMs, startedMs: run.startMs, mergedMs: run.endMs,
        threadKey, spendStatus: "ambiguous", sequentialSpendCoverage: "sequential-estimate",
        sequentialSpendUsdNano: estimatedUsdNano+compactionReceipt.estimatedUsdNano, sequentialPricedRequests: 2 }],
      overviewSamples: [{ repository, prNumber: "1", rank: 1, startMs: run.startMs }],
    },
  }, "publish-pr-cycle-time");
  const coverage = "SELECT complete_spend FROM plow_read.pr_overview_spend_coverage('fixture/model-response-spend','50')";
  assert.equal(read(coverage), "t");

  receipt({ ...spend, cutoffMs: cutoffMs + 1, windowStartMs: windowStartMs + 1, partial: true });
  assert.equal(read("SELECT count(*) FROM plow_read.operation_model_spend"), "0");
  assert.equal(read(coverage), "f");
}
