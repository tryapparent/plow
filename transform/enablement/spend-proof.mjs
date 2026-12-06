import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { verifyLargeDeviations } from "./spend-deviation-proof.mjs";
import { verifyRetryReceipts } from "./retry-receipts-proof.mjs";
import { verifyModelResponses } from "./spend-response-proof.mjs";
import { verifyQuietPrSpend } from "./fixtures/quiet-pr-spend-proof.mjs";
const base = 1796000000000;
const observation = (name, offset, total, model = "gpt-6.2-sol") => {
  const timestampMs = base + offset;
  return {
    reference: { version: 1, labels: { plow_source: "codex_history" },
      timestampNs: String(BigInt(timestampMs) * 1000000n), lineSha256: name.padStart(64, "0") },
    record: { eventId: name, sessionId: "session-a", timestampMs, kind: "token_count",
      model, provider:"openai", lastIncludesReasoning:true,
      last:{input_tokens:125,cached_input_tokens:100,cache_write_input_tokens:0,
        output_tokens:25,reasoning_output_tokens:18,total_tokens:150},
      cumulative:{total_tokens:total} }
  };
};
const prior = observation("a",0,150);
const live = observation("b",10,300);
const replay = observation("c",20,300);
const unknownPrice = observation("d",30,450,"fixture-unknown");
const absentClock = observation("e",40,600);
delete absentClock.record.timestampMs;
const rows = [prior, live, replay, unknownPrice, absentClock];
const transform = request => JSON.parse(execFileSync(process.argv[2], ["+RTS", "--threads", "2", "-RTS"], {
  input:JSON.stringify(request),
  encoding:"utf8"
}));
verifyQuietPrSpend(transform);
const run = (evidence, windowStartMs = base+1, cutoffMs = base+100, partial = false) => {
  const legacy = transform({mode:"transform-spend-v1",windowStartMs,cutoffMs,partial,evidence});
  const packed = evidence.map(({reference,record}) => [
    reference.version,reference.labels.plow_hour,reference.timestampNs,reference.lineSha256,
    ["kind","sessionId","eventId","timestampMs","callId","turnId","toolName","toolInput","provider","model",
      "lastIncludesReasoning","forkedFromSessionId","last","cumulative","githubRunLookup","spendCommands","nestedOperations",
      "retractedSha256","correctedSessionId","toolInputRevision","compactionResetMs","chargeMs","chargeSha256","priorUsageMs","priorUsageSha256","priorCumulative"].map(key=>record[key]),
  ]);
  const compact = transform({mode:"transform-spend-v2",windowStartMs,cutoffMs,partial,evidence:packed});
  assert.deepEqual(compact,legacy);
  return compact;
};
const report=run(rows);
assert.deepEqual(run([...rows].reverse().concat(live)),report);
assert.equal(report.partial,true);
assert.equal(report.unresolvedReceipts,1);
assert.deepEqual(report.samples.map(row=>[row.eventId,row.status,row.estimatedUsdNano]),[
  ["b","estimated",310000],["c","repeated",null],["d","unknown_price",null]]);
