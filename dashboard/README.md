# Runtime ranking in Grafana

Open **Runtime ranking** in Grafana. The first table shows up to three categories ordered by published measured runtime, with the execution count and the number of affected threads out of all active threads in the window. Select a ranked category to open up to 1,000 invocations from that exact snapshot. Select an invocation to see its recorded source identities, clocks and Loki receipt coordinates. If an invocation link has a missing or invalid selection, use **Runtime ranking** to choose a category. A reused invocation ID is scoped to its source and session.

**Published window** shows the source cutoff and publication clock in UTC. The cutoff displays as stale after 15 minutes by default. This compares the cutoff with the database clock. Set the `plow.stale_after_minutes` PostgreSQL setting on the reader role to change the display threshold. **Source coverage** shows the prepared coverage state and counts. A stale or partial snapshot keeps its measured rows visible. An empty snapshot keeps its window and coverage visible. When there are no ranked categories, the heading shows why and where to look for evidence. Reload to check for a newer publication.

The overview reads all three panels from one PostgreSQL query. Grafana reuses the result for the window and coverage panels. The invocation and source routes carry the original snapshot ID. The invocation heading shares the table's query result and shows selection recovery after a successful empty response. Grafana 12.3's grid focuses the cell containing a data link, so the two headings use Grafana's render lifecycle to activate that existing link when you press Enter on the cell. SQL reads the published views, orders the rows for display and formats clocks. Transform owns ranking, thread attribution, and evidence coverage.

The raw ranking frame also returns **Snapshot**, **Ranking state**, **Runtime by source**, and **Next diagnostic**. Read the **Top 3 by measured runtime** target through Grafana MCP. **Runtime by source** is a JSON array with timed and untimed invocation counts from the returned snapshot only. A null **Rank** carries the diagnostic for a missing publication, no published invocation rows, no timed invocations, or timed invocations with no published rank. Follow the diagnostic in the same frame and use **Plow health** to check the affected source or publication. The requested dashboard range does not change the prepared ranking window.

**Measured clocks** is a JSON array of timed records grouped by their retained clock kind. **Measured clocks by source** groups the same timed records by source and clock kind within the returned snapshot. Read it alongside **Runtime by source** to identify which source supplied each kind of timing. A snapshot with only tool envelopes or CI steps has measured timing outside the invocation ranking. Use **Delivery critical path** on Overview to investigate tool and CI timing in that case. Older rows without a reported clock kind are grouped under `unknown`.

## Time and Tokens

Open the **plow** dashboard at UID `plow-time-tokens`. The model-call
and implementation cost charts each share one datasource response with
their latest value and treemap. Their denominators are measured delivery
critical-path time and priced estimated API cost in the corresponding
seven-day publication. The provider chart counts reconciled usage requests
including those with unknown pricing or provider. PR merge counts use
confirmed merge clocks, and percentile sample counts report usable
open-to-merge clocks.

Through Grafana MCP, send the saved target from panel 11 to
`POST /api/ds/query` to read the weekly model-share trend and delivery
critical-path ranking together. Use **Window start (UTC)**, **Source cutoff
(UTC)**, **Published (UTC)**, and **Coverage** to qualify the result. The
source and CI partial flags explain missing evidence within that published
window. These rows come from the latest prepared week. The request's dates
do not change that publication.

The saved cost target in panel 32 reports its own publication window,
coverage, priced request count, unresolved receipts, and pricing and
attribution revisions alongside the estimated cost trend and ranking.
Compare its cutoff with the time target's cutoff before relating cost to
elapsed time.

The latest implementation share shows what fraction of estimated API cost
has any activity label, the estimated cost without a label, and how many
receipts lack a price. The attributed cost share is only available when
the window has priced usage. The anomaly tables explain
empty results with the published coverage status. Recent activity without
five comparable prior samples appears as insufficient history. A complete
comparison below the outlier threshold appears as no outliers.

