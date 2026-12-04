# Plow dashboards

## Time and Tokens

Open the **plow** dashboard at UID `plow-time-tokens` and choose the
**Repository**. **Plow or Plant** shows two gauges for the latest 10 merged PRs
and the selected **Preceding PRs**. Choose 50 (default), 100, 500, or All.
All uses every earlier merge available in the current publication, which spans
up to 28 UTC days.
Plant is the equal-weight average of four mean comparisons. A score of
50% means unchanged. Data quality is the share of expected measurements available, with four
possible measurements per PR. A numeric baseline includes its requested number
of PRs in that denominator. All uses the number of available preceding merges. A partial cohort leaves
Plant provisional, and a missing component leaves the Plant gauge unavailable.
Spend attributed between consecutive merges can include the previous PR's
post-merge work. Use **Open PR cycle evidence** to inspect individual PRs.

**Total PR delivery time** and **Total estimated PR spend** sit side by side
and use the same latest 10 and selected preceding merges regardless of the
dashboard time picker. Grafana remounts each heatmap when the number of ranks changes
so its rank axis follows the new cohort. Each PR has one cell per panel, newest first. A
cell combines the phases before and after the PR opened, and stays blank when
either phase is unavailable. Time excludes observed waits for human input.
Spend sums observed, priced requests and can be partial. When multiple PRs
share a thread, the heatmap can use Plant’s non-overlapping merge windows to
estimate spend in both phases. Inspect → Data labels these sequential estimates
and indicates partial usage. A window can include follow-up work after the
previous merge. PR cycle evidence still reports exact attribution separately.
Older publications can supply a complete estimate until the observed total is
published.

The native heatmaps use Plow's Slate Blue and Meadow with exponential
opacity. Lower values gain contrast while the maximum follows the largest
measured total in each panel. Zero and very small totals can look blank.
Use **Inspect → Data** to distinguish a measured zero from a missing value
and check exact values, coverage, and the source cutoff. Select a cell to
open its PR.

**Critical-path time by operation** and **Estimated API spend by operation**
use the shared trace and spend window across collected repositories.
Measured and estimated command runtime is available from the time panel
links. **Supporting PR and thread evidence** contains hourly open-to-merge
percentiles, confirmed merge counts, thread activity and exact-run links.

Compare **Persistent bottlenecks** with **Recent regressions** to choose
what to investigate. Horizontal bars show credited time, added time, or
mean estimated spend per operation on the scale labeled by each panel. Repeated
operations have more than one retained span in the shared window. Each
ranking shows up to three entries in the saved query’s order. The saved
queries still serve the full rankings, and the time treemap keeps the full
operation data. Coverage and empty-state messages remain visible. Follow a
chart label with the keyboard or pointer to inspect its evidence. A GitHub
commit in a regression is the head of the
representative receipt and serves as an investigation lead. The receipt and
the observation counts and per-occurrence values help distinguish more
activity from a higher cost per occurrence. The overview uses native Grafana
stats for coverage and its existing Business Text renderer for bars with
keyboard-focusable evidence links and explicit missing values. The saved
PostgreSQL targets remain available to machine readers. The spend regression chart compares the latest 10 spans with the preceding
50 spans of the same operation in the treemap window. Only spans with an
exact priced request match enter the sample. Each linked label opens the
operation’s contributing spans.

For Plow or Plant through Grafana MCP, send the saved panel 50 target after
replacing `${repository:sqlstring}` and `${preceding:sqlstring}` with the
SQL string literals for the repository and baseline (`50`, `100`, `500`, or `all`). Read the ordered gauge values with their status, cohort sums and
counts, component scores, and cutoff. Read per-PR timing in **PR cycle
evidence** (`plow-pr-cycle-evidence`, panel 1), and use the repository readout
for the separate seven-day comparison.

Through Grafana MCP, send the saved target from panel 11 to
`POST /api/ds/query` to read the hourly model-share trend and delivery
critical-path ranking together. Use **Window start (UTC)**, **Source cutoff
(UTC)**, **Published (UTC)**, and **Coverage** to qualify the result. The
source and CI partial flags explain missing evidence within that published
window. These rows come from the latest prepared 24-hour publication. The request's dates
do not change that publication.

The saved cost target in panel 32 reports its own publication window,
coverage, priced request count, unresolved receipts, and pricing and
attribution revisions alongside the estimated cost trend and ranking.
The `codex-scoped-five-minute-v2` revision assigns each scoped Codex
session’s fixed UTC five-minute window to one activity by request votes.
An exact tie between Wait and one identifiable intent goes to that intent.
Other windows with sufficient evidence and no majority are Mixed. Investigate
tiles name the dominant kind of inspection when one exists. Their combined
spend still represents Investigate.
Unattributed has fewer than one third classifiable requests. The trend uses
the latest 24-hour publication regardless of the dashboard time picker.

The spend coverage panel shows the estimated cost without an activity
label and how many receipts lack a price. Its saved frame includes
the attributed cost share when the window has priced usage. The anomaly charts explain
empty results with the published coverage status. The charts compare the last hour to the preceding 23 hours. Recent activity without
five comparable prior samples appears as insufficient history. A complete
comparison below the outlier threshold appears as no outliers.

### Operation spans

