# Load

Load persists prepared execution facts and ranking snapshots in PostgreSQL. Transform owns execution identity, clocks, coverage, classification and rank. Load preserves those values and uses the database to enforce write ordering, replay and transactional publication.

## Write interface

Use Node 22.18 or newer and the PostgreSQL 17 or newer `psql` client. The CLI reads one UTF-8 JSON object from stdin and writes a receipt after PostgreSQL completes the transaction. Configure standard libpq connection inputs `PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER` and `PGPASSFILE` or an injected `PGPASSWORD`. Set a connection timeout through `PGCONNECT_TIMEOUT` when the caller needs one.

| Command | Prepared input | Receipt |
| --- | --- | --- |
| `node load/postgres/publish.ts upsert` | `{version, cutoffMs, executions}` | `{version, cutoffMs}` |
| `node load/postgres/publish.ts publish` | `{version, windowStartMs, cutoffMs, executions, rankings, coverage}` | `{snapshotId, publishedAt}` |

Version is a positive integer. Source clocks are integer Unix milliseconds. An execution has stable string `source`, `sessionId` and `invocationId`. It can carry nullable `threadId`, `startMs`, `endMs`, `durationMs` and `category`. The full execution object is persisted as evidence. Send each execution identity once per batch. Ranking rows supply `rank`, `category`, `runtimeMs`, `executionCount` and `affectedThreadCount`. Coverage includes `activeThreadCount`. Empty ranking and invocation arrays are valid.

Canonical rows advance by `(cutoffMs, version)`. An older observation leaves a newer row intact. Reusing the same observation key for a different execution is a conflict. A publication atomically upserts the canonical batch, records the cutoff, version, coverage and database publication clock, and publishes immutable rankings and drill-down rows. Snapshot IDs in receipts are decimal strings so clients can round-trip the PostgreSQL bigint.

Retry the frozen request after a lost connection or missing receipt. The snapshot key is `(cutoffMs, version)`. A matching prepared payload returns the original ID and clock. JSON object key order is immaterial. Keep array order and numeric representations stable. Reusing a publication key for a different payload returns SQLSTATE `23505`. Platform incorporates newly arrived evidence in the next cutoff. A failed transaction publishes nothing. Application errors report a SQLSTATE when available and omit raw payloads.

## Read interface

Connect to database `plow` as `plow_dashboard`. The login inherits `plow_reader`, which grants SELECT on four views.

| View | Columns |
| --- | --- |
| `plow_read.snapshots` | `snapshot_id`, `version`, `window_start_ms`, `cutoff_ms`, `published_at`, `coverage`, `active_thread_count` |
| `plow_read.latest_snapshot` | Same columns. Selects one snapshot by greatest cutoff, breaking ties with greatest version. |
| `plow_read.rankings` | `snapshot_id`, `rank`, `category`, `runtime_ms`, `execution_count`, `affected_thread_count` |
| `plow_read.invocations` | `snapshot_id`, `source`, `session_id`, `invocation_id`, `thread_id`, `start_ms`, `end_ms`, `duration_ms`, `category`, `evidence` |

Use `snapshot_id` to join metadata, ranking and invocation facts. Pin the ID for drill-down queries that run later. Rank order is explicit in `rank`. A `LEFT JOIN` keeps the metadata for a publication with no ranking rows.

```sql
SELECT s.*, r.rank, r.category, r.runtime_ms, r.execution_count, r.affected_thread_count
FROM plow_read.latest_snapshot AS s
LEFT JOIN plow_read.rankings AS r USING (snapshot_id)
ORDER BY r.rank;
```

`published_at` is a database `timestamptz`. `cutoff_ms` is the source watermark, independently of publication time. Preserve both clocks when displaying freshness and use the published coverage for gaps. Unknown execution clocks remain SQL NULL. Historical drill-down reads use the published invocation rows, so later canonical updates do not change their evidence.

