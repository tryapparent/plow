import assert from "node:assert/strict";

export function verifyModelResponses({base, observation, prior, live, currentTurnUsage, nextTurnInspect, absentClock, run}) {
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
}