Panels 12 and 31 use the overlap of the trace and spend publications, up to
24 hours ending at the earlier cutoff. If only one publication exists, its
available data uses that publication’s window. They group repeated occurrences by
their operation labels. Time uses resolved wait targets and observed CI or rollout
phases. Each interval retains the poll span as its drill-down target. A batch
with one wrapper clock contributes once. The drill-down matches spend and time
by span and operation so a phase split cannot duplicate a price. A compound
call can show the same receipt under either ranking label because both labels
refer to one measured span. The time
ranking groups supported compound shell calls by their parsed sequence, such
as **Git checkout → sed → cat | head**. The arrow separates stages and the pipe
groups commands in one stage. A resolved poll uses the same sequence after
**Poll ·**. The time tile sums only credited intervals and excludes
scheduled gaps and human waits. A credited poll slice retains the original
poll span. Older or unlinked intervals appear as **Time without a span**.
The spend tile groups priced receipts with a unique exact action and run match.
Polls retain their original Codex span through a wait group or phase. Usage
that cannot be linked remains in **Unmatched to a span**. Spend coverage reports
publication completeness independently of exact attribution. The trend targets
in panels 11 and 32 retain their separate publication windows and measures.

Open a tile to see the individual spans for that operation. The
**Browse operation spans** panel link also opens the operation picker and
the contributing-spans table, including a keyboard path to the waterfall.
The table shows full duration alongside credited time, any exactly matched
estimated API cost, and the available tool input or enclosing wait target.
For a supported compound Codex shell call, the input cell lists the numbered
Bash stages. An arrow connects commands in a pipeline. The time tile credits
the call once and the **Compound shell invocation** spend tile carries the
matched price. Both show the same call details and open its measured span. Use the cell inspector for
long previews. Opening the operation links to the matching
span in its thread waterfall. The link bounds span at least a full second so
Tempo can retrieve subsecond spans. The selected span still uses its exact ID. The waterfall panel also has a link to browse
spans scoped to its selected thread or exact run.

The queries in the treemaps and drill-down use the prepared path and receipt
matches in PostgreSQL. SQL clips and sums those published facts at read time
because the common cutoff comes from two independent publications and the
Viewer can narrow the span view after publication.

**Recurring CI recoveries** on CI/CD shows workflows with at least two observed runs
that failed and passed on a later attempt against the same commit. Select
the workflow label to open its failed jobs and steps. The panel links open
the comparison window and coverage, attempt receipts, and investigation receipts.
**Attempt receipts** lists both outcomes, their last observed job clocks,
and their source receipt IDs. Inspect a receipt cell to copy the full value.
Grafana MCP can use the saved evidence path and the repository, workflow,
and cutoff returned by the saved query to read the same receipts. The
published window and coverage remain available when fewer than three
workflows qualify. Rerun counts describe observed activity. Model spend
and potential savings need their own evidence.

Replay the native PostgreSQL target in CI/CD panel 45 through Grafana MCP to
read the same cutoff and status row. **Partial usage publication**
describes the reconciled publication, including unresolved usage receipts.
**Partial usage collection** describes source collection and can be
unknown. The existing **Partial usage coverage** field still describes
the usage publication. The saved target reads both prepared coverage
flags at the ranking cutoff and formats them for the Grafana table.

**Investigation receipts** shows the estimated API cost of observed
requests linked to exact CI lookups between the failed and recovered
attempts. **Verify usage** and **Verify lookup** open the Grafana source
verifier for the corresponding receipts. An unknown price remains unknown.
The window table reports CI source, usage and lookup-target coverage
separately. The saved investigation target also returns the exact attempt
bounds, receipt identities and locator data for Viewer and MCP replay.

The saved **Wait & runtime anomalies** target in panel 16 includes the
published comparison scope with each ranked row or with the empty-state
row. **Tool-call elapsed time** measures a Codex request through its
result. Command comparisons use single commands with a deterministic label
and link to the request receipt. The prior period runs from **Prior window start (UTC)** up to
**Recent window start (UTC)**. The recent period runs from that boundary
up to **Source cutoff (UTC)**. Both periods include their start and
exclude their end. The query also returns the publication clock, raw
coverage status, recent and eligible group counts, and the 24-hour
publication’s source and CI partial flags. The latest hour’s total is
compared with an average hour in the preceding 23 hours, including hours
without observations. The ranking uses added milliseconds, so longer or
more frequent observations can move an activity up the list. A row needs
complete source coverage, at least five prior observations, and a 50%
increase. A previous publication shows **Awaiting hourly totals** until
the new comparison is available. The dashboard time picker
does not change these periods. Use Plow health for the separate thread
trace publication’s count of unlinked Codex calls.

**Thread activity · Last 2 hours** uses one row per scoped thread. Separate
activity bands retain their original bounds and gaps. A **Last seen running**
band shows a run from its start to the latest observation included in the
publication, clipped to the two-hour window. The band records run status
and does not contribute model time. A later publication draws the completed
run using its recorded activity and end time. **Grouped wait** marks
related waits shown together. Open any band to see the thread waterfall
in the timeline’s time range. In the panel links, choose **Read full thread titles**
to open **Threads**, then open a title to inspect its latest exact run and
retained source clocks. The saved target returns the complete title and
the raw classification `wait_group`.

Opening a focused Thread activity bookmark starts at the rolling last two
hours, even if the bookmark contains fixed dates. The Grafana startup script
uses the browser History API to set the range before Grafana reads the URL.