Query `plow_read.pr_operation_ownership(repository, from_ms, to_ms)` for up to 48 hours of explicit PR tool evidence. The read uses the collector's screened PR input preserved by Transform on each paired span. PostgreSQL joins the evidence to that span's credited time and original charge receipts. Each row has the full call clocks and the time and charge evidence within the requested bounds. A shared call has one row with its full target set, one measured duration and each original estimated charge once. A wrapper with additional unscoped work carries its full cost under the same row with `has_unscoped_work` true. A single target with other work has mixed ownership. A missing charge amount stays null. Attribution attaches to the recorded call, and the PR coverage functions continue to require complete delivery windows. Query all target PRs from the shared row together when comparing their operation evidence.

## Overview publication

Run `node load/postgres/publish.ts publish-overview` with Transform's prepared version 1, 2 or 3 overview on stdin. It supplies `version`, `windowStartMs`, `cutoffMs`, `coverage`, `workShare`, `operations`, and `activeThreads`. Load assigns its own overview snapshot ID and publication clock, then writes all rows in one PostgreSQL transaction. PostgreSQL owns transaction isolation, durable identity and grants. Transform owns work-share calculation, category totals, coverage and phase attribution.

`workShare` supplies `ratio`, `measuredThreadCount`, `denominatorMs`, `measuredMs`, `gapMs`, and `buckets`. Both versions express a per-thread mean as a fraction from 0 to 1. Versions 2 and 3 use provider run time outside observed tools in the numerator and measured run and admission time in the denominator. Version 1 uses all measured provider time in its numerator. Use the source cutoff as the point timestamp. Unmeasured ratios and unknown time totals are null. Bucket rows supply `bucket` and `runtimeMs`. Operation rows supply `category`, `operation`, `runtimeMs`, and `executionCount`. Active threads supply `threadKey`, nullable `title`, `status`, `observedAtMs`, and `phases` with `phase`, nullable `startMs`, and nullable `endMs`.

The overview receipt uses `snapshotId` and `publishedAt`. A matching replay at `(cutoffMs, version)` returns the original receipt. A conflicting payload at that key fails with SQLSTATE `23505`. Overview and ranking snapshots have independent IDs and preserve their existing read paths. The Dashboard reader can query these views.

| View | Columns |
| --- | --- |
| `plow_read.overview_snapshots` | `snapshot_id`, `version`, `window_start_ms`, `cutoff_ms`, `published_at`, `coverage`, `denominator_ms`, `measured_ms`, `gap_ms`, `work_share_ratio`, `measured_thread_count` |
| `plow_read.latest_overview` | Same columns, newest cutoff then version |
| `plow_read.overview_work_share` | `snapshot_id`, `bucket`, `runtime_ms` |
| `plow_read.overview_operations` | `snapshot_id`, `category`, `operation`, `runtime_ms`, `execution_count` |
| `plow_read.overview_active_threads` | `snapshot_id`, `thread_key`, `title`, `status`, `observed_at` |
| `plow_read.overview_thread_phases` | `snapshot_id`, `thread_key`, `phase_index` (one-based), `phase`, `phase_start`, `phase_end` |

Join detail views by `snapshot_id`, and use `thread_key` to join thread and phase rows. The observation and phase times are `timestamptz`. Keep the selected overview ID stable across panels or later drill-down reads. Plot `work_share_ratio` from `overview_snapshots` by `cutoff_ms` within a single version. Versions can coexist at a cutoff and replay independently.

## Thread trace publication

Run `node load/postgres/publish.ts publish-thread-traces` with Transform's version 1 thread publication on stdin. Load atomically replaces the current 48-hour publication and preserves the same receipt when a matching payload is replayed at the current cutoff. A different payload at that cutoff fails with SQLSTATE `23505`. A late invocation with an older cutoff leaves the current publication in place.

