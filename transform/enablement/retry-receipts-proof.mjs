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
  const {ciInvestigation,ciInvestigationEvidence,ciRecoveryEvidence,...retryBaseline} = retryReport.summary;
  assert.deepEqual({ ...retryReport, summary:retryBaseline }, legacyRetry);
  assert.deepEqual(retryReport, transform({ ...retryRequest, retryInvestigationEvidence:true,
    evidence:[...retryRows].reverse().concat(retryAction), ciEvidence:[...retryAttempts].reverse() }));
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
  const exactBoundary = retryLookup("b6", 5, "current-turn", "10");
  assert.deepEqual(transform({ ...retryRequest, retryInvestigationEvidence:true,
    evidence:[prior,exactBoundary,currentTurnUsage,unknownAction,unknownUsage] }).summary.ciInvestigationEvidence,
    [ciInvestigationEvidence[1]]);
}
