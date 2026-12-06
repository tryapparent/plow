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
  assert.equal(prepared.groups,1);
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