Use `plow_read.thread_trace_publication` for the window, cutoff, publication clock and collection coverage. Use `plow_read.thread_trace_threads` for the count of unknown timings per scoped thread key. The optional `timing_gaps` array contains a closed set of reason codes and positive counts that sum to `unknown`. An empty array records an observed zero, and SQL null represents a publication that omitted the breakdown. PostgreSQL validates the safe shape and stores the supplied counts atomically with the trace so the same-cutoff replay retains the same digest and receipt. The optional `timing_gap_windows` array is stored with the same snapshot. Its endpoints use zero for an open bound. The array contains one window per gap up to 64 and one unbounded window above that limit. A null value means the publication predates gap windows. Read overlapping intervals and parent IDs from `plow_read.thread_trace_spans`, keyed by `thread_key` and `id`. PostgreSQL readers see one complete publication throughout a single query.

The publication's nullable `diagnostics` holds Extract's affected scan intervals and Bend2's count of conflicting receipt revisions. Load checks the wire shape and the permitted codes before storing the diagnostics with the same cutoff, publication clock and digest as the spans. Previous publications read as SQL NULL. The same-cutoff replay rule also applies to the diagnostic payload. A backfill at an older cutoff leaves the current result in place.

The read view exposes a structured `classification` field (128 UTF-8 bytes) when supplied by Transform. Prepared spans can include `toolName` (up to 128 UTF-8 bytes) and `toolInput` (up to 2,048 UTF-8 bytes). Extract and Transform supply the safe tool details. The read view exposes `tool_name` and `tool_input` as text. Existing publications and spans with missing details read as empty strings in the new columns. Apply the additive migration with `migrate.sh --schema-only` before updating the worker and Dashboard reader.

Load joins critical-path intervals to waterfall spans using only the scoped thread key, interval start, and span ID. Materializing those keys prevents the joins from spilling repeated copies of the input thread JSON. Trace publication limits PostgreSQL temporary files to 256 MiB per backend for the transaction, including its internal publication steps. If PostgreSQL reaches that limit, the attempt rolls back and the previous cutoff remains available for Dashboard readers while Restate handles the failure. The writer input, digest, and publication receipt are unchanged.

Read `plow_read.thread_file_reads` for repeated paths, inferred read counts and latest call clocks keyed by thread and run. The same trace transaction persists Bend2's prepared per-thread records. Earlier publications without this field yield no rows.

The same trace transaction stores the prepared repository file revisit report. `plow_read.repository_file_revisits` exposes its counts and example coordinates. `plow_read.repository_file_revisit_publication` exposes the window and availability, including earlier trace publications without this report.

The time and spend anomaly views expose recent observation counts and prior and recent means per observation. Time values use milliseconds and spend values use billionths of a US dollar. `time_anomalies.observed_commit` identifies the GitHub repository, run, attempt and head of a representative receipt when known. This provides a lead for investigating the regression. Older publications leave these fields null.

## Estimated spend publication

The `publish-spend` writer stores one prepared window at a time. Readers can
join the cutoff in `plow_read.spend_latest`, `spend_by_activity`, `spend_by_hour`, `spend_by_day`
and `spend_receipts`. Estimates are stored in billionths of a US dollar.
The category and cumulative totals include priced requests with unknown
activity. Receipt status and counts distinguish missing prices, unresolved
source evidence and windows with no priced usage. Same-cutoff replay returns
the original receipt and a newer cutoff atomically replaces the whole window.

`spend_receipts.source_action` contains an invocation ID and source locator
when the usage interval retained a single tool action with an explicit
matching turn. Use it with the receipt session ID to find the corresponding
tool span. This association describes the available evidence. Other activity
can contribute to the cost, and incomplete collection can omit actions.
Earlier publications and rows without this evidence return SQL NULL. The
activity reference remains the representative locator used by activity reporting.

## Candidate and migrations

