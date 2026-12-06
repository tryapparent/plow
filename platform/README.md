# Plow ETL platform

For a persistent standalone installation, use the repository-root Compose entry point in the [self-hosting guide](self-host/README.md).

The candidate is an opt-in Compose project for validating the handoff from acknowledged Loki evidence to PostgreSQL and Grafana. It uses its own project name and volumes. Published candidate ports bind to loopback. The existing Clanker Compose project continues to serve the legacy entry points during the migration.

## Stage interfaces

| Stage | Interface |
| --- | --- |
| Extract | The exported `read` and `discover` functions in `extract/loki.ts`. Supply a bounded half-open range of decimal nanosecond timestamps and the Loki origin and tenant. Reads return evidence rows and a partial flag. Reads for a source reference confirm whether Loki contains that exact row. |
| Transform | The native Bend2 `transform` executable consumes and emits the versioned JSON interface on stdin/stdout. Supply `mode: "transform-v1"`, `cutoffMs`, `evidence` and `partial`. |
| Load | The JSON stdin/stdout interface in `load/postgres/publish.ts`. `upsert` writes canonical executions. `publish` writes both executions and a coherent ranking snapshot in one transaction. PostgreSQL provides the read interface to Dashboard. |
| Dashboard | A dashboard-owned Compose fragment provisions Grafana with a read-only PostgreSQL credential. The latest ranking query uses the prepared snapshot, cutoff and coverage. |

## Restate ingress

Call the asynchronous `/send` form for admission or the synchronous form when the caller needs the result.

| Method | Input | Effect |
| --- | --- | --- |
| `POST /PlowEtl/source` | Extract's stable v1 Loki reference | Confirm the acknowledged record, read its bounded evidence context and upsert canonical executions. |
| `POST /PlowEtl/reconcile` | `startMs` inclusive, `cutoffMs` exclusive | Reprocess evidence whose individual trigger may have been lost. |
| `POST /PlowEtl/roll` | A fixed cutoff | Transform the trailing 24 hours and atomically publish the resulting execution and ranking facts. |

Extract may retry a source request with the same Restate idempotency key. Restate journals the prepared facts and the publication receipt. A lost acknowledgement from Load can cause a write to run again with the same prepared facts. Load's transaction and replay identity govern the resulting rows and publication time.

Time and Tokens, estimated spend, thread traces, and PR cycle time run on independent schedules. Plow health treats a time, spend, or trace cutoff older than 15 minutes as stale by default. A later cutoff can pick up evidence that arrived after an earlier read. Operators can reconcile older retained evidence with an explicit bounded range. Extract and Bend2 govern evidence coverage, and the orchestrator passes their partial flags through to publication.

`POST /PlowOverview/roll` publishes prepared work share, operation totals, and observed thread lifecycle at a fixed cutoff. The T3 activity and GitHub job reads each cover 24 hours plus one hour for crossing intervals and use separate scan budgets. A separately bounded observation read covers the five minutes through the cutoff. Bend2 owns the 60-second freshness rule and the observation, clock, and coverage semantics. The worker keeps both manual replay handlers and their read views for retained evidence. Scheduled ranking and Overview publishing have retired. On upgrade, the existing Restate schedule objects accept delayed ticks under their original names and keys, clear their running state, and finish without sending a roll or scheduling another tick. A roll already admitted before the upgrade may finish. Keep the existing journal and PostgreSQL volumes.

The critical-path roll reads a five-minute observation-only slice through its cutoff and publishes screened titles and observation clocks after publishing time and timeline. A small compiled Bend2 policy applies the existing lifecycle admission and conflict rules. Source rows that do not yield a title keep their observation clock for the picker.

## Verify on loopback

Run `bash platform/enablement/verify.sh` from a checkout containing the stage entry points. Docker Compose, Node, curl, jq, and OpenSSL are required. The script creates an isolated project, provisions ephemeral local credentials, and exercises source acknowledgement, reconciliation, publication retry and replay, and the provisioned Grafana query. It removes the candidate containers and volumes on exit and reports the private evidence directory.

On GitHub Actions, the Platform job runs `verify.sh --etl`. Once the worker and Grafana images are ready, standalone startup and the loopback ETL proof run concurrently. Each uses its own Compose project, credentials and storage, so the ETL outage and replay checks cannot interrupt the standalone schedules. The verifier waits for both results and both teardowns. Local verification that builds its own images runs the proofs in sequence to keep build resource use bounded. The telemetry job runs the standalone GitHub and T3 collector proofs and the legacy loopback proof while the ETL and Grafana jobs run.

