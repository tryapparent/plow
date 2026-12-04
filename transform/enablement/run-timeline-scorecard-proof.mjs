import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";

export function verifyRunTimeline(binary, portfolio, batchBinary) {
  const clock = 1_800_000_000_000;
  const trial = {
    id: "synthetic-run-timeline",
    metric: "first-completed-agent-run-elapsed-ms",
    estimator: "median",
    registrationMs: clock + 10,
    baselineFromMs: clock,
    baselineCutoffMs: clock + 9,
    outcomeFromMs: clock + 11,
    outcomeToMs: clock + 1000,
    maximumMedianMs: 250,
    minSessions: 2,
  };

  function run(session, start, duration, status = "completed") {
    return { session_key: session, run_span_id: `run:${session}:${start}`, start_ms: clock + start,
      end_ms: clock + start + duration, status };
  }

  function snapshot(cutoff, runs, partial = false, windowStart = -1) {
    return { publication: { cutoff_ms: clock + cutoff, window_start_ms: clock + windowStart, partial }, runs };
  }

  const baseline = snapshot(9, [run("a", 1, 2), run("b", 2, 4)]);

  function replay(outcome) {
    return JSON.parse(execFileSync(binary, {
      input: JSON.stringify({ trial, baseline, outcome }), encoding: "utf8",
    }));
  }

  const late = [run("a", 20, 600), run("c", 30, 600), run("c", 20, 200),
    run("d", 21, 300), run("e", 900, 100), run("f", 27, 24, "running")];
  const met = replay(snapshot(1000, late));
  assert.equal(met.status, "met");
  assert.equal(met.outcome.medianTwiceMs, 500);
  assert.deepEqual(met.outcome.sessions.map(row => row.runSpanId), ["run:c:20", "run:d:21"]);
  assert.deepEqual(replay(snapshot(1000, [...late].reverse())), met);
  assert.equal(replay(snapshot(1000, [run("c", 20, 250), run("d", 21, 251)])).status, "missed");
  assert.equal(replay(snapshot(999, late)).status, "pending");
  assert.equal(replay(snapshot(1000, late, true)).status, "insufficient_session_history");
  assert.equal(replay(snapshot(1000, late, false, 12)).status, "insufficient_session_history");
  assert.equal(portfolio([met]).verified, 1);
  assert.equal(portfolio([met, { ...met, trialId: "duplicate-run" }]).verified, 0);
  const batchTrial = {
    ...trial,
    estimator: "single-action",
    maximumEnvelopeMs: 250,
    minBaselineSessions: 2,
    predictions: [{ id: "run-slot-1", ordinal: 1 }, { id: "run-slot-2", ordinal: 2 }, { id: "run-slot-3", ordinal: 3 }],
  };
  const batch = JSON.parse(execFileSync(batchBinary, {
    input: JSON.stringify({ trial: batchTrial, baseline, outcome: snapshot(1000, late) }),
    encoding: "utf8",
  }));
  assert.deepEqual(batch.map(row => row.status), ["met", "missed", "insufficient_session_history"]);
  assert.deepEqual(batch.slice(0, 2).map(row => row.outcome.sessions[0].runSpanId), ["run:c:20", "run:d:21"]);
  assert.equal(portfolio(batch).verified, 2);
  console.log("Native run timeline scorecard verified exact completed runs, boundary clipping and duplicate credit");
}
