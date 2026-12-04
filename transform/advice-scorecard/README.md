# Advice scorecard

The session scorecard tests an agent behavior against observed actions in
comparable windows. The CI verifier replay measures a component clock and
has its own `ci_component` scope. Count scored prospective session trials
toward the agent prediction total.

## Portfolio accounting

Replay each trial with its original frozen registration and baseline. Combine
the resulting JSON files in an array with `jq -s` and pass it to
`prediction-portfolio`. It counts closed, covered prospective session
verdicts with exact outcome actions. A miss counts as a verified prediction.
A pending window, insufficient outcome or historical or CI component replay
stays visible. Repeated trial IDs and reused outcome actions withhold credit
from all affected entries.

The portfolio audits scorer output from private local replays. Keep the
input hash checks in the replay workflow. The portfolio verifies the reported
cutoff and evidence shape using the scorecards and has no source access.

## Guarded push observation

Use [the bounded session query](session-evidence.sql) through the same Viewer
query contract described below. Save the JSON cell unchanged. It carries the
scoped T3 session key, completed run span, guarded push group and exact Codex
invocation and evidence IDs. It omits command previews and output. A publication
returns at most 80 guarded push groups and 64 actions per group.

For each group, anchor at its first observed Codex wait or process poll with
an envelope of at least 30 seconds. Measure the next five minutes if the
verified group and completed run contain the interval. Require the interval
to fit inside the trial's cohort window. Count distinct observed wait/poll
actions that begin in that interval. The baseline uses both `wait` and `exec`
actions. The outcome uses `wait` throughout. Use the earliest qualifying
group once per scoped T3 session in each arm. Prospective outcome sessions
exclude the frozen baseline's sessions. Historical replay can compare two
intervals in the same session.

Groups with unknown or disputed Codex clocks are outside the comparison, as
are groups that hit the action cap or have no exact session and run evidence.
An unavailable baseline, bounded-out coverage or too few eligible sessions
returns `insufficient_session_history`. A later snapshot may resolve a
pending outcome. `medianTwicePolls` is twice the median, preserving half-poll
medians without rounding before the ratio check.

Use the trial fields described below and pass the combined request to
`session-advice-scorecard`. The intervention for this metric is using
the blocking wait tool alone to observe the running guarded push, so the trial
does not need a commit. Observational arms can differ in workload and harness
configuration. The outcome counts agent calls in a fixed observation window
and does not establish wall-clock delivery gains or token savings.

## Standalone Git status envelope

Export [the Git status capture](queries/git-status.sql) through the Viewer.
It retains exact `git status --short --branch` actions with request and result
clocks inside completed coding-agent runs. Only session, run and action locators
and interval clocks leave the datasource. Each replay keeps the earliest eligible
action per session. The later cohort excludes baseline sessions and each entire
tool envelope must fit inside the forecast window.

Run `git-envelope-scorecard` using the request format below. Set the trial
`metric` to `standalone-git-status-tool-envelope-ms` and `estimator` to
`median`. The remaining fields are `id`, `registrationMs`,
`baselineCutoffMs`, `outcomeFromMs`, `outcomeToMs`, `maximumMedianMs`
and `minSessions`. Freeze the complete baseline with the trial before the
outcome window begins. Both cohorts require covered, uncapped exports and the
minimum number of distinct sessions. `medianTwiceMs` preserves fractional
millisecond medians. The score concerns the observed request-to-result
envelope, which includes tool and harness time.

## Inspection latency prediction batch

Export [the Git inspection capture](queries/git-inspection-batch.sql) with
the frozen UTC bounds. It contains exact Git inspection action spans in
completed runs and excludes the standalone Git status command already
covered by its own forecast. Use [the File inspection capture](queries/file-inspection-latency.sql)
for the File inspection metric. Both queries project paired action clocks
inside completed runs. The evaluator takes the earliest eligible
action per later session, excludes all baseline sessions, and orders the
result by start clock, scoped session key and exact action ID.

