import assert from "node:assert/strict";

function verifyActionRevisions({prior, nextTurnInspect, currentTurnUsage, run}) {
  const replay = (source, revision, toolInput, changes = {}) => ({
    reference: {...nextTurnInspect.reference, lineSha256:source.repeat(64)},
    record: {...nextTurnInspect.record, toolInput, toolInputRevision:revision, ...changes},
  });
  const legacy = nextTurnInspect;
  const otherLegacy = replay("d",undefined,"exec_command: git log");
  const revised = replay("e",1,"exec_command: git show");
  const expected = run([prior,revised,currentTurnUsage]);
  assert.equal(expected.partial,false);
  assert.equal(expected.samples[0].sourceAction.reference.lineSha256,revised.reference.lineSha256);
  for (const observations of [[legacy,revised],[revised,legacy],[legacy,otherLegacy,revised],[revised,otherLegacy,legacy]]) {
    assert.deepEqual(run([prior,...observations,currentTurnUsage]),expected);
  }
  for (const contender of [
    replay("f",1,"exec_command: git fetch"),
    replay("f",0,"exec_command: git fetch",{turnId:"another-turn"}),
    replay("f",0,"exec_command: git fetch",{callId:"another-invocation"}),
    replay("f",0,"exec_command: git fetch",{timestampMs:legacy.record.timestampMs-1}),
  ]) {
    const report = run([prior,revised,contender,currentTurnUsage]);
    assert.equal(report.unresolvedReceipts,1);
    assert.equal(report.samples[0].sourceAction,undefined);
  }
}