assert.equal(report.samples[0].reference.lineSha256,live.reference.lineSha256);
const contextReceipt = (name, offset, input, model) => {
  const receipt = observation(name, offset, input + 25, model);
  receipt.record.sessionId = "context-" + name;
  receipt.record.last.input_tokens = input;
  receipt.record.last.total_tokens = input + 25;
  return receipt;
};
const contexts = run([
  contextReceipt("31", 1, 272000, "gpt-6.2-sol"),
  contextReceipt("32", 2, 272001, "gpt-6.2-sol"),
  contextReceipt("33", 3, 272001, "gpt-6.2-astra"),
  contextReceipt("34", 4, 922001, "gpt-6.2-astra"),
]);
assert.deepEqual(contexts.samples.map(row=>[row.eventId,row.status,row.estimatedUsdNano]),[
  ["31","estimated",544060000],
  ["32","estimated",1087999000],
  ["33","estimated",4351996000],
  ["34","unsupported_context",null],
]);
const late = observation("f",5,300);
assert.deepEqual(run([...rows,late]).samples.map(row=>[row.eventId,row.status]),[
  ["f","estimated"],["b","repeated"],["c","repeated"],["d","unknown_price"],
]);
const conflicting = observation("f",10,301);
const conflicted = run([...rows,conflicting]);
assert.equal(conflicted.unresolvedReceipts,2);
assert.ok(!conflicted.samples.some(row=>row.eventId==="b" || row.eventId==="f"));
const action = (id, offset, toolName, toolInput = "") => {
  const {reference, record} = observation(id, offset, 0);
  return {reference,record:{kind:"function_call",eventId:id,sessionId:record.sessionId,timestampMs:record.timestampMs,toolName,toolInput}};
};
const edit = action("a1", 4, "functions.apply_patch");
const inspect = action("a2", 7, "functions.exec", "exec_command: git status");
const attributed = run([...rows,edit]);
assert.equal(attributed.samples[0].activity,"Implement");
assert.equal(attributed.samples[0].activityReference.lineSha256,edit.reference.lineSha256);
const wrappedEdit = action("a7", 4, "exec", "apply_patch (arguments omitted)");
wrappedEdit.reference.labels.plow_hour = "2026-11-30T03";
const wrapped = run([...rows,wrappedEdit]);
assert.equal(wrapped.samples[0].activity,"Implement");
assert.equal(wrapped.samples[0].activityReference.lineSha256,wrappedEdit.reference.lineSha256);
assert.equal(wrapped.samples[0].activityReference.plowHour,wrappedEdit.reference.labels.plow_hour);
const toolWait = action("a8", 4, "functions.wait");
const poll = action("a9", 5, "exec", "write_stdin (empty input)");
const write = action("aa", 5, "exec", "write_stdin (input redacted)");
for (const observedWait of [toolWait, poll]) {
  const waited = run([...rows, observedWait]);
  assert.equal(waited.samples[0].activity, "Wait");
  assert.equal(waited.samples[0].activityReference.lineSha256, observedWait.reference.lineSha256);
  assert.equal(waited.summary.totals.implementationUsdNano, 0);
  assert.equal(waited.summary.totals.estimatedUsdNano, report.summary.totals.estimatedUsdNano);
}
assert.equal(run([...rows, write]).samples[0].activityStatus, "unclassified_action");
assert.equal(run([...rows, edit, poll]).samples[0].activityStatus, "mixed_actions");
const previousTurnEdit = { ...wrappedEdit, record:{ ...wrappedEdit.record, turnId:"earlier-turn" } };
const currentTurnUsage = { ...live, record:{ ...live.record, turnId:"current-turn" } };
const nextTurnInspect = { ...inspect, record:{ ...inspect.record, turnId:"current-turn", callId:"inspect-call" } };
const wrongTurn = run([prior,previousTurnEdit,currentTurnUsage]).samples[0];
assert.equal(wrongTurn.activityStatus,"turn_mismatch");
assert.equal(wrongTurn.activityReference,null);
assert.equal(wrongTurn.estimatedUsdNano,310000);
assert.equal(run([prior,previousTurnEdit,nextTurnInspect,live]).samples[0].activityStatus,"ambiguous_turn");
const sameTurn = run([prior,previousTurnEdit,nextTurnInspect,currentTurnUsage]).samples[0];
assert.equal(sameTurn.activity,"Investigate");
assert.equal(sameTurn.activityReference.lineSha256,inspect.reference.lineSha256);
assert.equal(sameTurn.sourceAction,undefined);
const singleSource = run([prior,nextTurnInspect,currentTurnUsage]).samples[0].sourceAction;
assert.equal(singleSource.invocationId,"inspect-call");
assert.equal(singleSource.reference.lineSha256,inspect.reference.lineSha256);
assert.equal(run([prior,nextTurnInspect,live]).samples[0].sourceAction,undefined);
verifyModelResponses({base, observation, prior, live, currentTurnUsage, nextTurnInspect, absentClock, run, transform});
const noTurnRevision = {
  reference: { ...inspect.reference, lineSha256: "0".repeat(64) },
  record: { ...nextTurnInspect.record, turnId: undefined },
};
const enriched = run([prior,nextTurnInspect,currentTurnUsage]);
for (const pair of [[noTurnRevision,nextTurnInspect],[nextTurnInspect,noTurnRevision]]) {
  assert.deepEqual(run([prior,...pair,currentTurnUsage]),enriched);
}
const competingTurn = { ...noTurnRevision, record: { ...noTurnRevision.record, turnId: "other-turn" } };
const unresolvedTurn = run([prior,competingTurn,nextTurnInspect,currentTurnUsage]);
assert.equal(unresolvedTurn.samples[0].sourceAction,undefined);
assert.equal(unresolvedTurn.samples[0].estimatedUsdNano,enriched.samples[0].estimatedUsdNano);
assert.equal(unresolvedTurn.unresolvedReceipts,1);
const anotherInspect = { ...action("b5", 8, "functions.exec", "exec_command: git log"),
  record: { ...nextTurnInspect.record, eventId:"b5", callId:"second-inspection", timestampMs:base+8 } };
