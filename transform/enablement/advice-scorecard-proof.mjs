import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { verifyCodexInvestigation } from "../advice-scorecard/spend-envelope/codex-investigation-proof.mjs";
import { verifyInspectionBatch } from "./inspection-batch-proof.mjs";
import { verifyRunTimeline } from "./run-timeline-scorecard-proof.mjs";

const binary = process.argv[2];
const sessionBinary = process.argv[3];
const clock = 1_800_000_000_000;
const trial = {
  id: "synthetic-trial",
  mode: "prospective",
  intervention: "a".repeat(40),
  registeredMs: clock + 10,
  baselineFromMs: clock,
  baselineToMs: clock + 10,
  outcomeFromMs: clock + 11,
  outcomeToMs: clock + 20,
  minSamples: 2,
  maxRatioBps: 8000,
};

function receipt(id, offset, sampleMs, attempt = 1) {
  return {
    runId: String(id),
    attempt,
    headSha: "a".repeat(40),
    runCreatedMs: clock + offset,
    jobId: "20",
    stepNumber: 5,
    sourceDigest: "b".repeat(64),
    sourceClock: "1800000000000000000",
    sourceHour: "500000",
    sampleMs,
  };
}

function snapshot(cutoff, receipts, readPartial = false) {
  return {
    publication: {
      cutoff_ms: clock + cutoff,
      window_start_ms: clock - 10,
      read_partial: readPartial,
      conflicts: 0,
      rejected: 0,
    },
    receipts,
  };
}

function score(baseline, outcome) {
  return execFileSync(binary, {
    input: JSON.stringify({ trial, baseline, outcome }),
    encoding: "utf8",
  });
}

const baseline = snapshot(10, [receipt(1, 0, 1000), receipt(2, 1, 1200), receipt(3, 10, 5000)]);
const recent = [receipt(4, 11, 900), receipt(5, 12, 1000), receipt(6, 13, null),
  receipt(5, 12, null, 2), receipt(7, 20, 5000)];
const outcome = snapshot(20, recent);
const original = score(baseline, outcome);
const report = JSON.parse(original);
assert.equal(report.status, "missed");
assert.equal(report.baseline.medianMs, 1100);
assert.equal(report.outcome.medianMs, 950);
assert.equal(report.outcome.sampleCount, 2);
assert.equal(report.outcome.receipts[0].sourceDigest, recent[0].sourceDigest);
assert.deepEqual(report.outcome.receipts.map(row => row.disposition),
  ["measured", "measured", "other_attempt", "no_prepared_measurement"]);
assert.equal(score(baseline, snapshot(20, [...recent].reverse())), original);
assert.equal(JSON.parse(score(baseline, snapshot(20, [receipt(4, 11, 800), receipt(5, 12, 960)]))).status, "met");
assert.equal(JSON.parse(score(baseline, snapshot(19, recent))).status, "pending");
assert.equal(JSON.parse(score(baseline, snapshot(20, recent, true))).status, "evidence_gap");
assert.equal(JSON.parse(score(baseline, snapshot(20, [...recent, recent[0]]))).outcome.coverage, "ambiguous_evidence");
assert.equal(JSON.parse(score(baseline, snapshot(20, [recent[0]]))).status, "insufficient_measurements");
assert.equal(JSON.parse(score(snapshot(20, baseline.receipts), outcome)).status, "baseline_after_registration");
assert.equal(JSON.parse(score(snapshot(20, baseline.receipts), null)).status, "baseline_after_registration");
const capped = Array.from({ length: 80 }, (_, i) => receipt(100 + i, 12, 1000));
assert.equal(JSON.parse(score(baseline, snapshot(20, capped))).outcome.coverage, "partial_publication");
console.log("Native advice scorecard verified misses, threshold equality, replay, and incomplete coverage");

const sessionTrial = {
  id: "synthetic-session-trial",
  mode: "prospective",
  registeredMs: clock + 1_000_000,
  baselineFromMs: clock,
  baselineToMs: clock + 900_000,
  outcomeFromMs: clock + 1_100_000,
  outcomeToMs: clock + 2_000_000,
  minSamples: 2,
  maxRatioBps: 8000,
};