The Compose fragment is [enablement/deploy/compose.yaml](enablement/deploy/compose.yaml). Include it by path when assembling another Compose project so its relative migration mount resolves beside the fragment. It provisions a project-local volume and `postgres` on the Compose network. PostgreSQL has no published host port. Supply three distinct private password files through `PLOW_PG_ADMIN_FILE`, `PLOW_PG_WRITER_FILE` and `PLOW_PG_READER_FILE`.

```bash
docker compose -f load/enablement/deploy/compose.yaml -p plow-load-candidate up -d --wait postgres
bash load/enablement/deploy/migrate.sh -f load/enablement/deploy/compose.yaml -p plow-load-candidate
```

Start consumers after the migration command succeeds. The bootstrap administrator `postgres` owns migrations. The writer login `plow_ingest` receives execute access to the Load write functions. Reapply migrations to reconcile application login passwords and preserve the existing volume. The administrator password initializes a new volume through the PostgreSQL image. Rotate that account in the database before replacing its file on an existing volume. Add future schema changes as new numbered SQL migrations, leaving applied migrations intact. Reapplying a previous application revision does not roll back schema changes.

For the overview upgrade, run the new release's `migrate.sh --schema-only` with the live project's existing Compose arguments. The runner streams its release's migrations into the existing container and leaves application passwords in place. Apply the migration first, then deploy the Platform writer. Switch Dashboard after verifying a real, nonempty overview through the reader role. A writer rollback can use the existing ranking path with the additive schema present.

Run `bash load/enablement/verify.sh` for a clean candidate with synthetic fixtures. It discards a completed write's client receipt, verifies a retry by independent database read, holds a write open while reading the previous publication, checks rollback and permissions, and reapplies migrations. It removes the isolated project and its volume after verification. The fragment is opt-in and the legacy Plow deployment remains the live entry point.

## Production recovery

Clanker runs Load on the rootless Docker context as Compose project `plow-load`. Use the pinned release's Compose fragment and the existing private environment file when starting or reapplying the project. The same project name keeps the `plow-load_plow_pg_data` volume and `plow-load_default` network. Authorized consumers on that network connect to `postgres:5432` and database `plow` with their existing role secret. The service publishes no host port.

The tracked `unless-stopped` policy restarts PostgreSQL after an unexpected process exit or when the enabled rootless Docker daemon returns after reboot. An intentional operator stop is preserved. To start a deliberately stopped instance, run `docker compose` with the production project, release and environment arguments and use `up -d --wait postgres`. Verify the database health and inspect the restart policy after reapply. Apply new migrations through `migrate.sh` when the release includes them.

For a restart-policy-only update on a running instance, read `services.postgres.restart` from the new release's `docker compose config --format json` and apply that value with `docker update --restart` to the existing project container. Read back the policy, health and volume. This updates the policy without replacing the running container. A later Compose reapply from a different release path can replace the container because the migration bind mount changes. Schedule that reapply with the usual maintenance window and preserve the named volume and secret files.

The isolated verification suite asks the PostgreSQL process to exit without issuing a Docker stop. It checks that Docker restarts the same container and that the read-only views and original publication receipt still match afterward.

## PR cycle time

`publish-pr-cycle-time` accepts the prepared Bend2 report. PostgreSQL publishes the 28 days atomically through `plow_read.pr_cycle_time`. Each row supplies a UTC day, measured merge count, nullable p50, p90 and p95 in milliseconds, the source cutoff, a scan partial flag and the prepared hourly summaries for that day. `plow_read.pr_cycle_time_by_hour` exposes the recorded hourly buckets with duration sample counts and p99. Publications from earlier workers have no hourly summaries. Older cutoffs leave the latest report intact. Repeating a cutoff with different contents fails visibly.

`plow_read.repository_pr_cycle_samples` exposes the prepared phase durations and observed spend before and after PR open. Read `spend_status` alongside the phase amounts. Only measured spend is a complete estimate. The additive observed total field exposes the already combined spend from Transform. Older snapshots leave absent phase and total fields null.