export function verifyModelResponses({base, observation, prior, live, currentTurnUsage, nextTurnInspect, absentClock, run, transform}) {
  verifyActionRevisions({prior,nextTurnInspect,currentTurnUsage,run});
  const response = (name, offset, turnId) => {
    const {reference, record} = observation(name, offset, 0);
    return {reference, record:{kind:"assistant_response", eventId:name, sessionId:record.sessionId,
      timestampMs:record.timestampMs, turnId}};
  };
  const currentResponse = response("b6", 6, "current-turn");
  const withResponse = run([prior,currentResponse,currentTurnUsage]);
  assert.deepEqual(run([currentTurnUsage,currentResponse,prior,currentResponse]),withResponse);
  const modelSample = withResponse.samples[0];
  assert.equal(modelSample.activityStatus,"model_response");
  assert.equal(modelSample.sourceResponse.lineSha256,currentResponse.reference.lineSha256);
  assert.equal(modelSample.sourceAction,undefined);
  assert.equal(modelSample.activity,null);
  assert.deepEqual(withResponse.summary,run([prior,currentTurnUsage]).summary);
  for (const evidence of [
    [currentResponse, { ...currentTurnUsage, record:{ ...currentTurnUsage.record, cumulative:{total_tokens:150} } }],
    [prior,currentResponse,live],
    [prior,response("b7",6,"earlier-turn"),currentTurnUsage],
    [prior,response("b7",10,"current-turn"),currentTurnUsage],
    [prior,currentResponse,currentTurnUsage,absentClock],
  ]) {
    const sample = run(evidence).samples[0];
    assert.equal(sample.activityStatus,"no_attributable_action");
    assert.equal(sample.sourceResponse,undefined);
  }
  assert.equal(run([prior,currentResponse,currentTurnUsage],base+1,base+100,true).samples[0].sourceResponse,undefined);
  for (const modelResponse of [currentResponse,response("b8",8,"current-turn")]) {
    const sample = run([prior,modelResponse,nextTurnInspect,currentTurnUsage]).samples[0];
    assert.equal(sample.sourceAction.invocationId,"inspect-call");
    assert.equal(sample.sourceResponse,undefined);
  }
  const binding = {threadKey:"fixture:thread",runKey:"run:fixture",sessionId:modelSample.sessionId,
    startMs:base,endMs:base+15,complete:true};
  const modelReceipt = {...modelSample,responseMs:base+6,hasAction:false};
  const compare = (runBindings, overrides = {}) => transform({mode:"transform-operation-spend", evidence:[],
    traceCutoffMs:base+100,spendCutoffMs:base+100,modelWindowStartMs:base,modelCutoffMs:base+100,
    comparisonWindowStartMs:base,modelReceipts:[modelReceipt],runBindings,...overrides});
  const expected = {threadKey:binding.threadKey,runKey:binding.runKey,sessionId:binding.sessionId,
    eventId:modelSample.eventId,timestampMs:modelSample.timestampMs,estimatedUsdNano:310000,responseMs:base+6,
    operation:"Model response",sourceResponse:modelSample.sourceResponse};
  const prepared = compare([binding]);
  assert.deepEqual(prepared.modelAllocations,[expected]);
  const openRun = {...binding,complete:false,observedThroughMs:base+11,endMs:base+100};
  assert.deepEqual(compare([openRun]).modelAllocations,[expected]);
  assert.equal(compare([{...openRun,observedThroughMs:base+10}]).modelAllocations,undefined);
  assert.equal(compare([{...openRun,threadKey:"fixture:rival"},binding]).modelAllocations,undefined);
  assert.equal(prepared.groups,1);
  const providerAt = base+8;
  const provider = {...response("67",8,"current-turn"),
    record:{kind:"token_count_provider",eventId:"codex-provider:fixture",sessionId:modelSample.sessionId,
      timestampMs:providerAt,chargeMs:currentTurnUsage.record.timestampMs,chargeSha256:currentTurnUsage.reference.lineSha256}};
  const carried = {...provider,reference:{...provider.reference,lineSha256:"b".repeat(64)},
    record:{...provider.record,priorUsageMs:prior.record.timestampMs,priorUsageSha256:prior.reference.lineSha256,
      priorCumulative:prior.record.cumulative.total_tokens}};
  const [unanchored] = run([provider,nextTurnInspect,currentTurnUsage]).samples;
  const [restored] = run([carried,nextTurnInspect,currentTurnUsage]).samples;
  assert.equal(unanchored.usageGap,true);
  assert.equal(restored.usageGap,false);
  assert.equal(restored.estimatedUsdNano,unanchored.estimatedUsdNano);
  assert.equal(restored.sourceAction.invocationId,"inspect-call");
  const contradictory = {...prior,record:{...prior.record,cumulative:{total_tokens:100}}};
  assert.equal(run([contradictory,carried,nextTurnInspect,currentTurnUsage]).samples[0].usageGap,true);
  const malformed = {...carried,record:{...carried.record,priorUsageMs:providerAt}};
  assert.equal(run([malformed,nextTurnInspect,currentTurnUsage]).samples[0].usageGap,true);
  const providerReport = run([prior,provider,currentTurnUsage]);
  assert.deepEqual(run([provider,currentTurnUsage,provider,prior]),providerReport);
  const [providerSample] = providerReport.samples;
  assert.equal(providerSample.activityStatus,"provider_request");
  assert.equal(providerSample.sourceResponse.kind,"provider_usage");
  assert.equal(providerSample.sourceResponse.lineSha256,provider.reference.lineSha256);
  assert.equal(providerSample.sourceCharge.lineSha256,provider.reference.lineSha256);
  assert.equal(providerSample.estimatedUsdNano,modelSample.estimatedUsdNano);
  assert.deepEqual(providerReport.summary,withResponse.summary);
  const visible = run([prior,provider,currentResponse,currentTurnUsage]);
  assert.equal(visible.samples[0].sourceResponse.lineSha256,currentResponse.reference.lineSha256);
  assert.deepEqual(visible.summary,withResponse.summary);
  const [toolCharge] = run([prior,provider,nextTurnInspect,currentTurnUsage]).samples;
  assert.equal(toolCharge.sourceAction.invocationId,"inspect-call");
  assert.equal(toolCharge.sourceCharge.lineSha256,provider.reference.lineSha256);
  const toolOptions = {modelReceipts:[{...toolCharge,chargeMs:providerAt,hasAction:true}]};
  const charged = compare([binding],toolOptions);
  assert.equal(charged.modelAllocations,undefined);
  assert.deepEqual(charged.chargeClocks.map(row=>[row.eventId,row.timestampMs,row.chargeMs,row.runKey]),[
    [toolCharge.eventId,toolCharge.timestampMs,providerAt,binding.runKey],
  ]);
  assert.equal(compare([{...binding,startMs:providerAt+1}],toolOptions).chargeClocks,undefined);
  const rival = {...binding,startMs:providerAt+1,endMs:providerAt+2,threadKey:"fixture:rival",runKey:"run:short"};
  assert.equal(compare([binding,rival],toolOptions).chargeClocks,undefined);
  for (const contender of [
    {...provider,reference:{...provider.reference,lineSha256:"f".repeat(64)},record:{...provider.record,eventId:"codex-provider:rival"}},
    {...provider,reference:{...provider.reference,lineSha256:"e".repeat(64)},record:{...provider.record,chargeMs:base+11}},
  ]) {
    const report = run([prior,provider,contender,currentTurnUsage]);
    assert.equal(report.partial,false);
    assert.equal(report.samples[0].activityStatus,"no_attributable_action");
  }
  const providerReceipt = {...providerSample,responseMs:providerAt,hasAction:false};
  const providerOptions = {modelReceipts:[providerReceipt]};
  const [providerAllocation] = compare([binding],providerOptions).modelAllocations;
  assert.deepEqual({...providerAllocation,sourceResponse:undefined},{...expected,responseMs:providerAt,
    operation:"Model request",sourceResponse:undefined});
  assert.equal(providerAllocation.sourceResponse.lineSha256,provider.reference.lineSha256);
  assert.equal(compare([{...binding,startMs:providerAt+1}],providerOptions).modelAllocations,undefined);
  assert.equal(compare([binding],{modelReceipts:[{...providerReceipt,usageGap:true}]}).modelAllocations,undefined);
  const reset = observation("51",7,150);
  reset.record.last = {input_tokens:0,cached_input_tokens:0,cache_write_input_tokens:0,output_tokens:0,
    reasoning_output_tokens:0,total_tokens:90};
  const compact = observation("52",6,300);
  compact.record = {...compact.record,kind:"token_count_compaction",eventId:"codex-compaction:fixture",
    compactionResetMs:base+7,retractedSha256:reset.reference.lineSha256};
  const compactionReport = run([prior,compact,reset,live]);
  assert.deepEqual(compactionReport,run([live,reset,compact,prior,compact]));
  assert.deepEqual(compactionReport.samples.map(sample=>[sample.activityStatus,sample.estimatedUsdNano]),[
    ["context_compaction",310000],["no_attributable_action",310000]]);
  const compactSample = compactionReport.samples[0];
  assert.equal(compactSample.sourceResponse.kind,"context_compaction");
  const compactionReceipt = {...compactSample,responseMs:base+6,hasAction:false};
  assert.deepEqual(compare([binding],{modelReceipts:[compactionReceipt]}).modelAllocations.map(row=>[row.operation,row.estimatedUsdNano]),
    [["Context compaction",310000]]);
  assert.equal(compare([binding],{modelReceipts:[{...compactionReceipt,responseMs:base+5}]}).modelAllocations,undefined);
  const unrelated = {...reset,reference:{...reset.reference,lineSha256:"f".repeat(64)}};
  assert.ok(run([prior,compact,unrelated,live]).samples.some(sample=>sample.status==="cumulative_conflict"));
  assert.deepEqual(compare([binding],{comparisonWindowStartMs:base+11}).modelAllocations,[expected]);
  assert.equal(compare([binding],{comparisonWindowStartMs:base+11}).groups,0);
  assert.deepEqual(compare([{...binding,sessionId:"other-session",runKey:"run:other-session"},binding]),prepared);
  for (const candidates of [[],[{...binding,complete:false}],[{...binding,startMs:base+7}],[{...binding,endMs:base+10}],
    [binding,{...binding,threadKey:"fixture:rival",runKey:"run:overlapping",complete:false}]]) {
    assert.equal(compare(candidates).modelAllocations,undefined);
  }
  for (const overrides of [{partial:true},{modelWindowStartMs:base+7},{modelCutoffMs:base+10},
    {modelReceipts:[modelReceipt,{...modelReceipt,estimatedUsdNano:1}]},
    {modelReceipts:[{...modelReceipt,hasAction:true}]},{modelReceipts:[{...modelReceipt,usageGap:true}]}]) {
    assert.equal(compare([binding],overrides).modelAllocations,undefined);
  }
}