Run `inspection-batch-scorecard` using the request format below. Set
`metric` to `first-git-inspection-session-envelope-ms` or
`first-file-inspection-session-envelope-ms` to match the capture. Set `estimator`
to `single-action`. In addition to the Git forecast clock fields, freeze
`baselineFromMs`, `maximumEnvelopeMs`, `minBaselineSessions`, and
the `predictions` array of unique IDs and consecutive ordinals starting
at one. A batch produces an array of individual scorecards that can be
added to the portfolio. Each slot measures one action from one distinct
session. A closed window with fewer eligible sessions than slots leaves
the remaining forecasts as insufficient history.

For `first-codex-wait-tool-envelope-ms`, export
[the wait-tool capture](queries/wait-tool-latency.sql). It requires a paired
Codex `wait` invocation directly under a completed T3 run. The same batch
scorer verifies the tool name and preserves the exact action and evidence
IDs. The elapsed envelope covers the agent's request through the tool's
result. The capture does not retain the target operation or its runtime.

## Priced File inspection request

Export [the spend capture](queries/file-inspection-spend.sql) through the
Viewer. Replace the two window markers with the frozen UTC millisecond
bounds for that capture. The query keeps estimated requests with exact
usage receipts and File inspection action links in completed agent runs.
The scorer takes the earliest matched request per session and excludes
baseline sessions from the outcome. It preserves receipt IDs, source
clocks and digests, and checks both pricing and attribution revisions.

Run `spend-envelope-scorecard` using the request format below. Set the
trial `metric` to `first-priced-file-inspection-request-usd-nano` and
`estimator` to `median`. Use the Git forecast clock and cohort fields,
add `baselineFromMs`, `pricingRevision` and `attributionRevision`,
and replace the threshold with `maximumMedianUsdNano`. The output's
`medianTwiceUsdNano` preserves fractional medians. The score pertains
to matched model requests under the frozen estimates. It provides no
measurement of the amount saved or the tool action's share of a charge.

For `first-priced-wait-request-usd-nano`, use the
[wait-linked spend capture](queries/wait-request-spend.sql) with the same
median replay fields. Require the exact usage receipt to match a typed
Codex `wait` invocation in a completed T3 run. Keep both the receipt
timestamp and the paired action interval inside the cohort window. The forecast measures the
estimated model request amount at the frozen revisions. Portfolio credit
is deduplicated by both the billed request and its linked action.

For `first-priced-codex-investigation-request-usd-nano`, use the
[Codex investigation capture](queries/codex-investigation-request-spend.sql)
and `inspection-batch-scorecard` with `estimator` set to `single-action`.
Freeze `maximumUsdNano`, `pricingRevision`, and `attributionRevision`
in addition to the batch clocks, minimum baseline cohort and slots.
The batch takes the first estimated model request with a classified
Investigate receipt and one exact action in each later Codex session.
Each sample preserves the invocation and both source receipt locators.
The Codex session key supplies scope directly. The observed request
amount includes the full model request under the frozen pricing policy.

## Completed agent-run duration

Export [the timeline capture](queries/run-timeline.sql) through the Viewer.
It uses the separate two-hour Time and Tokens publication and retains exact
scoped T3 evidence for completed runs. The scorer excludes intervals touching
the publication boundaries and takes each later session's earliest eligible
completed run wholly contained in the frozen outcome window.

Run `run-timeline-scorecard` using the request format below. Set the trial
`metric` to `first-completed-agent-run-elapsed-ms` and `estimator` to
`median`. Use the Git forecast clock and threshold fields and add
`baselineFromMs`. The output measures elapsed time across observed agent
runs. It keeps the outcome pending when the source cutoff falls short and
withholds a verdict when the source has already aged out of the window.

The batch scorer also accepts this timeline capture with
`metric: first-completed-agent-run-elapsed-ms` and `estimator: single-action`.
Freeze the slot IDs, ordinal order and elapsed-time threshold using the same
fields as the inspection latency batch. Each populated slot carries its
original completed run key and paired clocks.