function guardGroup(session, offset, spacing, mixed) {
  const start = clock + offset;
  const id = `group-${session}-${offset}`;
  const actions = Array.from({ length: Math.ceil(300_000 / spacing) }, (_, index) => ({
    id: `codex:${id}-action-${index}`,
    evidence_id: `call-${offset}-${index}`,
    start_ms: start + index * spacing,
    end_ms: start + (index + 1) * spacing,
    tool_name: mixed && index % 2 ? "exec" : "wait",
  }));
  return {
    thread_key: session,
    id,
    parent: `run-${offset}`,
    evidence_id: `push-${offset}`,
    start_ms: start,
    end_ms: start + 360_000,
    run_start_ms: start - 1000,
    run_end_ms: start + 361_000,
    run_status: "completed",
    timing_gaps: [],
    actions,
  };
}

function trace(cutoff, observations) {
  return {
    publication: { cutoff_ms: clock + cutoff, window_start_ms: clock - 10, partial: false },
    observations,
  };
}

function sessionScore(baseline, outcome) {
  return execFileSync(sessionBinary, {
    input: JSON.stringify({ trial: sessionTrial, baseline, outcome }),
    encoding: "utf8",
  });
}

const earlier = trace(900_000, [
  guardGroup("session-a", 1000, 38_000, true),
  guardGroup("session-a", 500_000, 32_000, true),
  guardGroup("session-b", 2000, 35_000, true),
]);
const later = trace(2_000_000, [
  guardGroup("session-a", 1_101_000, 60_000, false),
  guardGroup("session-c", 1_102_000, 60_000, false),
  guardGroup("session-d", 1_103_000, 60_000, false),
]);
const sessionReplay = sessionScore(earlier, later);
const sessionResult = JSON.parse(sessionReplay);
assert.equal(sessionResult.status, "met");
assert.equal(sessionResult.baseline.medianTwicePolls, 17);
assert.equal(sessionResult.outcome.medianTwicePolls, 10);
assert.deepEqual(sessionResult.outcome.sessions.map(row => row.sessionKey), ["session-c", "session-d"]);
assert.equal(sessionResult.outcome.sessions[0].actions[0].evidenceId, later.observations[1].actions[0].evidence_id);
const reversed = [...later.observations].reverse().map(group => ({ ...group, actions: [...group.actions].reverse() }));
assert.equal(sessionScore(earlier, trace(2_000_000, reversed)), sessionReplay);
const miss = trace(2_000_000, [guardGroup("session-c", 1_102_000, 44_000, false),
  guardGroup("session-d", 1_103_000, 44_000, false)]);
assert.equal(JSON.parse(sessionScore(earlier, miss)).status, "missed");
assert.equal(JSON.parse(sessionScore(earlier, trace(2_000_000, []))).status, "insufficient_session_history");
assert.equal(JSON.parse(sessionScore(null, later)).status, "insufficient_session_history");
assert.equal(JSON.parse(sessionScore(earlier, trace(1_200_000, []))).status, "pending");
const disputed = { ...later.observations[1], timing_gaps: [{ reason: "codex_conflicting_clocks" }] };
assert.equal(JSON.parse(sessionScore(earlier, trace(2_000_000, [disputed, later.observations[2]]))).status,
  "insufficient_session_history");
console.log("Native session scorecard verified separate sessions, exact actions, a miss, and missing history");

const envelopeBinary = process.argv[4];
const envelopeTrial = {
  id: "synthetic-git-envelope",
  metric: "standalone-git-status-tool-envelope-ms",
  estimator: "median",
  registrationMs: clock + 10,
  baselineCutoffMs: clock + 9,
  outcomeFromMs: clock + 11,
  outcomeToMs: clock + 1000,
  maximumMedianMs: 250,
  minSessions: 2,
};

function gitAction(session, start, duration) {
  return {
    session_key: session,
    run_span_id: `run-${session}`,
    action_span_id: `codex:${session}:${start}`,
    evidence_id: `call-${session}-${start}`,
    start_ms: clock + start,
    end_ms: clock + start + duration,
  };
}

function gitSnapshot(cutoff, actions, partial = false) {
  return { publication: { cutoff_ms: clock + cutoff, window_start_ms: clock, partial }, actions };
}

