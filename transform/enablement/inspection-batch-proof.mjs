import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";

export function verifyInspectionBatch(batchBinary, { clock, envelopeTrial, gitAction, gitSnapshot, gitBaseline, portfolio }) {
  const batchTrial = {
    ...envelopeTrial,
    id: "synthetic-inspection-batch",
    metric: "first-git-inspection-session-envelope-ms",
    estimator: "single-action",
    baselineFromMs: clock,
    maximumEnvelopeMs: 250,
    minBaselineSessions: 2,
    predictions: [
      { id: "slot-1", ordinal: 1 },
      { id: "slot-2", ordinal: 2 },
      { id: "slot-3", ordinal: 3 },
    ],
  };

  function batchReplay(outcome, trial = batchTrial, baseline = gitBaseline) {
    return JSON.parse(execFileSync(batchBinary, {
      input: JSON.stringify({ trial, baseline, outcome }), encoding: "utf8",
    }));
  }

  const batchOutcome = gitSnapshot(1000, [gitAction("a", 16, 200), gitAction("e", 900, 200),
    gitAction("c", 30, 200), gitAction("d", 20, 251), gitAction("c", 20, 250)]);
  const batchResult = batchReplay(batchOutcome);
  assert.deepEqual(batchResult.map(row => row.status), ["met", "missed", "insufficient_session_history"]);
  assert.deepEqual(batchResult.slice(0, 2).map(row => row.outcome.sessions[0].evidenceId), ["call-c-20", "call-d-20"]);
  assert.equal(portfolio(batchResult).verified, 2);
  const fileMetric = "first-file-inspection-session-envelope-ms";
  const fileResult = batchReplay(batchOutcome, { ...batchTrial, metric: fileMetric });
  assert.ok(fileResult.every(row => row.metric === fileMetric));
  assert.equal(portfolio(fileResult).verified, 2);
  assert.equal(portfolio([...batchResult, ...fileResult.map(row => ({ ...row, trialId: `file-${row.trialId}` }))]).verified, 0);
  const waitMetric = "first-codex-wait-tool-envelope-ms";
  const waitSource = snapshot => ({ ...snapshot,
    actions: snapshot.actions.map(row => ({ ...row, tool_name: "wait" })),
  });
  const waitResult = batchReplay(waitSource(batchOutcome), { ...batchTrial, metric: waitMetric }, waitSource(gitBaseline));
  assert.deepEqual(waitResult.map(row => row.status), ["met", "missed", "insufficient_session_history"]);
  assert.ok(waitResult.every(row => row.metric === waitMetric));
  assert.equal(portfolio(waitResult).verified, 2);
  assert.equal(portfolio([...batchResult, ...waitResult.map(row => ({ ...row, trialId: `wait-${row.trialId}` }))]).verified, 0);
  const mistyped = waitSource(batchOutcome);
  mistyped.actions.find(row => row.evidence_id === "call-d-20").tool_name = "exec";
  assert.deepEqual(batchReplay(mistyped, { ...batchTrial, metric: waitMetric }, waitSource(gitBaseline)).map(row => row.status),
    ["met", "insufficient_session_history", "insufficient_session_history"]);
  assert.deepEqual(batchReplay(gitSnapshot(1000, [...batchOutcome.actions].reverse())), batchResult);
  assert.deepEqual(batchReplay(gitSnapshot(999, batchOutcome.actions)).map(row => row.status),
    ["pending", "pending", "pending"]);
  assert.deepEqual(batchReplay(gitSnapshot(1000, batchOutcome.actions, true)).map(row => row.status),
    Array(3).fill("insufficient_session_history"));
  assert.throws(() => batchReplay(batchOutcome, { ...batchTrial, predictions: [
    { id: "same", ordinal: 1 }, { id: "same", ordinal: 2 },
  ] }));
  console.log("Native inspection batch verified stable slot assignment, misses, exclusions and pending windows");
}