### Find timeline evidence through Grafana MCP

1. Use `GET /api/search?type=dash-db` and open the dashboard description
   for **plow** (`plow-time-tokens`) with `GET /api/dashboards/uid/<uid>`.
2. Send the saved **Thread activity · Last 2 hours** target (panel 13)
   unchanged in `queries` to `POST /api/ds/query`. Keep its datasource
   and `refId` and send `from` and `to` as epoch-millisecond strings.
   The query always reads the latest two-hour publication. Use the
   returned **Window start (UTC)** and **Source cutoff (UTC)** for the
   timeline window, and **Published (UTC)** for the publication clock.
   Every band carries the same publication clocks, **Coverage**, and
   **Timeline partial**. The query reads the metadata and its bands at
   the same cutoff in a single statement. The 24-hour critical-path target
   and 48-hour trace publication each report their own coverage.
   A response with one row and null band clocks and keys has zero bands.
   **Partial** or **Complete** describe that published window.
   **Unavailable** means there is no timeline publication, and its
   clocks and partial flag are null. A query error is reported by Grafana.
3. Use a band's `time` and `timeend` as epoch-millisecond lookup bounds.
   Intersect the interval with the separate 48-hour **Thread traces**
   window and cutoff from [Plow health](#plow-health). If the intervals
   do not overlap, choose another band. In **Plow Thread Details**
   (`plow-thread-details`), use the saved `traceId` variable's datasource
   in a query with `refId`, `view: "threadTrace"`, and `threadId` set to
   **Thread key**. Add `runKey` from **Run key** to scope the lookup to
   that exact run, including retained running observations.
4. Read **Coverage** alongside the resulting **Trace ID**. Send
   `queryType: "traceId"` and `query` set to that ID, with a `refId`
   and the datasource from the native Tempo panel in **Plow Thread
   Details**. Keep the bounded `from` and `to` in the request. If the
   lookup reports no measured spans, check the thread or run key and
   the trace window and source coverage in **Plow health**. Even within
   the published window, some source records or clocks may be missing.

### Inspect an anomaly receipt

In **Recent regressions · wait & runtime**, open the linked activity
with a source locator. The receipt is for the longest recent observation
in that group. Grafana checks the saved Loki query with Viewer
access and compares the SHA-256 digest of receipts at the retained source
clock. The drill-down shows the source, nanosecond UTC clock, digest and
match result. **Copy Viewer query** copies the exact request body for
`POST /api/ds/query` through the authenticated Grafana API or Grafana MCP.
If the check fails, use **Try again**. Rows without a source locator have
no receipt action.

The receipt route carries the saved query and digest so a newer
publication cannot change the selected receipt. Grafana's Business Text
panel uses the browser's Viewer session, Web Crypto and clipboard APIs.

Run the [Time and Tokens verification recipe](enablement/verification.json)
to compare the prepared shares, delivery and provider data, and the keyed
timeline drill-down as a Viewer.

## Opt-in candidate

Include [etl.compose.yaml](enablement/deploy/etl.compose.yaml) in the loopback assembly alongside Load's PostgreSQL fragment. Start the `grafana-etl` service after the database and migrations are ready. Grafana uses the existing Plow image, with its own data volume, dashboard provider and native PostgreSQL datasource. PostgreSQL stays on the Compose network. The Grafana port binds to loopback.

| Input | Default or source |
| --- | --- |
| `PLOW_ETL_GRAFANA_PASSWORD_FILE` | Required candidate administrator password file |
| `PLOW_PG_READER_FILE` | Required Load reader password file |
| `PLOW_ETL_GRAFANA_IMAGE` | Build from the tracked Grafana Dockerfile |
| `PLOW_ETL_GRAFANA_PORT` | Ephemeral loopback port |
| `PLOW_ETL_GRAFANA_ROOT_URL` | `http://localhost:3000/` |
| `PLOW_ETL_PG_HOST` | `postgres:5432` |
| `PLOW_ETL_PG_DATABASE` | `plow` |
| `PLOW_ETL_PG_USER` | `plow_dashboard` |
| `PLOW_ETL_PG_SSLMODE` | `disable` for the private candidate network |

Both password files must be readable by the candidate container. Grafana loads the reader password from a mounted file and stores it in the provisioned datasource's secure settings. Give the database login the Load reader role and view grants only. Grafana requires sign-in. Use Viewer access for dashboard readers. Source receipts are for authorized, private use.

Use the [Access gateway](access/README.md) for the protected deployment.

## Grafana MCP

Use [Plow or Plant for observed sessions](access/session-decision/README.md)
for a next-working-day decision from selected coding-agent sessions and an
evidence window.

Install the [Codex `plow` skill](enablement/skills/plow/SKILL.md) by placing its
`plow` directory in `${CODEX_HOME:-$HOME/.codex}/skills/`. Invoke `$plow` with
the repository or workflow you want to improve. When the observed sessions
support Plow, the skill ranks time and API spend opportunities on Time and
Tokens and delegates investigation and fixes.

Use the [repository decision readout](access/repository-readout/README.md)
to compare repository health, recurring CI recoveries and recent runtime
leads in one Viewer call.

### Start with an existing Viewer connection

1. Call `GET /api/search?type=dash-db` and find **plow** (UID `plow-time-tokens`).
2. Read `GET /api/dashboards/uid/plow-time-tokens` and copy the saved 24-hour time target (panel 11), including its datasource UID. The Viewer bridge allows dashboard discovery and saved queries and returns HTTP 403 for datasource listing.
3. Call `POST /api/ds/query` with that target in `queries` and `from` and `to` in epoch milliseconds, encoded as strings. Compare the prepared window and source cutoff with the question’s time range.
4. Use [Thread Details](#thread-details) for elapsed time on one thread and [Plow health](#plow-health) for publication and collector freshness.

If a rollout closes the MCP transport, reconnect the client with its existing Viewer registration. To check whether a fresh connection is available, pass the same Compose project and files to:

```sh
bash dashboard/enablement/verify.sh --mcp-status -p "$project" -f "$assembly"
```

Keep the registration's runtime inputs and include every Compose file it uses. Set `PLOW_MCP_COMPOSE_SERVICE` if the registration uses a service other than `grafana-mcp`. The command starts a temporary read-only MCP session and returns JSON when it can discover and read the provisioned Time and Tokens dashboard. A failed check exits nonzero and writes the diagnostic to stderr. After reconnecting, repeat the interrupted read using the original range.

## CI/CD

Open **CI/CD** from Overview to compare verifier duration on a line chart across
batches of ten retained first attempts, newest first. Inspect a batch to see its measured count.
Recent attempt bars open the source clocks. Recurring CI recoveries open the
pinned workflow evidence. Expand the coverage
and file-revisit rows when investigating a result. Selecting an attempt opens
its source clocks and measured intervals. Use the panel link for the retained
receipt and GitHub identifiers. Selecting a recovery opens jobs and steps from the pinned workflow
publication. Its panel links keep the repository, workflow and cutoff when
opening the comparison, attempts or investigation receipts.

The root dashboards are Overview, CI/CD, Thread Details and Plow health.
The two drill-down folders carry scoped evidence and historical runtime links.
PR cycle evidence and Operation spans still open from the relevant Overview
panels, and source receipts still open from evidence links. Bookmarked CI
evidence URLs open the corresponding panel on CI/CD.

The CI/CD dashboard keeps UID `plow-ci-verifier`. Fetch its saved targets
through Grafana MCP. The collapsed rows contain the attempt targets 12 and 13,
recovery targets 21–24, investigation coverage target 31, and file revisits
targets 41 and 42. The [CI slowdown query](enablement/ci-verifier/README.md#investigate-a-ci-slowdown-through-grafana-mcp)
compares successful main pushes, job selection and reviewed verifier steps.

### Configure an isolated Viewer connection

Use the optional `grafana-etl-mcp` Compose service in the same project as the ETL candidate. It uses the managed Grafana MCP bridge over stdio. The bridge can find dashboards, read provisioned dashboard definitions, and query the same frames as a Grafana Viewer.

Create a dedicated Viewer service account in the candidate Grafana organization. Set `PLOW_MCP_TOKEN_FILE` to the absolute path of a short-lived token file. Keep the parent directory private and give the file mode 0444 so the bridge can read the bind mount under rootless Docker.

```sh
docker compose -f "$assembly" -p "$project" build grafana-etl-mcp
docker compose -f "$assembly" -p "$project" run --rm --no-deps -T grafana-etl-mcp
```

Use the same Compose files, project, and runtime inputs that started `grafana-etl`. Register the second command as a stdio MCP server in the client. The service exposes only its process streams. Its internal HTTP proxy only permits dashboard search, dashboard reads, and data queries. The PostgreSQL login has read access to the published views. Revoke the token when the registration is retired.

## Verification

Run `bash dashboard/enablement/verify.sh` to seed synthetic publications and query the provisioned dashboards as a Viewer. On Clanker, use the [local foreground recipe](#local-dashboard-verification-on-clanker).

The retired Plow overview, PR cycle time, and Runtime ranking definitions live in [archived verification fixtures](fixtures/archived-dashboards). They are loaded only in isolated verification that exercises their saved queries or tests their retirement. Published snapshots and saved invocation and source drill-down links remain available. Runtime breakdown keeps historical operations and thread observations accessible by the original snapshot links. Its unpinned command classification table reads the last 24 hours of the current trace publication. A pinned snapshot shows command timings where its window overlaps the available traces. The old ranking and Overview snapshots can be replayed manually through [Restate](../platform/README.md#restate-ingress).

### Local Dashboard verification on Clanker

Run this block as one foreground command from the repository root. Add a verifier option such as `--ci-verifier` after the script path when the verification recipe calls for it.

```bash
job=$(mktemp -d /tmp/apparent-dev-plow-dashboard-XXXXXX) || exit
printf 'Dashboard verifier log: %s\n' "$job/verify.log"
status=0
/home/simon/.local/bin/t3-build -- bash dashboard/enablement/verify.sh >"$job/verify.log" 2>&1 || status=$?
printf 'Dashboard verifier exited %s\n' "$status"
grep '^Dashboard verification evidence: ' "$job/verify.log" || :
exit "$status"
```

In Codex, start with `exec_command` at `yield_time_ms: 30000`. If it returns a session ID, pass that same ID to `write_stdin` with empty input and `yield_time_ms: 55000`. An enclosing `functions.exec` can set `// @exec: {"yield_time_ms": 58000}` to give the inner wait time to return. If the enclosing call yields a cell ID, use `functions.wait` on that cell until it returns, then resume the process handle if it is still live. Build admission, checks and teardown can all take more than one wait. Silence during those waits is expected. The process exit gives the result and the paths for any follow-up.

On failure or interruption, use the path printed at launch to inspect `verify.log`. If teardown ran, the log points to the fixture evidence directory with `compose.log` and `cleanup.log` when available. Keep both directories private and disposable under `/tmp`. Regenerate evidence through the same recipe if host cleanup removes it.

For the Time and Tokens timeline, use [the verification recipe](enablement/verification.json) with two published runs for one thread. In Plow and Grafana Dark at 1440 and 1024 pixels wide, check that the row contains both groups of activity bands with a gap. Open the thread waterfall from a band. Then use the keyboard to open the latest exact run from the corresponding card.

Runtime breakdown is available in **Drill-downs**. **Command runtime by classification** reads measured commands and estimated command parts from published thread traces. Measured and estimated time are shown separately. Estimated parallel parts can overlap.

### Protected deployment

Dashboard delivery runs on Clanker through the user-level `plow-dashboard-delivery.timer`. It reads the 50 newest repository-policy runs and selects a successful push to `main` with a passing Dashboard job. Both release checks apply the filters locally because GitHub’s filtered run lists can omit recent runs. Changes to the protected Time and Tokens worker, its capture inputs or its publication schema also select that job. The controller uses Platform’s existing Compose assembly to apply the verified Time and Tokens producers and build the protected Grafana service. It retains releases by full Git SHA and preserves the existing volumes.

The controller handles GitHub CLI errors and retry timing in Bash, where the process diagnostics and timeout are available. The jobs lookup retries HTTP 502, 503 and 504 for the same run after two and five seconds, with a 30-second timeout per request. A permanent failure, exhausted retries, or an incomplete jobs inventory stops selection until a later invocation. This protects the newest eligible revision when GitHub cannot confirm its Dashboard job. Run `bash dashboard/enablement/deploy/verification/release.sh` to exercise the controller’s `--check` path against synthetic Git and GitHub evidence.

From a verified release, run `bash dashboard/enablement/install-delivery.sh` to install or refresh the controller and timer. It uses the canonical Plow checkout, the host’s GitHub CLI and Git credentials, the existing `~/.config/plow-access/runtime.env`, and the existing Tailscale operator access. The controller checks PostgreSQL, Loki and Tempo before skipping a healthy release. It retries the observed rootless Docker duplicate-ID failure with the existing named data volume and Compose service. Operator-stopped dependencies stay stopped and other dependency failures are reported. The controller records the delivered SHA in `dashboard-delivered` in the Grafana runtime directory after the protected Viewer can read Time and Tokens and query its publication.

Use `systemctl --user start plow-dashboard-delivery.service` for an immediate check and `journalctl --user -u plow-dashboard-delivery.service` for the selected CI run and delivery result. To pause delivery before a rollback, disable the timer. Reapply the retained release with its original image tag and the existing runtime inputs.

Run `bash platform/enablement/deploy/legacy.sh --access` from the landed release with `PLOW_PG_READER_FILE` set to the existing private reader credential file. The [Compose overlay](enablement/deploy/overview.compose.yaml) joins the existing Load network and updates the protected Grafana service. The release stages a container-readable copy inside the owner-only runtime directory. Reapply when Load rotates the credential.

The authenticated `/app/` route opens Time and Tokens. Verify it and Plow health as the existing Viewer, and check that all three retired dashboards are absent. Keep the pinned previous release for rollback.

## Plow health

Find **Plow health** in Grafana dashboard search or open it from Time and Tokens. **Extract · Source reports** shows the latest collector report per source scope and lane within the selected time range. **Records staged** is the cumulative count written to the local spool as of that report. **Unknown** means the report omitted the count. An absent lane has no report in that range.

The source table takes the last sample per collector, scope and lane for each display column. Loki groups on the lane identity, so changing clocks and counts do not create new series. Grafana merges the four instant results on those shared keys and their common evaluation time. The health spool uses each report’s observation clock as its Loki timestamp. Status values map to numeric samples for Loki and back to display labels in Grafana. Optional clocks and counts use `-1` as an unknown display value so a newer report with missing fields replaces previously reported values and zero remains visible.

**Extract · Source volume** shows total Loki evidence records as bars and a line per indexed source. Each point counts records in the interval ending at that time. The default 24-hour view uses hourly intervals. Zoom in for finer intervals or out for coarser ones. Counts follow Loki's indexed timestamps, including observation clocks where the source clock is missing. Retained revisions can contribute multiple records for one source event. The chart reads the evidence tenant through Grafana's native Loki datasource, separate from the collector health reports. Missing series indicate no matching records in the returned range.

To diagnose collection through Grafana MCP, find **Plow health** with `GET /api/search?type=dash-db` and read its dashboard description. Copy all saved targets from **Source reports** (panel 3) into a single `POST /api/ds/query` request with the selected `from` and `to` as epoch-millisecond strings. Keep the datasource and `refId` on each target. The raw instant frames arrive separately under results `A` through `D`. Match samples by the `collector`, `scope`, and `lane` labels on the numeric field.

| Result | Sample |
| --- | --- |
| `A` | Report time in epoch milliseconds |
| `B` | Status code. `1` working, `2` idle, `3` retrying, `4` blocked, `5` complete |
| `C` | Last success in epoch milliseconds |
| `D` | Cumulative records staged |

Use the numeric sample for the report or success clock. The frame time is when Loki evaluated the query. A value of `-1` means unknown. After all four queries succeed, a lane absent from the returned frames has no report in the selected range. A recent or complete collector report describes that lane and can coexist with a partial trace publication.

Grafana's native Loki query backend serves both Extract panels. The image limits the legacy datasource proxy to Tempo so arbitrary Loki API paths are unavailable through Grafana.

**Transform → Load · Published outputs** shows the source cutoff and publication time for Time and Tokens activity, estimated spend, and Thread Details traces. A stale row can indicate a delay anywhere upstream. Compare the source reports before attributing it to a stage. Missing outputs appear as **No publication**. **Complete** and **Partial** reflect the reported coverage. **Unknown** means the publisher supplied no coverage flag. The **Thread traces** row reports the publication used by the native waterfall.

**Unlinked Codex calls** counts the calls seen across that published trace window whose Codex session has no unique T3 thread owner. Ownership can be absent or ambiguous. Transform groups receipts by source, session and invocation, so each visible call group counts once, even when it has multiple receipts, incomplete clocks, or no emitted span. Partial source coverage can leave calls, receipts or ownership evidence unobserved. Thread Details separately counts timing gaps across the selected published thread.

Use the saved target from the Published outputs table (panel 16) through Grafana MCP to read the trace window start, trace and CI coverage flags, and cutoff. Read the unlinked call count from the saved field `Unlinked Codex records`. The saved response keeps its historical `Snapshot` field empty for current outputs. A missing trace publication yields null for that field and a dash in the table. The dashboard time picker changes the Extract panels. Published outputs shows the latest publication for each output. Read the 24-hour totals and their coverage in Time and Tokens (listed as **plow** in search), using the saved 24-hour time target (panel 11). The saved **Thread activity** target (panel 13) reports a separate two-hour window and its coverage. For a lookup in **Plow Thread Details**, clip a band’s clocks to the 48-hour **Thread traces** window and use its thread and run keys. If there is no overlap, choose a band within the trace window.

**Thread trace coverage diagnostics** (panel 18) shows the affected scan interval, input source and failure reason recorded during publication. Transform reports how many conflicting source revisions it excluded. CI coverage and unlinked Codex calls appear separately. Match **Cutoff (UTC)** with the Thread traces cutoff from Published outputs or the coverage line above the waterfall. The saved target is a Viewer diagnostic reference keyed by that cutoff, source and interval. A scan-budget or timestamp-limit row identifies the bounded input read for an operator to investigate. The interval bounds the affected scan. **Input diagnostics unavailable** means the publication predates these receipts or the producer supplied no input diagnostics. The panel follows the latest publication. Earlier causes require a diagnostic retained when that cutoff was prepared. Collector reports give lane status at their own clocks.

For MCP, submit the saved panel 18 target through `POST /api/ds/query`. It returns source, reason, affected interval, exact source cutoff and the publication clock. The saved Thread Details lookup carries raw coverage diagnostics and these same clocks in its existing trace frame. It returns a null diagnostics field for older publications.

Run `bash dashboard/enablement/verify.sh` to check recent, missing and stale publications as a Viewer. Run `bash dashboard/access/enablement/check.sh` to check the protected route, including source counts across adjacent hours, aggregation across streams and the health tenant boundary. In Grafana, open Plow health in Plow and Dark at 1440 and 1024 pixels wide. Hover the source volume chart to compare the total and each source count in the same interval. Use the keyboard to change the time range and check that the chart follows it. Choose a range before the fixture records to check the empty chart, then return to the original range.

Run `bash dashboard/enablement/thread-trace-proof.sh` to publish the synthetic linked and unlinked calls through Transform and Load. The unlinked fixture has a request and a result for one invocation. It contributes one to the publication count. The linked call appears in its thread. In a running isolated Grafana seeded with the same fixture, check **Unlinked Codex calls** and the **Thread traces** row in Plow and Dark at 1440 and 1024 pixels wide. Tab to the panel help and read the count’s scope. Check for a dash and **No publication** before a trace publication exists, then refresh after publishing and confirm the count appears. Compare the table with the saved Viewer query.

## Thread Details

Select a thread in **Thread activity** on Time and Tokens and choose **Open thread waterfall**, or search the **Thread** dropdown by title on Thread Details. Existing links carry the scoped thread key. The native Tempo panel shows T3 agent runs, Codex tool calls, and linked GitHub Actions attempts, jobs and named steps. Select a Codex call or GitHub step and open **Span attributes** for its available safe input and command classification. GitHub step spans use the measured whole-step clock. The `(action)` verifier label indicates prepared-image verification, whose step includes image preparation. The Bash preview identifies the dispatched entry point. The time inside it is unknown. Supported compound steps have child spans labeled **estimated**. Their attributes show the timing method and link to the original step log. Codex tool spans use the rollout request and result clocks. T3 supplies lifecycle and ownership. Use the time picker to narrow the published 48-hour window. The waterfall includes the parents of visible spans for context. The line above the waterfall shows the source cutoff and flags incomplete coverage and unknown timing. Use the **Trace coverage** link to read the matching publication’s diagnostics in Plow health. The unknown-timing count covers the whole selected thread in that publication, including when you narrow the time range or open one run. The same saved lookup returns this wording in the `Coverage` field and the count in the resolved Tempo root's `plow.evidence.unknown_timing` attribute. Publication coverage flags describe source availability. Plow health counts unlinked Codex calls across the publication. A confirmed PR-watch block appears as **Waiting for CI** with a link to the PR. Expand the span to inspect matching GitHub evidence that falls within the wait.

Open **Timing gaps** in the dashboard toolbar or scroll below the waterfall. **Timing gaps** breaks down the selected thread’s unknown-timing count at the displayed source cutoff. It reads the published 48-hour window even when the waterfall is zoomed, shows one run, or has no measured spans to show. Compare cutoffs if a new publication lands between requests. A published thread can have zero timing gaps. A missing thread has no count. Older publications retain the count with an unavailable breakdown.

The table reports one reason for each counted item. A visible Codex call group with a unique T3 owner counts once if its paired request or result clock is unavailable by the cutoff, its receipts or clocks conflict, or the result precedes the request. Conflicting receipts take precedence over endpoint reasons. For linked T3 runs and operations and GitHub Actions attempts, jobs and steps, the count uses selected records whose observation falls within the publication window and whose start or end is unavailable or reversed. For example, a run last seen running can have a measured observed interval and still lack a completion clock. The count excludes valid intervals outside the window. It measures records and call groups. Plow health separately shows scan coverage and visible calls without a unique owner.

For Viewer replay, discover **Timing gaps** in the saved Thread Details dashboard (UID `plow-thread-details`, panel 7). Substitute the SQL-quoted scoped thread key for `${thread:sqlstring}` and send the target with its saved datasource and `refId` to `POST /api/ds/query` through Grafana or Grafana MCP. Use epoch-millisecond `from` and `to` as for the waterfall lookup. Read **Reason**, **Records**, and **Source cutoff (UTC)**. At a matching cutoff, the total agrees with **Coverage** and the Tempo root. The panel projects counts and the cutoff. Original-receipt replay is available on measured spans with receipt queries.

When a wait resolves to one command, the waterfall names it in the wait group and its polls. For example, **Wait for render.sh** contains **Poll · render.sh** rows. The group’s Span attributes retain the initiating command preview. An initial Codex cell yield can link later polls to the command even when progress and completion arrive under the same invocation. The group bounds run from the first to the last linked poll. The individual polls keep their request and response clocks.

On a Codex **Tool call** or process poll, expand **Span attributes** and copy `plow.evidence.query` when available. With the keyboard, select a span, Tab to **Span attributes**, and press Space or Enter to open or close it. Tab to **Copy to clipboard** on the query to copy it. If Grafana copies the whole attribute, parse its `value` string as JSON. Submit the query JSON through Grafana MCP or as the body of `POST /api/ds/query` with Viewer access. **Plow Source Evidence** returns the request and result receipt IDs and clocks for the selected Codex rollout session and call within the span bounds. Compare the returned **Time** values with the span start and end. The span measures request-to-result elapsed time. On a process wait, process runtime is unknown. If you came from **Delivery critical path**, the contributor total sums credited intervals and the lookup bounds open one representative interval. The Codex span shows the full observed tool envelope.

The Grafana datasource serializes the existing length-prefixed Codex span identity from Transform into the Viewer query. This works with existing PostgreSQL publications when the span has valid receipt coordinates. The Loki query selects the event kind and receipt ID and omits payloads and process identifiers. If the query is absent, either expected receipt is missing, or the lookup fails, check the trace window, cutoff and **Unlinked Codex calls** under **Thread traces** in **Plow health**. Check **Extract · Source reports** there for Codex collection status. A trace can still show its prepared clocks when the receipt lookup is unavailable.

On a verified **Grafana integration** or **Platform verification** span in Thread Details, including steps labeled **(action)**, expand **Span attributes** and tab to **Copy to clipboard** beside `plow.evidence.query`. If Grafana copies the whole attribute, parse its `value` as JSON. With the existing protected Viewer session, send the copied JSON to `POST /app/api/ds/query` on the same origin. In Grafana MCP, call `grafana_api_request` with method `POST`, endpoint `/api/ds/query`, and the copied JSON as the body string. No GitHub login is needed for either replay.

The query reads **Plow Source Evidence** for one millisecond at the published GitHub completion clock. It requires the same repository, run, attempt, head SHA, job, step number, evidence ID, normalized command and both GitHub clocks as the published span. Compare **Time** with span completion and compare the two GitHub clocks in **Line** with the span bounds. The measured interval covers the whole step. For action steps it includes image preparation, and the script runtime is unknown. A generic step has no verifier receipt query. A successful response with no log rows means the exact source receipt is unavailable. Check GitHub collection in **Plow health** and the waterfall publication cutoff.

The Grafana SDK adapter serializes Transform's published length-prefixed step identity into a native Loki query. It uses the two published verifier classifications and the published command as inputs. Loki filters the source records and projects the identity, normalized command and clocks without runner payloads or unrelated fields. These equality checks make every matching record equivalent, so the query returns at most one row.

The Thread Details heading uses its Business Text after-render hook to add a tab stop to the native waterfall’s Span attributes disclosure. Grafana 12.3 renders Span attributes as the first switch in each span detail, with a summary list when a closed switch has attributes. The hook observes rows as Grafana renders them and routes Space and Enter through the existing click handler. When Span attributes contains a receipt query, the hook wraps long values in that table and aligns the query’s native copy control with its label. Recheck those DOM markers when changing Grafana versions. The same hook puts the lookup message into the waterfall's native empty state when the lookup returns the unavailable TraceQL marker. The status panel provides the text, and the hook hides the duplicate while the message is in the waterfall. A successful lookup keeps its coverage line. If Tempo returns no data after a successful lookup, Grafana shows its standard empty state. Recheck the Text panel's status marker and the Traces panel's empty state when upgrading Grafana.

The datasource selects waterfall rows from PostgreSQL before resolving ancestors and applying its span limit. It excludes T3 operation rows and their estimated command parts by source and ID. The prepared command rows continue to feed Runtime breakdown. The read boundary also applies to publications from earlier workers.

For a reviewed single Bash command, compare the CI step and Codex call using `plow.command.classification`. For example, `time bash platform/enablement/grafana.sh` and the prepared-image action both show **Grafana integration** in Span attributes. The path is available in `plow.tool.input` and the GitHub step log opens from `plow.source.url`. The match describes a shared command, with the whole GitHub step and the local tool envelope timed independently.

Supported compound commands have **estimated** child spans under the measured execution. For a simple sequence, Transform divides its measured interval evenly among the listed commands. Each stage of a simple pipeline uses the pipeline's full interval to show the overlap. Open a child span to see its command and timing basis.

Lifecycle markers show the end of a T3 run and recorded human input or T3 notifications. An interval between two runs is labeled by the next trigger when its timestamp matches the run request. With complete T3 evidence, unattributed gaps show that the trigger is unknown. With partial T3 evidence, a matched trigger shows the time since the observed run end. The gap measures time before the trigger and leaves admission wait as its own interval.

PostgreSQL supplies the prepared spans and their hierarchy. Grafana sends the selected spans to Tempo through OTLP and opens the resulting trace in the native panel. Filter or group classified spans with `plow.command.classification`, for example `File inspection`. Unclassified spans omit the attribute. Codex span labels describe the observed action when the source evidence supports it. Select a Codex span and expand **Span attributes** to see `plow.tool.name` and `plow.tool.input` when retained. Older timing-only records still appear as **Codex tool call**. Codex model and internal instrumentation spans remain in their native traces.

Run `bash dashboard/enablement/thread-trace-proof.sh` to exercise all three inputs through Restate and PostgreSQL. The proof stops Loki before resolving the thread as a Grafana Viewer, checks replay, and reads the resulting trace through the native Tempo datasource. In Plow and Dark at 1440 and 1024 pixels wide, select **Rust test** and expand **Span attributes**. Check that the tool name is `exec_command` and the input is `cargo test`. Find the single **Shell command · preview unavailable** row at 37 ms and open its attributes. It identifies the observed shell invocation and has no child rows. Narrow the range to the exec call and check that the agent run remains visible. Check **Wait for process output** for the empty input marker and **Codex tool call** for a timing-only span.

Open the latest run from its label in the Time and Tokens **Threads** chart, then scroll below the waterfall to **Run spend**. The subtotal is the estimated API cost of matched requests. **Shared window** shows where the latest spend and trace publications overlap in UTC. **Covered run** shows the part of the selected run within that window. The subtotal follows the exact run when you zoom the waterfall. An estimate can be partial even with complete source scans because some usage receipts have no exact action or run link. If exact requests are unpriced or ownership is ambiguous, their costs remain unknown. For Viewer replay, discover the saved Run spend and Request receipts targets from **Thread Details** (UID `plow-thread-details`, panels 4 and 5). Replace `${thread:sqlstring}` with the SQL-quoted scoped thread key and `${run:sqlstring}` with the SQL-quoted `threadKey|runKey` selection from the dashboard URL. Submit the targets to `POST /api/ds/query` with their saved PostgreSQL datasource. The receipt response includes the original usage locator and, when available, the exact action locator.

### Repeated file reads

Open an exact run from Time and Tokens. Below the waterfall, **Repeated file reads** ranks up to 50 literal paths named in at least two supported Codex read calls in that run. Select a path to zoom the waterfall to its latest inferred read and inspect the original command, including an explicit line selector, in Span attributes. Counts cover the run's retained trace evidence even when the waterfall is zoomed in. The thread picker keeps that run’s thread selected even when the zoomed interval contains no title observation. An empty table can indicate an unselected run, missing evidence, or no repeated reads in the supported commands.

### File revisits in CI investigations

Expand **File revisits in CI investigations** on CI/CD. The saved 48-hour trace publication ranks literal paths named in at least two supported reads within a run, in at least two independent threads linked to a failed Actions attempt for `tryapparent/plow`. **Runs** counts runs with a reread and **Rereads** counts inferred calls after the first in each of those runs. Select a path to inspect the most recent example with up to five minutes of surrounding calls on either side. Read the original command and any line selector in Span attributes. A repository link establishes the CI context for the thread. Working directories and file identity across different checkouts remain unverified.

## PR cycle time

Time and Tokens shows hourly PR open-to-merge percentiles and confirmed merges over the latest 24 hours of the hourly publication. Run `bash dashboard/enablement/thread-trace-proof.sh` to verify both saved hourly queries with synthetic GitHub receipts and the provisioned dashboard.