const gitBaseline = gitSnapshot(9, [gitAction("a", 1, 2), gitAction("b", 2, 4)]);

function gitReplay(outcome, baseline = gitBaseline) {
  return JSON.parse(execFileSync(envelopeBinary, {
    input: JSON.stringify({ trial: envelopeTrial, baseline, outcome }),
    encoding: "utf8",
  }));
}

const gitLater = [gitAction("a", 15, 400), gitAction("c", 30, 300),
  gitAction("c", 20, 200), gitAction("d", 21, 300), gitAction("e", 900, 200)];
const gitMet = gitReplay(gitSnapshot(1000, gitLater));
assert.equal(gitMet.status, "met");
assert.equal(gitMet.outcome.medianTwiceMs, 500);
assert.deepEqual(gitMet.outcome.sessions.map(row => row.evidenceId), ["call-c-20", "call-d-21"]);
assert.deepEqual(gitReplay(gitSnapshot(1000, [...gitLater].reverse())), gitMet);
assert.equal(gitReplay(gitSnapshot(1000, [gitAction("c", 20, 250), gitAction("d", 21, 251)])).status, "missed");
assert.equal(gitReplay(gitSnapshot(999, gitLater)).status, "pending");
assert.equal(gitReplay(gitSnapshot(1000, gitLater, true)).status, "insufficient_session_history");
assert.equal(gitReplay(gitSnapshot(1000, gitLater), gitSnapshot(10, gitBaseline.actions)).status,
  "insufficient_session_history");
assert.equal(gitReplay(gitSnapshot(1000, Array.from({ length: 81 }, (_, i) =>
  gitAction(`later-${i}`, 20 + i, 50)))).status, "insufficient_session_history");
console.log("Native Git envelope scorecard verified earliest observations, exact threshold, miss, and coverage");

const portfolioBinary = process.argv[5];
const gitMiss = gitReplay(gitSnapshot(1000, [gitAction("f", 20, 250), gitAction("g", 21, 251)]));
const gitPending = gitReplay(gitSnapshot(999, gitLater));

function portfolio(rows) {
  return JSON.parse(execFileSync(portfolioBinary, { input: JSON.stringify(rows), encoding: "utf8" }));
}

const counted = portfolio([sessionResult, gitMet, { ...gitMiss, trialId: "miss" },
  { ...gitPending, trialId: "pending" }, { ...report, scope: "ci_component" }]);
assert.equal(counted.verified, 3);
assert.equal(counted.met, 2);
assert.equal(counted.missed, 1);
assert.deepEqual(counted.results.map(row => row.disposition),
  ["met", "met", "missed", "pending", "supporting_evidence"]);
const overlap = portfolio([gitMet, { ...gitMet, trialId: "new-name" }]);
assert.equal(overlap.verified, 0);
assert.deepEqual(overlap.results.map(row => row.disposition), ["reused_outcome_action", "reused_outcome_action"]);
assert.equal(portfolio([gitMet, gitMiss]).results[0].disposition, "duplicate_trial");
const noReceipts = { ...gitMet, outcome: { ...gitMet.outcome, sessions: [] } };
assert.equal(portfolio([noReceipts]).results[0].disposition, "invalid_evidence");
const premature = { ...gitMet, outcome: { ...gitMet.outcome, cutoffMs: gitMet.outcomeToMs - 1 } };
assert.equal(portfolio([premature]).verified, 0);
assert.equal(portfolio([premature]).results[0].inputStatus, "met");
console.log("Native prediction portfolio verified misses, evidence gates, and duplicate-credit rejection");

const spendBinary = process.argv[6];
const spendTrial = {
  ...envelopeTrial,
  id: "synthetic-file-inspection-spend",
  metric: "first-priced-file-inspection-request-usd-nano",
  baselineFromMs: clock,
  maximumMedianUsdNano: 250,
  pricingRevision: "price-v1",
  attributionRevision: "attribution-v1",
};

function spendAction(session, start, estimate, event = `event-${session}-${start}`) {
  return {
    ...gitAction(session, start, 1),
    timestamp_ms: clock + start,
    estimated_usd_nano: estimate,
    codex_session_id: `codex-session-${session}`,
    event_id: event,
    source_timestamp_ns: `${clock + start}000000`,
    source_line_sha256: "e".repeat(64),
  };
}

