import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { read, receipt } from "./fixture-client.ts";

type SpendFixture = {
  cutoffMs: number;
  pricingRevision: string;
  attributionRevision: string;
  summary: object;
  samples: object[];
};

export function verifyHistoricalOperationSpend(batch: SpendFixture) {
  const extendedCutoff = batch.cutoffMs + 3;
  const extendedStart = extendedCutoff - 86400000;
  const historicalSession = "historical-session";
  const actionStart = extendedStart - 1000;
  const usageAt = extendedStart - 1;
  const historicalAction = {
    invocationId:"historical-call",
    reference:{plowSource:"codex_history",timestampNs:String(BigInt(actionStart)*1000000n)},
  };
  const unrelatedReceipts = Array.from({length: 5300}, (_, index) => {
    const eventId = createHash("sha256").update(String(index)).digest("hex");
    return {...batch.samples[0], sessionId: "unrelated-session", eventId,
      timestampMs: actionStart - index - 1, reference: {lineSha256: eventId}};
  });
  const history = {
    windowStartMs: extendedCutoff - 172800000, cutoffMs: extendedStart, partial: false, unresolvedReceipts: 0,
    samples: [
      {...batch.samples[0], eventId:"on-boundary", timestampMs:extendedStart},
      {...batch.samples[0], sessionId:historicalSession, eventId:"historical-usage", timestampMs:usageAt,
        sourceAction:historicalAction},
      ...unrelatedReceipts,
    ],
  };
  const extended = {...batch, cutoffMs:extendedCutoff, windowStartMs:extendedStart,
    summary: {...batch.summary, operationHistory: history}};
  const extendedReceipt = receipt(extended);
  assert.deepEqual(receipt(extended), extendedReceipt);
  assert.equal(read(`
    SELECT history.window_start_ms = daily.window_start_ms - 86400000 AND history.cutoff_ms = daily.cutoff_ms
    FROM plow_read.operation_spend_publication history JOIN plow_read.spend_latest daily USING (cutoff_ms)
  `), "t");
  assert.equal(read("SELECT event_id FROM plow_read.spend_receipts"), "usage-fixture");
  assert.equal(read("SELECT count(*) FROM plow_read.operation_spend_receipts"), String(unrelatedReceipts.length + 2));
  assert.equal(read(`SELECT event_id FROM plow_read.operation_spend_receipts
    WHERE session_id <> 'unrelated-session' ORDER BY timestamp_ms`),
    "historical-usage\nusage-fixture");
  assert.equal(read("SELECT totals->>'estimatedUsdNano' FROM plow_read.spend_latest"), "310000");
  const historicalThread = "codex:fixture:historical-session";
  const runKey = "run:historical";
  const sharedCall = `codex:${historicalSession.length}:${historicalSession}historical-call`;
  const directCall = `codex:${historicalSession.length}:${historicalSession}direct-call`;
  receipt({version:1,windowStartMs:history.windowStartMs,cutoffMs:extendedCutoff,partial:false,ciPartial:false,
    unlinkedCodex:0,threads:[{threadKey:historicalThread,unknown:0,spans:[
      {id:runKey,parent:"",name:"Agent run",source:"codex_history",evidenceId:"historical-run",
        status:"completed",start:actionStart-1,end:usageAt+20,url:""},
      {id:sharedCall,parent:runKey,
        name:"Historical search",source:"codex_history",evidenceId:"historical-call",
        status:"",start:actionStart,end:actionStart+500,url:"",
        toolName:"exec",toolInput:"Shared PR targets and other work: fixture/operation-spend#1,fixture/operation-spend#2"},
      {id:directCall,parent:runKey,name:"PR inspection",source:"codex_history",evidenceId:"direct-call",
        status:"",start:actionStart+600,end:actionStart+750,url:"",
        toolName:"exec",toolInput:"PR target: fixture/operation-spend#2"},
    ],criticalPath:[
      {classification:"command_execution",start:actionStart,end:actionStart+500,spanId:sharedCall,operation:"Historical search"},
      {classification:"command_execution",start:actionStart+600,end:actionStart+750,spanId:directCall,operation:"PR inspection"},
    ]}]}, "publish-thread-traces");
  assert.equal(read(`
    SELECT concat_ws('|', event_id, thread_key, run_key, operation, estimated_usd_nano)
    FROM plow_read.span_operation_spend_allocated WHERE event_id='historical-usage'
  `), "historical-usage|codex:fixture:historical-session|run:historical|Historical search|310000");
  assert.equal(read(`
    SELECT concat_ws('|', estimated_usd_nano, priced_requests, unpriced_requests, ambiguous_receipts)
    FROM plow_read.thread_run_spend
    WHERE thread_key='codex:fixture:historical-session' AND run_key='run:historical'
  `), "310000|1|0|0");
  assert.equal(read(`
    SELECT concat_ws('|',ownership,array_to_string(pr_targets,','),has_unscoped_work,credited_ms,
      coalesce(estimated_usd_nano::text,'unknown'),jsonb_array_length(charge_receipts))
    FROM plow_read.pr_operation_ownership('fixture/operation-spend',${actionStart+50},${usageAt+1})
    ORDER BY started_ms
  `), ["shared|fixture/operation-spend#1,fixture/operation-spend#2|t|450|310000|1",
    "direct|fixture/operation-spend#2|f|150|unknown|0"].join("\n"));
  assert.equal(read(`
    SELECT count(*) FROM plow_read.pr_operation_ownership('fixture/unrelated',${actionStart},${usageAt+1})
  `), "0");
  const repository = "fixture/operation-spend";
  const sequentialSample = {
    repository, prNumber:"1", openedMs:actionStart+500, startedMs:actionStart-10000, mergedMs:usageAt+20,
    threadKey:historicalThread, spendStatus:"ambiguous", sequentialSpendUsdNano:310000,
  };
  const scenarios = [
    {coverage:"sequential-estimate", priced:1, expected:"true"},
    {coverage:"sequential-estimate", priced:2, expected:"false"},
    {coverage:"partial-sequential-estimate", priced:1, expected:"false"},
    {coverage:"sequential-estimate", expected:"false"},
  ];
  const otherPrs = Array.from({length: 59}, (_, index) => {
    const prNumber = String(index + 2);
    return {
      cycle: {...sequentialSample, prNumber, mergedMs: sequentialSample.mergedMs - index - 1},
      overview: {repository, prNumber, rank: index + 2},
    };
  });
  for (const [i, {coverage, priced,expected}] of scenarios.entries()) {
    receipt({cutoffMs:extendedCutoff+i,partial:false,
      days:Array.from({length:28},(_,day)=>({dayMs:1795996800000-day*86400000,mergedCount:0,sampleCount:0})),
      deliveryCycle:{
        samples:[{...sequentialSample,sequentialSpendCoverage:coverage,sequentialPricedRequests:priced},
          ...otherPrs.map(pr => pr.cycle)],
        overviewSamples:[{repository,prNumber:"1",rank:1,startMs:actionStart-1}, ...otherPrs.map(pr => pr.overview)],
      }}, "publish-pr-cycle-time");
    assert.equal(read(`
      SET statement_timeout = '9s';
      SELECT concat_ws('|', bool_or(complete_spend)::text, count(*))
      FROM plow_read.pr_overview_spend_coverage('fixture/operation-spend','50')
    `), `${expected}|60`);
  }
  receipt({...extended, cutoffMs:extendedCutoff+1, windowStartMs:extendedStart+1,
    summary:{...extended.summary,operationHistory:{...history,cutoffMs:extendedStart+1,partial:true}}});
  assert.equal(read("SELECT count(*) FROM plow_read.operation_spend_receipts"), "1");
  return extended;
}
