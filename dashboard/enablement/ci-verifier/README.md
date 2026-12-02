# CI verifier execution

Search for **CI verifier execution** as a Viewer or open it from Time and Tokens. The
daily point is the median elapsed time of the exact Platform verifier step on a
successful Platform job with a successful step in attempt 1 of a
`tryapparent/plow` repository-policy push to `main`. Days use workflow creation
in UTC. Reruns, scheduled runs, PR runs, skipped jobs and missing clocks contribute
no trend sample. Reruns remain visible in recent attempts and coverage. The median
uses the middle two samples when the count is even.

The graph and its counts use the same seven-day publication. Zero samples mean the
publication contains no matching measurement for that day. A missing publication or
incomplete Loki read is explicit. The observed bounds describe the earliest and
latest retained workflow creation clocks. GitHub retention and entirely missing runs
leave total source coverage unknown. A higher observed attempt number with absent
earlier receipts gives a lower bound on missing attempts. It does not imply failure.

Open a CI run to see its exact run/attempt, job and step IDs, clocks, outcomes and
intervals. Open the revision link to check the pinned Loki clock and SHA-256 and
copy its bounded Viewer request. The workflow queue uses first-attempt creation and
start. The job queue uses job creation and start. Whole-job time includes setup and
teardown. Step execution is the difference of the GitHub step clocks and may include
shell overhead. GitHub does not expose a measured attempt completion clock here.
Last job completion is a lower bound. Release waits and missing source clocks are
unknown.

The GitHub collector projects one allowlisted receipt from matching exact attempt
metadata and a complete terminal job inventory. The receipt contains neither raw
labels nor logs. After an upgrade, the next existing live sweep refreshes a bounded
seven-day Plow window, revisiting terminal attempts only for matching runs using its existing API budgets, credentials
and checkpoint. It reuses terminal archive receipts when available. Coverage fills
as the GitHub sweep drains and the hourly Restate publication arrives. The first
release may therefore show an empty or partial observation history before the first
complete source sweep. Other repository and workflow cohorts are outside this view.

The existing Dashboard delivery requires a passing Dashboard job on the exact
landed main commit. The controller applies the Load schema, updates the shared ETL
image and the already running GitHub collector when its pinned inputs change, and
provisions the native dashboard files on the protected Viewer. The hourly
PlowCycleTime handler reads the scoped Loki evidence. Bend2 determines cohorts,
latest receipts, intervals and medians. PostgreSQL publishes rows at one cutoff.

## Verification

Run `bash dashboard/enablement/verify.sh --ci-verifier` through the local build
runner. The synthetic GitHub API exposes first attempts, a rerun with a missing
preceding attempt, a skipped cohort due to event or branch, and a missing step
clock. The Viewer queries and MCP probes use the same provisioned targets and
expect 450 and 275 seconds with two samples per observed day, including one measured
zero. The exact evidence target yields 400 seconds for the step, 430 for the job,
five seconds for the job queue and two for the attempt queue.

At 1440 and 1024 pixels in Plow and Dark, tab to a CI run and open it with Enter.
Confirm the exact run and attempt, navigate to the revision receipt and exercise
the bounded query and copy control. Try attempt 2 on run 103 and confirm the exact
selection is empty. Search for the dashboard by title and open it again.