function spendSnapshot(cutoff, actions, pricing = "price-v1", attribution = "attribution-v1") {
  const snapshot = gitSnapshot(cutoff, actions);
  snapshot.publication.pricing_revision = pricing;
  snapshot.publication.attribution_revision = attribution;
  return snapshot;
}

const spendBaseline = spendSnapshot(9, [spendAction("a", 1, 200), spendAction("b", 2, 250)]);
const spendLater = [spendAction("r", 20, 200), spendAction("s", 21, 300),
  spendAction("r", 20, 500, "z-later-sort"), spendAction("a", 22, 400)];

function spendReplay(outcome, baseline = spendBaseline, trial = spendTrial) {
  return JSON.parse(execFileSync(spendBinary, {
    input: JSON.stringify({ trial, baseline, outcome }), encoding: "utf8",
  }));
}

const spendMet = spendReplay(spendSnapshot(1000, spendLater));
assert.equal(spendMet.status, "met");
assert.equal(spendMet.outcome.medianTwiceUsdNano, 500);
assert.deepEqual(spendMet.outcome.sessions.map(row => row.eventId), ["event-r-20", "event-s-21"]);
assert.equal(spendMet.outcome.sessions[0].sourceLineSha256, "e".repeat(64));
assert.deepEqual(spendReplay(spendSnapshot(1000, [...spendLater].reverse())), spendMet);
assert.equal(spendReplay(spendSnapshot(1000, spendLater, "price-v2")).status, "insufficient_session_history");
assert.equal(spendReplay(spendSnapshot(1000, spendLater, "price-v1", "attribution-v2")).status,
  "insufficient_session_history");
assert.equal(spendReplay(spendSnapshot(999, spendLater)).status, "pending");
assert.equal(spendReplay(spendSnapshot(1000, [spendAction("r", 20, 250), spendAction("s", 21, 251)])).status, "missed");
assert.equal(spendReplay(spendSnapshot(1000, Array.from({ length: 161 }, (_, i) =>
  spendAction(`later-${i}`, 20 + i, 50)))).status, "insufficient_session_history");
assert.equal(portfolio([spendMet]).verified, 1);
const reusedCharge = { ...spendMet, trialId: "other-spend",
  outcome: { ...spendMet.outcome, sessions: spendMet.outcome.sessions.map(row =>
    ({ ...row, actionSpanId: `${row.actionSpanId}-alternative` })) } };
assert.equal(portfolio([spendMet, reusedCharge]).verified, 0);
const waitSpendTrial = { ...spendTrial, id: "synthetic-priced-wait", metric: "first-priced-wait-request-usd-nano" };
const typedWaitSpend = snapshot => ({ ...snapshot,
  actions: snapshot.actions.map(row => ({ ...row, tool_name: "wait" })),
});
const waitSpendOutcome = typedWaitSpend(spendSnapshot(1000, spendLater));
const waitSpendMet = spendReplay(waitSpendOutcome, typedWaitSpend(spendBaseline), waitSpendTrial);
assert.equal(waitSpendMet.status, "met");
assert.equal(waitSpendMet.metric, waitSpendTrial.metric);
assert.equal(portfolio([waitSpendMet]).verified, 1);
assert.equal(portfolio([spendMet, waitSpendMet]).verified, 0);
waitSpendOutcome.actions.find(row => row.event_id === "event-s-21").tool_name = "exec";
assert.equal(spendReplay(waitSpendOutcome, typedWaitSpend(spendBaseline), waitSpendTrial).status, "insufficient_session_history");
console.log("Native spend scorecard verified revision drift, exact receipts, distinct sessions and fractional medians");

verifyCodexInvestigation(process.argv[7], { spendTrial, spendSnapshot, spendBaseline, spendLater, spendMet, portfolio });

verifyInspectionBatch(process.argv[7], { clock, envelopeTrial, gitAction, gitSnapshot, gitBaseline, portfolio });
verifyRunTimeline(process.argv[8], portfolio, process.argv[7]);