A fresh Bend2 compiler bundle download retries a connection timeout once for the affected file within the original 30-second deadline. This covers the transient timeout observed in CI while keeping the pinned source digest and deadline in force. A persistent timeout fails the build with its transport error.

The worker image generates native Transform C before compiling the thread-trace JavaScript module to keep the two Bend2 compiler processes' peak memory use apart. BuildKit orders the stages through a read-only mount of an empty file created after native source generation. Changes to generated C leave that file's checksum stable, so native-only changes can reuse the thread-trace compilation. Clang builds the native executable while any uncached thread-trace compilation runs. The thread-trace compiler uses a 10 GiB heap for the trace, activity and operation attribution policies. Native source generation uses a 14 GiB V8 old-generation limit and a 64 MiB semi-space. The combined policy with cutoff-specific spend bindings exhausted the previous 13 GiB limit while generating C. The compiler stages remain staggered to leave room for BuildKit and the system on standard hosted Linux runners. These settings apply to the C generator and its launcher. Native source generation has an eight-minute deadline and Clang has a separate five-minute deadline. The resulting image and the hosted policy artifact contain the compiled policies.

The Node subprocess that builds `thread-trace.mjs` has 180 seconds to compile. The combined worker build on main exceeded the previous 90-second deadline after the expanded spend and wait policies landed. Node applies the limit to the compiler subprocess after the pinned inputs are prepared. On timeout it kills the child and reports the deadline, artifact name and Bend2 entry point. The module is staged in compiler scratch space and moved into place only after a successful compile produces a non-empty artifact. Bend2 emits the policy, while the Node host owns the subprocess deadline and artifact publication.

The native build allows up to 480 seconds for Bend2 to generate C and 300 seconds for Clang to compile it. The two-minute Clang deadline expired after Bend2 successfully lowered the native policy during the file revisits build. A Clang timeout identifies that phase and the target executable.

The candidate uses `platform/compose.yaml` explicitly. The legacy assembly uses `platform/legacy/compose.yaml`.

## Restate dashboard on Clanker

Start the standalone production Restate service and apply its private dashboard route with `bash platform/enablement/deploy/restate.sh`. The deployment command requires `PLOW_RESTATE_ADMIN_PORT` for the local admin listener, `PLOW_RESTATE_TAILNET_PORT` for a dedicated HTTPS listener, and `PLOW_RESTATE_VIEWER` for the approved Tailscale login. Supply these values through the deployment environment.

The standalone project retains its journal in the `plow-restate_restate-data` volume. The owner-only Unix socket trusts the Tailscale Serve login header and proxies the dashboard, its assets, and the read-only SQL query endpoint. Restate ingress and admin listeners bind to loopback. The Tailscale listener exposes the dashboard at `/ui/`.

The deployment persists the Restate node name alongside its private settings. On a host with an older journal and no saved name, set `PLOW_RESTATE_NODE_NAME` once to the identity in Restate's startup diagnostic. Reapply with that same identity and original volume to retain deployments and invocation state across container replacement.

This deployment starts Restate and its viewer. Production ETL worker deployment, scheduling, and stage connections have their own lifecycle. Confirm cluster services through the dashboard after applying those connections.

## Production producer

Use `platform/production.compose.yaml` from the landed Platform checkout. This Compose project attaches the worker to the existing evidence, storage, and Restate Docker networks. `PLOW_ETL_IMAGE` identifies the worker build from the landed revision. `PLOW_ETL_WRITER_FILE` names the existing Load worker-password file. The Restate service retains its separate lifecycle and journal volume.

Build and start the worker with `docker compose -p plow-etl-production -f platform/production.compose.yaml up -d --build --wait plow-etl`. Register the service and start rolling publication with `docker compose -p plow-etl-production -f platform/production.compose.yaml run --rm --no-deps plow-etl-register`. Read back service registration and the latest snapshot through the approved admin and published read interfaces.

Apply the additive Load overview schema before deploying the overview worker. The worker serves ranking on its existing internal port 9080 and registers overview separately on port 9081. This lets Restate retain the ranking deployment and journals while adding the overview schedule. Confirm both cutoffs through the read-only PostgreSQL views before switching Grafana's default.

