# CI verifier execution on CI/CD

Open **CI/CD** from Overview. The line chart groups the seven-day publication into
batches of ten retained first attempts, newest first by workflow creation.
Equal creation clocks sort by run ID. A shorter oldest batch shows its
actual size. Each point reports the median elapsed time of measured successful
Platform verifier steps within its batch. An unmeasured batch leaves a gap.
Use the batch picker or point at the chart to see its duration and measured count. First attempts with missing clocks
or outcomes outside the measurement cohort count toward the batch but supply
no duration. Reruns remain visible in recent attempts and exact evidence.
Panel 3 shows measured and unmeasured counts for each batch, and panel 5
shows publication bounds and partial coverage. A publication from before
the batch fields were introduced yields no batch rows until it refreshes.

Grafana reads the median and batch counts prepared by Bend2 from
`plow_read.ci_verifier_run_cohorts`. The presentation keeps the saved
datasource rows available through Grafana MCP. The existing
`plow_read.ci_verifier_days` view still contains UTC-day statistics for
readers that need them. GitHub retention and entirely missing runs leave
total source coverage unknown.

Open a CI run to inspect its measured intervals. Follow **Selected run and
receipt** for the exact run, attempt, job and step IDs. Open **Verify source receipt** to check the pinned Loki clock and SHA-256
and copy its bounded Viewer request. The workflow queue uses first-attempt creation and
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
expect a 450-second median with four measured runs out of five, including a
measured zero. A second fixture verifies batches of ten and five and a batch
with no measured duration. The exact evidence target yields 400 seconds for the step, 430 for the job,
five seconds for the job queue and two for the attempt queue.

At 1440 and 1024 pixels in Plow and Dark, tab to a CI run and open it with Enter.
Confirm the exact run and attempt, navigate to the revision receipt and exercise
the bounded query and copy control. Try attempt 2 on run 103 and confirm the exact
selection is empty. Search for the dashboard by title and open it again.

## Investigate a CI slowdown through Grafana MCP

Use `grafana_api_request` to POST to `/api/ds/query` with `from` set to
`now-7d`, `to` set to `now`, and one query with `refId: A`,
`datasource: {uid: plow-runtime-postgres, type: postgres}`, `format: table`,
and `rawQuery: true`. Put the following in `rawSql`. The datasource UID is
part of the provisioned Viewer contract.

```sql
SELECT run_id, run_url, head_sha, run_created_ms, attempt_queue_ms, run_to_last_job_ms,
       started_jobs::text, last_jobs::text, cutoff_ms, window_start_ms, read_partial, conflicts, rejected
FROM plow_read.ci_run_investigation
WHERE attempt = 1 AND conclusion = 'success'
ORDER BY run_created_ms DESC, run_id DESC
LIMIT 50
```

The view is scoped to the exact Plow repository-policy main push cohort. Query
`plow_read.ci_verifier_days` at the same cutoff for sample counts and retained
coverage, including when the bounded query returns no runs. For a Platform-only
comparison, add `started_jobs ? 'platform'`
to the filter. A job named `telemetry` identifies an inventory with the separate
telemetry proof. Compare runs with comparable inventories before attributing a
change in median to a slower verifier.

To inspect one result, filter by its exact run ID and attempt. Select `jobs::text` for that run. The array
lists each job’s ID, reviewed name, conclusion, timestamps, allocation wait and
elapsed time. The nested `steps` array contains reviewed verifier steps and their
elapsed time. A skipped job shows that it did not run. The job inventory supports
observed selection; it contains no changed-path explanation. A null inventory
means the receipt predates the upgraded collector. Unreviewed job names remain
`Other jobs`, and arbitrary step labels and arguments are omitted.

The first-attempt end-to-end clock ends at the last observed job completion. It
is a lower bound on full workflow completion. Missing or invalid clocks and rerun
elapsed time through last job completion are null. A reviewed Platform step can report the native worker policy compile outcome
and its BuildKit elapsed time. Inspect each entry in `jobs::text` and compare
`steps[].nativeCompileOutcome` and `steps[].nativeCompileElapsedMs` across
Platform and Grafana integration on the same first attempt. A cache hit has
no compile duration. A missing, conflicting, or out-of-window log marker
leaves both fields unknown. A duplicate cold compile requires two compiled
outcomes on the same attempt. Use the run’s pinned evidence on **CI/CD**
to verify the source receipt. The source log is linked by the exact GitHub run, attempt and
job identity in the inventory.