The thread trace publication also exposes `plow_read.thread_critical_path` with `thread_key`, `classification`, `start_ms`, and `end_ms`. The critical-path classification is the span activity classification. The trace span view retains command and activity classifications independently. Rows are replaced within the trace publication transaction. Readers intersect intervals with their selected time range before summing elapsed time across threads. Concurrent threads each contribute their own elapsed time.

## Exact-run spend

The exact-run reader joins the prepared Spend and Thread traces publications in PostgreSQL because the two streams arrive and advance independently. It uses their transaction-consistent latest versions. The existing Bend2 outputs supply the canonical scoped usage identity, same-turn single-action locator, and uniquely parented Codex interval. The view verifies the scoped invocation key and action clock, then checks the action and usage against the run and the two publication windows. A receipt without exact evidence cannot contribute. Conflicting scoped receipts or missing unique run ownership stay ambiguous. Identical duplicates collapse. The subtotal uses only available estimates, so no contributing price yields null. The reader keeps both cutoffs, coverage flags, unresolved receipt count, and pricing and attribution revisions.

PostgreSQL matches each scoped receipt to Codex spans by canonical invocation ID and start clock before joining run roots. A materialized call match keeps the planner from pairing every receipt with run roots before the exact join. Partial indexes serve the Codex lookup and the root join for native Codex and historical T3 runs without indexing their descendants. Operation drill-down starts from the same run roots and walks their published children. Variant and owner counts still use the full publications before a selected-run filter can take effect. Bend2 supplies the prepared evidence, while this join and its indexes run in PostgreSQL so a reader can use the two current snapshots without republishing either one.

The operation spend view joins the current priced receipts to exact run matches. PostgreSQL estimates very few rows for the JSON receipt expansion and can choose a nested loop across the actual receipt population. A full join on the receipt keys permits a hash or merge join. Keeping only rows with a positive price from the usage side preserves the priced population and retains unmatched receipts. The query boundary keeps the planner from pushing the drill-down’s matched-span filter into the receipt join, which would otherwise restore the nested-loop plan. The overview and drill-down use the same receipt rows. The operation regression worker also reads these matches.

The operation-spend preparation read has a PostgreSQL statement deadline of at most 90 seconds, inside the worker’s 120-second process budget. A shorter configured database deadline still applies. This releases read locks even when the caller stops waiting.

The retained operation-spend clock is computed from the current singleton spend publication. Materializing that small projection keeps the planner from decoding the same large historical receipt document again for each PR or matched call. Daily fallback and retention certification still use the same publication fields.

After either source publication, it computes and stores a Bend2 comparison
for the joint trace and spend cutoffs. The reader only shows results for
the active cutoff pair, and an older or replayed comparison cannot replace
a newer one.

## Thread title observations

`plow_read.thread_metadata` exposes the scoped thread key, the observation time, and the screened title when present. The migration seeds retained observations from Overview. The timeline and thread cards use the latest nonempty title for each displayed thread. The Thread Details picker uses observations within its selected range and keeps an exact-run selection available. The publisher deduplicates replay by scoped key and observation time.


The operation spend comparison stores an optional native charge clock for each
exact receipt and observed run. When its cutoff pair remains current, the PR
operation coverage and the operation details read that clock. Price and
receipt identity remain bound to the legacy usage record.

The time coverage join applies later GitHub timing gaps only to a compatible landed repository and head. It compares each gap with the delivery window before using its GitHub origin, so missing in-window clocks remain visible. Legacy publications preserve the earlier conservative behavior when their gap origins are unavailable.

The investigation ranking also reads post-merge CI intervals. Transform publishes
the reconciled merge SHA with each PR sample. PostgreSQL uses that prepared
identity and the published CI span identity to assign each interval to one PR
and intersect its already credited clock with the trace window. Remaining PR
timing and spend keep their original merge bounds. Earlier snapshots without a
merge SHA retain the existing attribution.