Apply the thread trace schema migration before updating the worker. Registration adds `PlowThreadTraces` and `PlowThreadTraceSchedule` on internal port 9082 of the existing worker. The schedule runs every 15 minutes and publishes a rolling 48-hour window. The reader scans three extra hours for earlier links and intervals that overlap the window. The detailed trace worker publishes the prepared snapshot directly to Load and journals only its compact publication receipt. This keeps a dense prepared snapshot out of Restate’s message limit. The worker verifies whether the requested cutoff has already published before reading Loki, so a lost acknowledgment reuses the committed receipt. Existing journal entries that contain compressed snapshots still replay through the original publisher. Detailed trace subprocess output is bounded at 64 MiB. The critical-path summary retains its existing 32 MiB limit. Verify a publication in `plow_read.thread_trace_publication` and its linked intervals in `plow_read.thread_trace_spans` before rolling out the Thread Details reader.

For Codex tool metadata, apply the Load migration before rebuilding the worker and restarting the existing collector from the landed release. Verify `tool_name` and `tool_input` on a newly published Codex span in `plow_read.thread_trace_spans`. Calls collected before the upgrade have timing-only evidence unless the source is replayed.

The worker sends each UTC hour to the JavaScript build of the Bend2 thread trace policy through a pipe. The policy retains the indexes needed to pair calls and attach T3 and CI evidence across hour boundaries. It emits one prepared snapshot when all hours have arrived. The worker image compiles and includes this policy at build time.

## Scheduled PR cycle time

The existing worker serves `POST /PlowCycleTime/cycleTime` with a millisecond `cutoffMs` on internal port 9083. Its hourly schedule reads the current UTC merge day and the preceding 27 days in four bounded Loki windows. Extract reads merged PR records and explicit T3 links, then reads lifecycle evidence for the linked thread keys and usage for the sessions selected by Transform. T3 lifecycle reads query six-hour slices and subdivide unread intervals because repeated run revisions can exhaust a shared daily Loki scan budget before later receipts are reached. Both the scan and window deadlines remain bounded. Platform packs identical T3 run bodies before applying transfer budgets and retains every observation and revision clock for Bend2 to reconcile at the cutoff. The original source rows and their exact references remain available through Extract. Platform gives the first lifecycle read a 64 MiB input budget. Merge, link, start recovery, and completion recovery inputs each have a separate 16 MiB budget. A capped input is marked partial before the native worker processes it. The bounded Codex reads pass all returned usage receipts in the same compact format used by the spend publication. The format preserves the source locator and independent usage coverage flag. Native Bend2 calculates repository cycle time and spend alongside the open-to-merge percentiles. Load publishes the report in one transaction for Grafana. The protected release updates the running T3 capture lanes when their collector inputs change. It reuses their provider access and durable state so backfill can refresh recent ownership receipts without resetting checkpoints.

A partial lifecycle scan can retain a run’s start while losing the later completion among repeated updates. The worker reads completion records for the same linked thread keys and cutoff in a separate bounded scan before selecting Codex sessions. A separate input budget keeps these records from displacing existing start and wait evidence. Bend2 still reconciles run revisions and observation clocks, and the original partial coverage flag remains visible.

If that pass still shows recent PR phases without observed execution, the worker rereads up to 64 distinct threads requested by Bend2, from newest merge first. This read has its own 16 MiB transfer budget. The worker reconciles those observations before choosing sessions, and a partial lifecycle read remains partial in the publication.

Apply the additive Load migration before updating the existing ETL worker. Re-run the worker registration command to register the schedule and start hourly publication. Read the cutoff, daily merge counts and hourly summaries from `plow_read.pr_cycle_time` before verifying the Grafana chart.

To run the Plow skill after each five new merged PRs, configure the optional
[T3 merge trigger](runtime/merge-trigger.md).

## Scheduled estimated spend

The ETL worker serves `POST /PlowSpend/roll` with a millisecond
`cutoffMs` on internal port 9084. Registration starts a fifteen-minute
schedule. The worker reads retained usage and safe action receipts in
separate six-hour scans and passes their spend fields and source references
to the native transform. The prepared report has a 64 MiB limit before
compression. It covers 24 hours and uses an extra hour
of predecessor evidence for cumulative counters. Each new refresh reads the
rolling source window again so retained late arrivals can revise the next
publication. Empty windows publish coverage and zero priced requests.

