import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";

export function verifyCodexInvestigation(binary, { spendTrial, spendSnapshot, spendBaseline, spendLater, spendMet, portfolio }) {
  const codexBatchTrial = { ...spendTrial, id: "synthetic-codex-investigation", estimator: "single-action",
    metric: "first-priced-codex-investigation-request-usd-nano", maximumUsdNano: 250, minBaselineSessions: 2,
    predictions: [{ id: "codex-cost-1", ordinal: 1 }, { id: "codex-cost-2", ordinal: 2 }, { id: "codex-cost-3", ordinal: 3 }],
  };
  function codexInvestigation(snapshot) {
    return { ...snapshot, actions: snapshot.actions.map(row => ({ ...row,
      invocation_id: `invocation-${row.action_span_id}`, usage_source: "codex_history", action_source: "codex_history",
      action_timestamp_ns: row.source_timestamp_ns, action_line_sha256: "a".repeat(64),
      activity: "Investigate", activity_status: "classified",
    })) };
  }
  function codexBatch(outcome) {
    return JSON.parse(execFileSync(binary, { encoding: "utf8", input: JSON.stringify({
      trial: codexBatchTrial, baseline: codexInvestigation(spendBaseline), outcome,
    }) }));
  }
  const scopedCost = codexBatch(codexInvestigation(spendSnapshot(1000, spendLater)));
  assert.deepEqual(scopedCost.map(row => row.status), ["met", "missed", "insufficient_session_history"]);
  assert.equal(scopedCost[0].maximumUsdNano, 250);
  assert.equal(scopedCost[0].outcome.sessions[0].sessionKey, "codex-session-r");
  assert.equal(scopedCost[0].outcome.sessions[0].actionLineSha256, "a".repeat(64));
  assert.equal(Object.hasOwn(scopedCost[0].outcome.sessions[0], "runSpanId"), false);
  assert.equal(portfolio(scopedCost).verified, 2);
  assert.equal(portfolio([...scopedCost, spendMet]).verified, 0);
  const wrongAction = codexInvestigation(spendSnapshot(1000, spendLater));
  wrongAction.actions.find(row => row.event_id === "event-s-21").action_line_sha256 = "";
  assert.deepEqual(codexBatch(wrongAction).map(row => row.status), ["met", "insufficient_session_history", "insufficient_session_history"]);
  assert.ok(codexBatch(codexInvestigation(spendSnapshot(1000, spendLater, "price-v2")))
    .every(row => row.status === "insufficient_session_history"));
}
