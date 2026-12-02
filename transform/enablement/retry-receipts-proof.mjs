import assert from "node:assert/strict";

export function verifyRetryReceipts({base, transform, prior, action, currentTurnUsage, unknownPrice, ciEvidence}) {
  const retryLookup = (id, offset, turnId, runId, attempt = "") => {
    const lookup = action(id, offset, "exec_command");
    Object.assign(lookup.record, { callId: id, turnId,
      githubRunLookup: {host:"github.com", repo:"example/app", runId, attempt} });
    return lookup;
  };
  const retryAction = retryLookup("b6", 7, "current-turn", "10");
  const unknownAction = retryLookup("b7", 25, "unknown-turn", "20", "2");
  const unknownUsage = { ...unknownPrice, record:{ ...unknownPrice.record, turnId:"unknown-turn" } };
  const retryRows = [prior, retryAction, currentTurnUsage, unknownAction, unknownUsage];
  const retryAttempts = ciEvidence.slice(0,5).map(({reference,record}) => ({
    reference, record:{ ...record, jobsComplete:true, eventId:`fixture-ci-${record.runId}-${record.attempt}` },
  }));
  const retryRequest = {mode:"transform-spend-v1", windowStartMs:base+1, cutoffMs:base+100, partial:false,
    evidence:retryRows, ciEvidence:retryAttempts};
  const retryReport = transform({ ...retryRequest, retryInvestigationEvidence:true });
  const legacyRetry = transform(retryRequest);
  const {ciInvestigation,ciInvestigationEvidence,ciRecoveryEvidence,spendOpportunities,...retryBaseline} = retryReport.summary;
  assert.deepEqual({ ...retryReport, summary:retryBaseline }, legacyRetry);
  assert.deepEqual(retryReport, transform({ ...retryRequest, retryInvestigationEvidence:true,
    evidence:[...retryRows].reverse().concat(retryAction), ciEvidence:[...retryAttempts].reverse() }));
  assert.deepEqual(spendOpportunities, {
    revision:"ci-recovery-opportunities-v1", unverifiedRuns:0, ambiguousRequests:0, candidates:[
      {repository:"example/app",workflowId:"11",recoveredRuns:2,exampleRunId:"20",failedAttempt:1,
        recoveredAtMs:base+32,matchedRequests:2,pricedRequests:1,pricedRuns:1,associatedUsdNano:310000},
    ],
  });
  assert.deepEqual(ciInvestigation.coverage, {
    observedReceipts:2, pricedReceipts:1, ambiguousReceiptIds:0, exclusions:{},
  });
  assert.equal(ciInvestigation.matchedRequests, 2);
  assert.equal(ciInvestigation.pricedRequests, 1);
  assert.equal(ciInvestigation.estimatedUsdNano, 310000);
  assert.deepEqual(ciInvestigationEvidence, [
    {sessionId:"session-a",eventId:"b",repository:"example/app",workflowId:"11",runId:"10",headSha:"a".repeat(40),
      actionTimestampMs:base+7,failedAtMs:base+5,recoveredAtMs:base+12,requestedAttempt:null,
      failedAttempt:1,failedReceipt:"fixture-ci-10-1",recoveredAttempt:2,recoveredReceipt:"fixture-ci-10-2"},
    {sessionId:"session-a",eventId:"d",repository:"example/app",workflowId:"11",runId:"20",headSha:"a".repeat(40),
      actionTimestampMs:base+25,failedAtMs:base+15,recoveredAtMs:base+32,requestedAttempt:"2",
      failedAttempt:1,failedReceipt:"fixture-ci-20-1",recoveredAttempt:3,recoveredReceipt:"fixture-ci-20-3"},
  ]);
  assert.deepEqual(retryReport.samples.map(sample => [sample.eventId,sample.sourceAction.invocationId,sample.estimatedUsdNano]),
    [["b","b6",310000],["d","b7",null]]);
  const repeatedWithoutPrice = retryAttempts.map(observation => ({
    ...observation, record:{...observation.record, workflowId:"01", runId:"1" + observation.record.runId},
  }));
  const higherCostAttempts = repeatedWithoutPrice.map(observation => ({
    ...observation, record:{...observation.record, workflowId:"22", runId:"2" + observation.record.runId},
  }));
  const higherCostRows = [prior,retryLookup("b9",7,"current-turn","2110"),currentTurnUsage].map(observation => ({
    ...observation, record:{...observation.record, sessionId:"session-cost", model:"gpt-6.2-astra"},
  }));
  const workflows = transform({ ...retryRequest, retryInvestigationEvidence:true,
    evidence:[...retryRows,...higherCostRows],
    ciEvidence:[...repeatedWithoutPrice, ...retryAttempts, ...higherCostAttempts] }).summary.spendOpportunities;
  assert.deepEqual(workflows.candidates.map(item => [item.workflowId,item.recoveredRuns,item.associatedUsdNano]),
    [["22",2,1240000],["11",2,310000],["01",2,null]]);
  const unavailable = transform({ ...retryRequest, retryInvestigationEvidence:true,
    ciEvidence:retryAttempts.map((attempt,index) => index === 1
      ? {...attempt, record:{...attempt.record, jobsComplete:false}}
      : attempt) }).summary;
  assert.equal(unavailable.spendOpportunities.unverifiedRuns,1);
  assert.deepEqual(unavailable.spendOpportunities.candidates,[]);
  assert.deepEqual(unavailable.ciInvestigation.coverage.exclusions,{unknown_ci_clock:1});
  const collision = {reference:unknownUsage.reference, record:{...unknownUsage.record,eventId:currentTurnUsage.record.eventId}};
  const ambiguous = transform({ ...retryRequest, retryInvestigationEvidence:true,
    evidence:[prior,retryAction,currentTurnUsage,unknownAction,collision] }).summary;
  assert.deepEqual(ambiguous.ciInvestigation.coverage, {
    observedReceipts:0, pricedReceipts:0, ambiguousReceiptIds:1, exclusions:{},
  });
  assert.equal(ambiguous.spendOpportunities.ambiguousRequests,1);
  assert.equal(ambiguous.spendOpportunities.candidates[0].associatedUsdNano,null);
  assert.deepEqual(ambiguous.ciInvestigationEvidence,[]);
  const anotherSession = [prior,retryAction,currentTurnUsage].map(observation => ({
    ...observation, record:{...observation.record, sessionId:"session-b"},
  }));
  const scoped = transform({ ...retryRequest, retryInvestigationEvidence:true,
    evidence:[...retryRows,...anotherSession] }).summary;
  assert.equal(scoped.spendOpportunities.ambiguousRequests,0);
  assert.equal(scoped.spendOpportunities.candidates[0].associatedUsdNano,620000);
  assert.deepEqual(scoped.ciInvestigationEvidence.filter(row => row.eventId==="b").map(row => row.sessionId).sort(),
    ["session-a","session-b"]);
  const exactBoundary = retryLookup("b6", 5, "current-turn", "10");
  const boundary = transform({ ...retryRequest, retryInvestigationEvidence:true,
    evidence:[prior,exactBoundary,currentTurnUsage,unknownAction,unknownUsage] }).summary;
  assert.deepEqual(boundary.ciInvestigationEvidence,[ciInvestigationEvidence[1]]);
  assert.deepEqual(boundary.ciInvestigation.coverage.exclusions,{outside_recovery:1});

  const noTarget = action("b6", 7, "exec_command");
  Object.assign(noTarget.record, {callId:"b6", turnId:"current-turn"});
  const unmatched = transform({ ...retryRequest, retryInvestigationEvidence:true, retryTargetPartial:true,
    evidence:[prior,noTarget,currentTurnUsage,retryLookup("b7",25,"unknown-turn","999"),unknownUsage] }).summary;
  assert.deepEqual(unmatched.ciInvestigation.coverage, {
    observedReceipts:2, pricedReceipts:1, ambiguousReceiptIds:0,
    exclusions:{unknown_literal_target:1, unknown_ci_run:1},
  });
  assert.equal(unmatched.ciInvestigation.exactActionRequests,2);
  assert.equal(unmatched.ciInvestigation.knownRunTargetRequests,1);
  assert.equal(unmatched.ciInvestigation.matchedRequests,0);
  assert.equal(unmatched.ciInvestigation.estimatedUsdNano,null);
  assert.equal(unmatched.ciInvestigation.targetPartial,true);

  const noAction = transform({ ...retryRequest, retryInvestigationEvidence:true,
    evidence:[prior,currentTurnUsage] }).summary.ciInvestigation;
  assert.deepEqual(noAction.coverage.exclusions,{no_exact_action:1});

  const gap = transform({ ...retryRequest, retryInvestigationEvidence:true,
    evidence:[retryAction,currentTurnUsage] }).summary.ciInvestigation;
  assert.deepEqual(gap.coverage,{
    observedReceipts:1, pricedReceipts:1, ambiguousReceiptIds:0, exclusions:{no_reconciled_request:1},
  });
  assert.equal(gap.exactActionRequests,0);
}