The saved **Wait & runtime anomalies** target in panel 16 includes the
published comparison scope with each ranked row or with the empty-state
row. The prior period runs from **Prior window start (UTC)** up to
**Recent window start (UTC)**. The recent period runs from that boundary
up to **Source cutoff (UTC)**. Both periods include their start and
exclude their end. The query also returns the publication clock, raw
coverage status, recent and eligible group counts, and the weekly
publication’s source and CI partial flags. The dashboard time picker
does not change these periods. Use Plow health for the separate thread
trace publication’s unlinked Codex count.

Thread cards and bands carry the exact thread and run keys. The waterfall
reads the original intervals for that run, including retained source clocks.
In **Wait & runtime anomalies**, choose **View receipt** on a ranked row
with a source locator. Grafana checks the saved Loki query with Viewer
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

### Start with an existing Viewer connection

1. Call `GET /api/search?type=dash-db` and find **Plow overview**. Use its UID from the result.
2. Read `GET /api/dashboards/uid/<uid>`. The dashboard description points to **Delivery critical path**. Copy its saved target, including the datasource UID. The Viewer bridge allows dashboard discovery and saved queries and returns HTTP 403 for datasource listing.
3. Call `POST /api/ds/query` with that target in `queries` and the requested `from` and `to` in epoch milliseconds, encoded as strings. Compare the effective window and the trace cutoff to the request before interpreting the totals.
4. Follow a returned contributor to the [thread trace](#plow-overview) or use [Plow health](#plow-health) to check publication and collector freshness.

When the question needs weekly time totals, follow the Overview description to the [Time and Tokens weekly target](#time-and-tokens). It returns the latest prepared week with its own cutoff and coverage. Use the Overview trace window to follow individual contributors.

If a rollout closes the MCP transport, reconnect the client with its existing Viewer registration. To check whether a fresh connection is available, pass the same Compose project and files to:

```sh
bash dashboard/enablement/verify.sh --mcp-status -p "$project" -f "$assembly"
```

Keep the registration's runtime inputs and include every Compose file it uses. Set `PLOW_MCP_COMPOSE_SERVICE` if the registration uses a service other than `grafana-mcp`. The command starts a temporary read-only MCP session and returns JSON when it can discover and read the provisioned Overview. A failed check exits nonzero and writes the diagnostic to stderr. After reconnecting, repeat the interrupted read using the original range.

### Configure an isolated Viewer connection

Use the optional `grafana-etl-mcp` Compose service in the same project as the ETL candidate. It uses the managed Grafana MCP bridge over stdio. The bridge can find dashboards, read provisioned dashboard definitions, and query the same frames as a Grafana Viewer.

Create a dedicated Viewer service account in the candidate Grafana organization. Set `PLOW_MCP_TOKEN_FILE` to the absolute path of a short-lived token file. Keep the parent directory private and give the file mode 0444 so the bridge can read the bind mount under rootless Docker.

```sh
docker compose -f "$assembly" -p "$project" build grafana-etl-mcp
docker compose -f "$assembly" -p "$project" run --rm --no-deps -T grafana-etl-mcp
```

Use the same Compose files, project, and runtime inputs that started `grafana-etl`. Register the second command as a stdio MCP server in the client. The service exposes only its process streams. Its internal HTTP proxy only permits dashboard search, dashboard reads, and data queries. The PostgreSQL login has read access to the published views. Revoke the token when the registration is retired.

Read the ranking dashboard, then use its provisioned panel query with the chosen snapshot and category. Use the same snapshot in the invocation and source queries. This keeps the results tied to the publication you selected even when a newer ranking has arrived.

## Verification

Run `bash dashboard/enablement/verify.sh`. It creates an isolated PostgreSQL and Grafana candidate, seeds synthetic rows in the published read-interface shape, and queries the provisioned panels over Grafana's Viewer API. It exercises rank order, the active-thread denominator, stale and partial evidence, unknown clocks, an empty newer publication, exact source identity from the earlier snapshot, and Compose reapply. The managed MCP bridge must return the same frames for the ranking, invocations, an empty publication, and the earlier pinned source. Set `PLOW_ETL_GRAFANA_IMAGE` to reuse a locally built Plow image. The script removes candidate services and locally generated credentials on exit.

For renderer acceptance, open the candidate in Chromium at 1440×900 and 1024×768 in Plow and stock Dark. Tab into the grid and use the arrow keys to reach a category or invocation cell. Press Enter to open its detail, copy the source receipt, and return to the selected invocations. Use the synthetic data to check partial, stale, empty and unknown readings, and recover a failed query by restoring PostgreSQL and reloading the page.

## Plow overview

**PR Cycle Time (opened -> merged)** shows daily percentile bands and merge counts beside **Thread activity**. The chart follows the Overview time picker and groups merges by UTC hour at **Last 24 hours**. Use the **PR cycle time** link for the full-width view.

**Thread activity** puts classified critical-path intervals, including human-input waits, on one timeline lane per thread with activity in the selected range, newest activity first. The dashboard defaults to **Last 24 hours** and shows ten lanes per page. Bands stop at the last published critical-path timestamp. At wider time ranges, the panel query groups touching intervals shorter than four Grafana display steps. The activity with the most time supplies the label and color. Ties use the first occurrence. The query inspector shows the activity breakdown, and zooming in reveals individual intervals. Threads with unknown status are flagged, and threads without published intervals have no band. Select a band to open its thread waterfall or use **View thread observation times** for the snapshot observations.

**Delivery critical path** uses the top-right treemap on Overview. Tile area shows the elapsed critical-path time assigned to an activity classification, summed across threads inside the selected time range. Active threads contribute up to the latest observed timestamp, and `unlabeled` carries time without a supplied classification. Model call is elapsed time attributed directly to Agent run and can include harness overhead. The Overview and weekly Time and Tokens rankings exclude scheduled gaps and human-input waits from the totals and model-call shares. Thread activity retains both interval types. The wait anomaly comparison also excludes scheduled gaps. Hover a tile for its share of the displayed time. Between scheduled runs and Waiting for agent handoff end at the observed request. Admission wait begins at that request. The Runtime breakdown drill-down still exposes measured runtime.

For an agent answering where delivery time went, read Overview (`/api/dashboards/uid/plow-overview`) through Grafana MCP and send the **Delivery critical path** target to `POST /api/ds/query` with the requested `from` and `to` in epoch milliseconds, encoded as strings. Each row returns the requested and effective windows, trace cutoff, source coverage flags and unlinked Codex record count from the same publication as the ranking. The effective window is the intersection of the request and the published trace window. Coverage can be partial within that window when source evidence is missing. A row with a null **Activity** carries coverage only. If its effective bounds are null, the request overlaps no published trace window. The treemap displays activity rows, and **Model call share** uses the same effective window.

The same frame provides the published **Activity class** and a **Timing basis** for known classes. Model-call time can include harness overhead. A linked CI wait on the agent thread and the hosted CI queue or execution each have their own activity class.

An activity row gives **Affected threads**, **Top contributor thread**, and **Top contributor elapsed time** across the effective window. Use **Trace lookup from (UTC)** and **Trace lookup to (UTC)** for the longest observed interval of that activity on the leading thread. To inspect it through Grafana MCP, send those two bounds as epoch-millisecond strings to `POST /api/ds/query` with a query containing `refId: "A"`, `view: "threadTrace"`, the returned key as `threadId`, and datasource `{"type":"plow-thread-trace-datasource","uid":"plow-thread-trace"}`. Use the returned trace ID for a second query with `queryType: "traceId"`, the ID as `query`, and datasource `{"type":"tempo","uid":"plow-tempo"}`. If Grafana reports too many spans, narrow the lookup within the supplied interval. The contributor total sums all credited intervals for that activity on the thread within the effective window. The lookup bounds select one representative interval. For **Model call**, open **Agent run → Span attributes** and read `plow.timing.basis`. The waterfall shows the enclosing run’s elapsed time even when the lookup covers only part of it. Intervals credited to the run can include harness overhead.

The theme picker offers Plow and Grafana Dark. Older Light and System choices render with Plow. The Plow theme uses Ink on dashboard cards, the canvas, and the top and side navigation. The Overview treemap and Thread activity timeline use Meadow for model calls and Pale Sage for other machine activity. The timeline uses Golden Wheat for human-input waits. The timeline retains the colors and labels of older command subtype publications. The Runtime breakdown treemap applies the measured-runtime palette. Applying subtype colors requires evidence of the subtype in the published data. The pinned Grafana treemap exposes leaf colors and tooltip fields. Its renderer draws group backgrounds and tile labels, so the Wet Earth group fill and the approved failure badge require renderer support.

**Model call share** shows the share cumulatively from the start of the selected range to each point. It uses the same clipped critical-path intervals and human-input exclusion as the treemap. Overlapping threads contribute their own elapsed time. The last point matches the treemap for the full range. The line samples up to 120 times and starts once eligible time has accumulated. The overview refreshes every five minutes. The banner shows the cutoff in UTC and flags stale and partial coverage when reported.

Grafana supplies the selected range at query time, after Bend2 has published the critical-path intervals. The panel query clips those intervals and accumulates elapsed time from their start and end events. This keeps the samples bounded even when many threads overlap.

The **Command breakdown** table shows the published ranking directly on Overview, with runtime bars, execution counts, affected threads, and coverage. It reads the newest ranking at or before the overview cutoff. Select a category to open invocations pinned to that ranking. The table and ranked command tiles use the same prepared invocation runtimes. The Runtime breakdown table retains the disjoint overview command total.

In **Runtime breakdown**, **Command runtime by classification** shows classified T3 command activity. It reads the structured classification when present and recognizes earlier classified trace labels. Measured commands and estimated parts have separate runtime and count columns. The selected Overview snapshot limits the calculation to the portion covered by the current thread-trace publication. Plans contribute their classified parts once and parallel parts contribute their overlapping command time.

Use **Runtime ranking** for prepared category counts and individual invocations from PostgreSQL. Its top three categories are ordered by measured runtime.

### Verify the overview

Run `bash dashboard/enablement/verify.sh` to seed synthetic overview publications and query the provisioned panels as a Viewer. The fixture checks critical-path share agreement and empty coverage, an operation with unknown runtime, category zoom and the operation table, duplicate thread titles, published critical-path endpoints, missing path coverage, a stale observation, and clipping to the selected time range. For renderer verification, open the overview in Plow and Dark themes at 1440 and 1024 pixels wide. Below the banner, check that Model call share and Delivery critical path sit above PR Cycle Time and Thread activity, with Command breakdown below. Check that **Last 24 hours** shows hourly percentile lines and merge counts. Change the dashboard to **Last 15 minutes** and check that PR Cycle Time narrows to the same range. Select **Last 30 days** to see the trailing mean and daily count bars. Set an absolute date range that cuts through critical-path intervals and verify that the timeline clips both edges and PR Cycle Time uses the selected range. In **Command breakdown**, compare the runtime bars and keyboard-open a category to inspect its invocations. Use the keyboard to open **View runtime as a table**. Browse **Dashboards → Drill-downs**, open **Runtime source evidence** directly, and verify that it points you to Runtime ranking. Open the same dashboard from a selected invocation and verify that its receipts are present.

### Protected deployment

Dashboard delivery runs on Clanker through the user-level `plow-dashboard-delivery.timer`. It selects the most recent completed push to `main` with a passing Dashboard job from the last 20 completed repository-policy runs. Changes to the protected Time and Tokens worker, its capture inputs or its publication schema also select that job. The controller uses Platform’s existing Compose assembly to apply the verified Time and Tokens producers and build the protected Grafana service. It retains releases by full Git SHA and preserves the existing volumes.

From a verified release, run `bash dashboard/enablement/install-delivery.sh` to install or refresh the controller and timer. It uses the canonical Plow checkout, the host’s GitHub CLI and Git credentials, the existing `~/.config/plow-access/runtime.env`, and the existing Tailscale operator access. The controller checks PostgreSQL, Loki and Tempo before skipping a healthy release. It retries the observed rootless Docker duplicate-ID failure with the existing named data volume and Compose service. Operator-stopped dependencies stay stopped and other dependency failures are reported. The controller records the delivered SHA in `dashboard-delivered` in the Grafana runtime directory after the protected Viewer can read Overview and query its publication.

Use `systemctl --user start plow-dashboard-delivery.service` for an immediate check and `journalctl --user -u plow-dashboard-delivery.service` for the selected CI run and delivery result. To pause delivery before a rollback, disable the timer. Reapply the retained release with its original image tag and the existing runtime inputs.

Run `bash platform/enablement/deploy/legacy.sh --access` from the landed release with `PLOW_PG_READER_FILE` set to the existing private reader credential file. The [Compose overlay](enablement/deploy/overview.compose.yaml) joins the existing Load network and updates the protected Grafana service. The release stages a container-readable copy inside the owner-only runtime directory. Reapply when Load rotates the credential.

The authenticated `/app/` route opens Overview. Verify it, Runtime ranking and Plow health as the existing Viewer. Keep the pinned previous release for rollback.

## Plow health

Open **Plow health** from the overview in protected Grafana. **Extract · Source reports** shows the latest collector report per source scope and lane within the selected time range. **Records staged** is the cumulative count written to the local spool as of that report. **Unknown** means the report omitted the count. An absent lane has no report in that range.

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

**Transform → Load · Published outputs** shows when each prepared output cut off its inputs and when PostgreSQL stored it. A stale row can indicate a delay anywhere upstream. Compare the source reports before attributing it to a stage. Missing outputs appear as **No publication**. **Complete** and **Partial** reflect the reported coverage. **Unknown** means the publisher supplied no coverage flag. The **Thread traces** row reports the publication used by Overview’s Delivery critical path and the native waterfall. Use the saved target from the Published outputs table (panel 16) through Grafana MCP to read the trace window start, trace and CI coverage flags, and unlinked Codex record count alongside its cutoff. Compare the cutoff with Overview’s ranking before relating the coverage flags to a result.

Run `bash dashboard/enablement/verify.sh` to check recent, missing and stale publications as a Viewer. Run `bash dashboard/access/enablement/check.sh` to check the protected route, including source counts across adjacent hours, aggregation across streams and the health tenant boundary. In Grafana, open Plow health in Plow and Dark at 1440 and 1024 pixels wide. Hover the source volume chart to compare the total and each source count in the same interval. Use the keyboard to change the time range and check that the chart follows it. Choose a range before the fixture records to check the empty chart, then return to the original range.

## Thread Details

Select a thread in **Thread activity** on Overview and choose **Open thread waterfall**, or search the **Thread** dropdown by title on Thread Details. Existing links carry the scoped thread key. The native Tempo panel shows T3 agent runs, Codex tool calls, and linked GitHub Actions attempts, jobs and named steps. Select a Codex call or GitHub step and open **Span attributes** for its available safe input and command classification. GitHub step spans use the measured step clock. Supported compound steps have child spans labeled **estimated**. Their attributes show the timing method and link to the original step log. Codex tool spans use the rollout request and result clocks. T3 supplies lifecycle and ownership. Use the time picker to narrow the published 48-hour window. The waterfall includes the parents of visible spans for context. The line above the waterfall shows the source cutoff and flags incomplete coverage and unknown timing. A confirmed PR-watch block appears as **Waiting for CI** with a link to the PR. Expand the span to inspect matching GitHub evidence that falls within the wait.

On a Codex **Tool call** or **Wait for process output**, expand **Span attributes** and copy `plow.evidence.query` when available. If Grafana copies the whole attribute, parse its `value` string as JSON. Submit the query JSON through Grafana MCP or as the body of `POST /api/ds/query` with Viewer access. **Plow Source Evidence** returns the request and result receipt IDs and clocks for the selected Codex rollout session and call within the span bounds. Compare the returned **Time** values with the span start and end. The span measures request-to-result elapsed time. On a process wait, process runtime is unknown. If you came from **Delivery critical path**, the contributor total sums credited intervals and the lookup bounds open one representative interval. The Codex span shows the full observed tool envelope.

The Grafana datasource serializes the existing length-prefixed Codex span identity from Transform into the Viewer query. This works with existing PostgreSQL publications when the span has valid receipt coordinates. The Loki query selects the event kind and receipt ID and omits payloads and process identifiers. If the query is absent, either expected receipt is missing, or the lookup fails, check the trace window, cutoff and unlinked Codex count under **Thread traces** in **Plow health**. Check **Extract · Source reports** there for Codex collection status. A trace can still show its prepared clocks when the receipt lookup is unavailable.

The datasource selects waterfall rows from PostgreSQL before resolving ancestors and applying its span limit. It excludes T3 operation rows and their estimated command parts by source and ID. The prepared command rows continue to feed Runtime breakdown. The read boundary also applies to publications from earlier workers.

Supported compound commands have **estimated** child spans under the measured execution. For a simple sequence, Transform divides its measured interval evenly among the listed commands. Each stage of a simple pipeline uses the pipeline's full interval to show the overlap. Open a child span to see its command and timing basis.

Lifecycle markers show the end of a T3 run and recorded human input or T3 notifications. An interval between two runs is labeled by the next trigger when its timestamp matches the run request. With complete T3 evidence, unattributed gaps show that the trigger is unknown. With partial T3 evidence, a matched trigger shows the time since the observed run end. The gap measures time before the trigger and leaves admission wait as its own interval.

PostgreSQL supplies the prepared spans and their hierarchy. Grafana sends the selected spans to Tempo through OTLP and opens the resulting trace in the native panel. Filter or group classified spans with `plow.command.classification`, for example `File inspection`. Unclassified spans omit the attribute. Codex span labels describe the observed action when the source evidence supports it. Select a Codex span and expand **Span attributes** to see `plow.tool.name` and `plow.tool.input` when retained. Older timing-only records still appear as **Codex tool call**. Codex model and internal instrumentation spans remain in their native traces.

Run `bash dashboard/enablement/thread-trace-proof.sh` to exercise all three inputs through Restate and PostgreSQL. The proof stops Loki before resolving the thread as a Grafana Viewer, checks replay, and reads the resulting trace through the native Tempo datasource. In Plow and Dark at 1440 and 1024 pixels wide, select **Rust test** and expand **Span attributes**. Check that the tool name is `exec_command` and the input is `cargo test`. Find the single **exec** row at 37 ms and open its attributes. Its input is absent and it has no child rows. Narrow the range to the exec call and check that the agent run remains visible. Check **Wait for process output** for the empty input marker and **Codex tool call** for a timing-only span.

## PR cycle time

Open **PR cycle time** from Overview. **PR Cycle Time (opened -> merged)** plots p50, p90 and p95 of elapsed time from GitHub PR creation to merge, smoothed with a trailing mean over 10% of the selected time range. The panel query averages the published percentiles within the visible range and preserves days with no measurements. Ranges up to 48 hours use UTC-hour buckets. Wider ranges use UTC-day buckets. Background bars show merge counts per bucket across configured repositories. Read elapsed time on the left axis and PR counts on the right. The time picker starts at the last 28 days in UTC. The current day is in progress. Solid lines without point markers use the three Slate Blue shades from the [brand guidelines](../public/brand.md#percentile-charts). Shading spans zero to p50, p50 to p90, and p90 to p95. Buckets with zero samples have a gap in the percentile chart. The count legend marks a partial scan or unusable clocks. Source retention and collector backfill can also limit the observed population.

Run `bash platform/enablement/verify.sh` to push synthetic GitHub receipts through Loki, Restate and the native Bend2 executable. Read both provisioned chart queries and compare the percentile values, gaps and counts with the fixture. In loopback Grafana, open the chart from Overview at 1440 and 1024 pixels wide in Plow and Grafana Dark. Use the time picker, chart legend and panel data inspector to inspect a populated day and an empty date range.