Apply the additive Load migration before updating and registering the
existing worker. The existing Codex capture workers must run a release with
usage capture for the source window to contain usage. Verify in the
scheduled spend scenario in [verification.json](enablement/verification.json)
and read the publication cutoff and pricing revision in
`plow_read.spend_latest`.

## Scheduled critical-path summary

The existing ETL worker exposes `POST /PlowCriticalPath/roll` on internal
port 9085. Its two-minute schedule streams the 24-hour evidence
window and the same three-hour lookback used to recover overlapping thread
activity. Bend2 publishes the activity totals and hourly cumulative points,
ranked anomalies and a two-hour timeline. A critical-path scan has a twelve-minute
stage limit. Registration reconciles the thirteen-minute Restate inactivity
timeout on the existing service and retains its deployment identity. The separate waterfall
publication continues to cover 48 hours. Apply the Load migration before
registering the worker and verify both publications through their read views.
After a schedule update, an already queued tick can take up to the previous
interval to arrive. It uses the new interval when it queues its successor.

## Time and Tokens delivery on Clanker

The existing protected Grafana delivery timer runs the landed Platform
entry point before switching the dashboard image. The entry point requires
a successful repository-policy run for the exact revision on `main`.
It uses the configured inputs already attached to the `plow-load`,
`plow-etl-production`, and `plow-grafana` Compose projects. PostgreSQL
migrations apply without rotating role credentials. Capture retains the
shared spool and state volume. When an Alloy input changes, delivery reapplies
the Alloy service with its existing loopback receiver port, shared spool and
positions volume. A worker refresh retains the Restate journal
and re-registers the rolling schedules. Unrelated Grafana edits reuse
the installed worker and capture images.

When a producer change requires a new worker image on amd64 Linux, the release
can copy the compiled Bend2 policies from the passing main run for that exact
revision. The download has a 30-second limit. Release checks the recorded
repository, revision, run, build target, and policy digests before using the
files. Expired artifacts, incompatible files, and other artifact failures fall
back to the existing Compose build. This lets rollout reuse the compiler work
that already passed CI while keeping the worker image and its runtime inputs
tied to the landed checkout.

Use the protected delivery journal to match the verified CI run to the
installed release. Query `plow_read.spend_latest`,
`plow_read.critical_path_summary`, `plow_read.timeline_publication`, and
`plow_read.pr_cycle_time` as the Grafana Viewer to verify the published
cutoffs and coverage. The retained Codex worker resumes from its persisted
checkpoints and revisits sessions that predate the usage capture format.

Hosted Platform CI compiles the four ETL worker policies once per workflow.
Artifact downloads can have owner-only permissions. The runtime image sets
the native executable and JavaScript module permissions explicitly so the
`postgres` service user can run all four policies.
The preparation job exports the policy files from the same Dockerfile that
builds the worker. Platform and Grafana integration download the artifact for
their exact checkout in the same workflow run. Each runner uses Docker Buildx
Bake to build and load the worker and Grafana images concurrently after the
policy download. The two suites run in parallel after preparation, and
telemetry runs independently.

With prepared images, Grafana integration runs the protected access and
Thread Details proofs together because each owns a separate loopback Compose
project and temporary evidence directory. The verifier collects both exit
statuses and waits for cleanup. If interrupted, it stops both fixture process
groups so each fixture can clean up its own project. Local builds keep the
serial path.

The preparation job seeds the compiler layer cache on main. BuildKit checks
input compatibility, and the cache scope includes the compiler inputs and
runner architecture. Preparation also reads the first parent's existing
scope when it differs, so a changed policy can reuse the parent's compatible
dependency and policy layers. Each compile stage copies the source groups it
uses. When a policy adds an import outside those groups, update the worker
Dockerfile alongside it. The first parent comes from the actual checkout, including
on pull request merge builds. No cache index is written for that parent.
The legacy shared scope can still provide compatible layers. The artifact
expires after one day. A later rerun with no
available artifact builds from source through the ordinary Dockerfile path.
The runner finishes that worker build before starting Grafana to avoid
competing with native compilation. Local and production builds use the same
worker source path.

The prepared Platform and Grafana verification scripts time the commands they
launch with Bash's runner clock and log only reviewed command IDs, interval
bounds, and exit status. Parallel proofs keep their individual process groups
and may overlap. The trace retains their actual intervals, and the elapsed
ranking credits the overlap once. Uninstrumented setup, cleanup and nested work
remain on their enclosing command or step.