const multipleSameCategory = run([prior,nextTurnInspect,anotherInspect,currentTurnUsage]).samples[0];
assert.equal(multipleSameCategory.activityReference.lineSha256,inspect.reference.lineSha256);
assert.equal(multipleSameCategory.sourceAction,undefined);
assert.equal(multipleSameCategory.estimatedUsdNano,310000);
const clockOnlyEdit = action("a3", 4, "");
clockOnlyEdit.record.eventId = edit.record.eventId;
assert.deepEqual(run([...rows,clockOnlyEdit,edit]),attributed);
assert.deepEqual(run([...rows,edit,clockOnlyEdit]),attributed);
const nameOnlyInspect = action("a4", 7, inspect.record.toolName);
nameOnlyInspect.record.eventId = inspect.record.eventId;
const enrichedInspect = run([...rows,nameOnlyInspect,inspect]);
assert.equal(enrichedInspect.samples[0].activity,"Investigate");
assert.equal(enrichedInspect.samples[0].activityReference.lineSha256,inspect.reference.lineSha256);
assert.deepEqual(run([...rows,inspect,nameOnlyInspect]),enrichedInspect);
const contradictEdit = action("a5", 4, "functions.exec", "exec_command: git status");
contradictEdit.record.eventId = edit.record.eventId;
const disputedEdit = run([...rows,clockOnlyEdit,edit,contradictEdit]);
assert.equal(disputedEdit.unresolvedReceipts,2);
assert.equal(disputedEdit.samples[0].activity,null);
assert.deepEqual(run([...rows,contradictEdit,clockOnlyEdit,edit]),disputedEdit);
const contradictPreview = action("a6", 7, inspect.record.toolName, "exec_command: git log");
contradictPreview.record.eventId = inspect.record.eventId;
assert.equal(run([...rows,inspect,contradictPreview]).unresolvedReceipts,2);
const mixed = run([...rows,edit,inspect]);
assert.equal(mixed.samples[0].activity,null);
assert.equal(mixed.samples[0].activityStatus,"mixed_actions");
assert.equal(mixed.samples[0].activityReference,null);
assert.equal(attributed.summary.totals.implementationUsdNano, 310000);
assert.equal(attributed.summary.days.at(-1).pointMs, attributed.cutoffMs);
assert.deepEqual(attributed.summary.days.at(-1).cumulative, attributed.summary.totals);
assert.equal(attributed.summary.categories.reduce((sum,row)=>sum+row.totals.estimatedUsdNano,0),
  attributed.summary.totals.estimatedUsdNano);
assert.equal(mixed.summary.totals.unattributedRequests, 0);
assert.equal(mixed.summary.categories.find(row => row.activity === "Mixed").totals.estimatedUsdNano, 310000);
const otherProvider = observation("20", 50, 600);
otherProvider.record.provider = "fixture-provider";
const unknownProvider = observation("21", 60, 750);
delete unknownProvider.record.provider;
const byProvider = run([...rows,otherProvider,unknownProvider]);
assert.deepEqual(byProvider.summary.providers, [
  {provider:"Unknown",requestCount:1}, {provider:"fixture-provider",requestCount:1}, {provider:"openai",requestCount:2},
]);
assert.equal(byProvider.summary.totals.usageRequests, 4);
assert.equal(byProvider.summary.days.at(-1).daily.reportedTokens, 600);
assert.deepEqual(run([]).summary.providers, []);
const earlier = -2 * 3600000;
const baseline = Array.from({length:5}, (_, i) => [
  action((100+i).toString(16), earlier+i*10, "functions.apply_patch"),
  observation((200+i).toString(16), earlier+i*10+1,150*(i+1)),
]).flat();
const spike = observation("ee",2,1000);
spike.record.last.output_tokens = 125;
spike.record.last.total_tokens = 250;
const recent = [action("ef",1,"functions.apply_patch"),spike];
const ranked = run([...baseline,...recent],base+100-86400000);
assert.deepEqual(ranked.summary.anomalies.map(({metric,category,activity,observed,baseline,sampleSize,deviationBasisPoints,reference}) =>
  [metric,category,activity,observed,baseline,sampleSize,deviationBasisPoints,reference.lineSha256]), [
  ["estimated_usd_nano","Implement","File editing",1310000,310000,5,32258,spike.reference.lineSha256],
]);
assert.deepEqual(ranked.summary.anomalies[0].comparison,
  {recentSampleSize:1,priorPerObservation:310000,recentPerObservation:1310000});