For `first-completed-agent-run-observed-wait-ms`, use the
[timeline capture with classified segments](queries/run-timeline-wait.sql)
and the median scorer. A run must have a contiguous, ordered partition of
its elapsed interval, with paired clocks for every segment. The metric sums
published `process_wait` and `wait_group` segments and preserves both clocks
and the classification of every counted interval. A fully partitioned run
can have zero classified wait time. The interval projection measures observed
waits but carries no command or tool receipt IDs. Both timeline metrics use
the same run identity for portfolio deduplication.

## CI verifier component replay

Replay one prediction about the elapsed Platform verifier step on Plow's
repository-policy pushes to `main`. The scorecard compares medians of prepared
first-attempt measurements in two half-open UTC windows. It checks whether the
outcome median is at most `maxRatioBps / 10000` times the baseline median.
Each scored window must have at least `minSamples` exact measurements and the
baseline median must be positive. The output retains the run, attempt, commit,
job, step and pinned source receipt for each selected observation, including
nonmeasured attempts and observations above the target.

The verdict `met` or `missed` applies to the threshold. Windows with too few
measurements, an open outcome or an evidence gap retain their rows and status.
Missing or disputed publication evidence, truncation that may affect the
window, and a measured observation without its source locator withhold a
verdict. A retained window has the documented limits of the CI verifier
publication, including unknown total source coverage. A successful observed
first attempt contributes when its Platform job and verifier step succeeded and
the step clocks were measured. Read the other attempt dispositions alongside
the comparison.

The compiler and stdin adapter are shared with Transform. A standalone native
entry point gives replay the same policy for private captures and synthetic
verification. This comparison uses published measurements and receipt
locators, so it needs no new data collector or service. Adjacent cohorts can
vary in cache state, job mix and concurrent repository changes. A median change
describes the observed cohort. Attributing it to a particular intervention needs
comparable job inventories or a controlled trial.

## Capture and replay

Use the existing [CI verifier Viewer query contract](../../dashboard/enablement/ci-verifier/README.md#investigate-a-ci-slowdown-through-grafana-mcp)
and substitute [evidence.sql](evidence.sql) for the example query. Save the JSON
text in the returned frame's first cell as a private file. The query returns the
latest 80 receipts. The evidence is usable for a window beyond the earliest
returned timestamp even if the query hit the cap. The policy treats a window
that includes or precedes that timestamp as potentially truncated.

Record a private trial JSON object with a stable `id`, a `mode` of
`historical` or `prospective`, the full `intervention` commit SHA,
`registeredMs`, `baselineFromMs`, `baselineToMs`, `outcomeFromMs`,
`outcomeToMs`, `minSamples`, and `maxRatioBps`. For historical replay
set `registeredMs` to zero and keep the result labeled historical. You can
use a single snapshot for both historical windows.

For a prospective trial, freeze the trial file and baseline evidence before
the outcome window begins. Record both SHA-256 digests with the registration
timestamp where they can be independently checked. The baseline cutoff must
be at or before registration. Capture new outcome evidence after the fixed
window and keep the original baseline. Replays use the same files and
scorecard version.

```sh
# Use the existing guarded runner on Clanker, with a private job directory.
t3-build -- node transform/advice-scorecard/build.ts "$job"
jq -n --slurpfile trial "$job/trial.json" --slurpfile baseline "$job/baseline.json" \
  --slurpfile outcome "$job/outcome.json" \
  '{trial: $trial[0], baseline: $baseline[0], outcome: $outcome[0]}' |
  "$job/advice-scorecard"
```

Run `t3-build -- bash transform/enablement/verify.sh --advice-scorecard` to
build the same executable and replay a synthetic miss, an exact threshold
match, a pending trial and evidence gaps. The session replay exercises disjoint
cohorts, exact actions, a miss and insufficient history. Only synthetic
measurements belong in the repository.