assert.equal(ranked.summary.hours.length,25);
assert.equal(ranked.summary.hours.at(-1).pointMs,ranked.cutoffMs);
assert.deepEqual(ranked.summary.hours.at(-1).cumulative,ranked.summary.totals);
assert.ok(ranked.summary.hours.every(point=>point.hourMs%3600000===0));
assert.deepEqual(ranked.summary.anomalyCoverage, {status:"outliers",recentGroups:1,eligibleGroups:1,sourcePartial:false});
verifyLargeDeviations({base, baseline, recentAction:recent[0], contextReceipt, run, transform});
const shortHistory = run([...baseline.slice(2),...recent],base+100-86400000).summary;
assert.deepEqual(shortHistory.anomalies,[]);
assert.deepEqual(shortHistory.anomalyCoverage, {status:"insufficient_history",recentGroups:1,eligibleGroups:0,sourcePartial:false});
const incomplete = run([...baseline,...recent],base+100-86400000,base+100,true).summary;
assert.deepEqual(incomplete.anomalies,[]);
assert.deepEqual(incomplete.anomalyCoverage, {status:"incomplete_collection",recentGroups:1,eligibleGroups:0,sourcePartial:true});
assert.equal(report.summary.anomalyCoverage.sourcePartial,false);
assert.equal(report.summary.anomalyCoverage.status,"incomplete_collection");
assert.deepEqual(run([]).summary.anomalyCoverage, {status:"zero_activity",recentGroups:0,eligibleGroups:0,sourcePartial:false});
const noOutliers = run([...baseline,recent[0],observation("ee",2,900)],base+100-86400000).summary;
assert.deepEqual(noOutliers.anomalies,[]);
assert.deepEqual(noOutliers.anomalyCoverage, {status:"no_outliers",recentGroups:1,eligibleGroups:1,sourcePartial:false});
const ciAttempt = (runId, attempt, conclusion, offset, extra = {}) => ({
  reference: { version: 1, labels: { plow_source: "github_history" } },
  record: {kind:"github_actions_attempt",repository:"example/app",workflowId:"11",headSha:"a".repeat(40),
    runId,attempt:String(attempt),conclusion,status:"completed",lastJobCompletedMs:base+offset,...extra},
});
const ciEvidence = [
  ciAttempt("10",1,"failure",5),ciAttempt("10",2,"success",12),
  ciAttempt("20",1,"failure",15),ciAttempt("20",2,"failure",23),ciAttempt("20",3,"success",32),
  ciAttempt("30",1,"failure",35),ciAttempt("30",2,"success",44,{headSha:"b".repeat(40)}),
  ciAttempt("40",1,"failure",45),ciAttempt("40",2,"success",54,{lastJobCompletedMs:null}),
  ciAttempt("50",1,"failure",55),ciAttempt("50",1,"success",65),ciAttempt("50",2,"success",70),
  ciAttempt("60",1,"failure",75,{workflowId:"22"}),ciAttempt("60",2,"success",85,{workflowId:"22"}),
];
const ciReport = ciEvidence => transform({mode:"transform-spend-v1",windowStartMs:base+1,cutoffMs:base+100,partial:false,
  evidence: rows, ciEvidence, ciRetriesPartial:false});
const ci = ciReport(ciEvidence);
assert.deepEqual(ciReport(ciEvidence.concat(ciEvidence[0]).reverse()),ci);
assert.deepEqual(ci.summary.ciRetries,{partial:true,conflictingAttempts:1,attemptsWithoutCompletionClock:1,groups:[
  {repository:"example/app",workflowId:"11",recoveredRuns:2,exampleRunId:"20",failedAttempt:1,recoveredAtMs:base+32},
]});
assert.deepEqual(ci.summary.totals,report.summary.totals);
verifyRetryReceipts({base, transform, prior, action, currentTurnUsage, unknownPrice, ciEvidence});
console.log("Native spend proof passed for replay, late arrivals, source locators, attribution and matching hourly, daily and category totals.");
