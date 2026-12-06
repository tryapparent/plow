# Extract

Alloy owns file positions, OTLP routing and durable Loki export. Harness-specific interfaces live under [harness/](harness/). The [established capture commands](readers/README.md) stage the normalized Codex, T3 and GitHub records for those receivers. The Codex file and archive reader and T3 and GitHub clients cover source formats and protocols that Alloy does not read directly. Existing evidence file receiver identities, queues, tenants, volumes, and file positions are preserved. The Codex live trace processor is loaded as a harness adapter.

## Evidence readback

[The public Extract module](loki.ts) exports `discover(window, endpoint)` and `read({ ...window, reference? }, endpoint)`. The endpoint takes an HTTP(S) `origin` and a single Loki `tenant`. A window takes decimal-string `startNs` and `endNs` and covers the half-open indexed-time interval `[startNs, endNs)`, up to eight days. Use smaller windows for dense streams. The module requests categorized Loki labels so indexed stream labels and structured metadata remain distinct.

| Indexed `plow_source` | Stored evidence |
| --- | --- |
| `codex_history` | Rollout tool call and result envelopes with native call and session IDs and source clocks, plus a validated request tool name and available safe input facts. Live and retained rollout capture also keeps reported token counts. |
| `codex_thread_observation` | Native App Server thread names, sampled states, active root turn witnesses, and poll coverage. |
| `claude_code_history` | Claude tool-use and tool-result receipts, message usage, and headless session summaries. |
| `pi_history` | Pi session header, tool calls and results, message and tool usage, and standalone usage receipts from a session file. |
| `antigravity_history` | Antigravity CLI headless init, step and result receipts. |
| `t3` | The single-run reader's native T3 run and verified session binding. |
| `t3_history` | Run revisions, operation envelopes, PR links and source coverage from the bounded native T3 API. |
| `t3_file_actions` | Provider command lifecycle frames with thread, turn and item IDs, structured actions and native item clocks. The provider log clock supplies indexed time when the item clock is unavailable. |
| `github_history` | The [GitHub collector's](readers/github/README.md) scoped workflow, attempt and pull request evidence. Records with unknown source clocks retain null and use Alloy's observation clock for indexing. |

Codex rollout capture preserves owned turn start, completion and interruption receipts with the installation scope, native session and turn IDs, and the original envelope clock. Where present, the payload's native start and completion clocks retain their reported precision in seconds. Keeping these clocks separate lets Transform distinguish the recorded event from its execution boundary. A terminal event with a structured error keeps a failure flag at the original event identity and clock. Copied fork prefixes, messages and error text stay out of these receipts.

The Codex backfill revisits retained fork rollouts in the PR-cycle lookback. An observed child-owned checkpoint establishes when local usage belongs to the fork. The reader can reproduce the old projection for those records and stage a correction with the exact digest and clock of the obsolete parent receipt. Existing source rows remain in Loki for replay.

Collector health remains on its separate tenant, and Tempo retains live Codex spans. Source windows describe acknowledged Loki entries. They cannot establish which native events were never emitted, retained or collected. The original record, clock fields and available structured metadata determine what the caller can infer about provenance and coverage.

## Codex thread observation

Use `node extract/harness/codex/source/lifecycle/read.ts` alongside an existing
Codex App Server whose local transport is a Unix socket. Set
`PLOW_CODEX_APP_SERVER_SOCKET` to the absolute socket path,
`PLOW_CAPTURE_SCOPE` to the alias used by the rollout reader and PR creation
command, `PLOW_CAPTURE_STATE` to private compiler state, and `PLOW_CAPTURE_SPOOL`
to the shared Alloy spool. Add `--once` to sample once. Configure one reader per
installation alias and keep the App Server socket accessible only to its trusted
users. The reader opens an independent connection and only uses inventory,
metadata, and turn-summary reads.

Each poll covers up to 256 currently loaded threads, runs every 20 seconds, and
has a 15-second deadline. It records scoped IDs, screened titles, states, and
clocked observations. The active root turn ID is checked against the App Server's
latest in-progress turn summary. The reader requests no turn items and persists
no messages, command arguments, or directory paths. A missing socket, truncated
inventory, unavailable thread, or unconfirmed active turn yields partial coverage.
The inventory describes this server's loaded threads. Use the rollout reader
for terminal clocks and historical replay. The existing Claude Code, Pi, and
Antigravity imports read retained or streamed events. Their current inputs have
no equivalent live loaded-thread inventory. [Codex App Server protocol](https://learn.chatgpt.com/docs/app-server#track-thread-status-changes)

The five-minute observation read supplies screened titles for active and idle
threads. Thread Details and Time and Tokens use a separate five-minute native
observation read alongside their hourly history. An exact matching running
sample extends the observed prefix of an open rollout turn through the sample
clock. Completion and wait boundaries require their own evidence.

Codex rollout capture preserves merge submissions that carry a scoped native
turn and a valid `plow-merge` client message ID. The receipt contains the batch,
thread, turn and item IDs and the source clocks. Prompt text is omitted. The
existing Claude Code, Pi and Antigravity inputs have no matching Codex App Server
message ID. [Native merge dispatch](../platform/runtime/merge-trigger.md#native-codex-cutover-requirements)

The [native merge dispatch interface](harness/codex/source/dispatch/index.ts) gives Platform the Unix App Server transport and a bounded read for a scoped native batch. The reader returns source envelopes and partial coverage. Platform coordinates submission and uses Transform to reconcile the outcome.

## Pull request cycle evidence

The scheduled PR-cycle read scans exact PR, thread, and session keys in UTC
day slices, newest first. Larger pages amortize Loki requests on dense
history while each key scan shares a deadline across its slices. The T3
transfer coalesces repeated observations of identical wire claims and keeps
the original record and locator with the earliest observation. PR-link
receipts for the same repository, PR, thread, and creation clock carry the
same association claim across observation revisions. Distinct claims reach
Bend2 for ownership and clock reconciliation. Timed-out or saturated reads
still report partial coverage.

The PR lookup also accepts explicit `codex_pr_link` claims in `codex_history`.
They carry the lowercased GitHub repository, PR number, scoped thread ID,
link source, and observation clock. Both link sources resolve against the
same GitHub merge receipt. The original Loki references remain valid, and
the historical repository-name translation applies to retained T3 claims.
The lifecycle lookup reads `codex_turn` records for the exact scoped thread
keys selected by the link lookup. Completion recovery includes completed
and interrupted Codex turns and keeps its existing bounds.

To record a PR created from a Codex tool call, use
`node extract/harness/codex/results/pr-create.ts owner/repo request.json`.
The request file uses GitHub's create-PR API fields. The command uses the
existing `gh` authentication, the native `CODEX_THREAD_ID` and
`CODEX_TOOL_CALL_ID` supplied to Codex shell commands,
and a writable `PLOW_CAPTURE_SPOOL` directory.
`PLOW_CAPTURE_SCOPE` must match the Codex collector's installation alias.
It stages a creation receipt only after an HTTP 201 response whose PR number
and base repository agree with its canonical URL. It prints that URL and
stores no request body or PR text. If writing the receipt fails after
creation, the printed URL identifies the existing PR without a second create
call. Plow still uses its GitHub collector for merge evidence.
Codex can share a root session ID across threads. The collector scopes the
receipt to the shell's thread ID so a child opening a PR remains the creator.
[Codex command metadata](https://github.com/openai/codex/tree/main/codex-rs/exec-server#command-metadata)

`discover` returns `{references, partial}`. A version-one reference contains `version`, `labels` (including `plow_source`), `timestampNs`, and `lineSha256` over the UTF-8 Loki line. `validReference(value)` validates the wire shape. Labels are sorted when computing the idempotency key. Exact redelivery within one tenant converges even when label order or Loki observation metadata differs. Native event IDs live in the source records, where Transform can reconcile copies with different indexed clocks, revisions or encodings. The Loki endpoint and tenant come from the single-tenant runtime configuration.

`read` returns `{evidence, partial, referenceFound?}`. Each evidence row contains `reference`, the decoded JSON object as `record`, `metadata`, and optional `syntax`. The reader checks an exact reference independently when it falls outside the context window or the context scan did not return it. `referenceFound` reports wire-level presence, including presence of a line with invalid JSON. A non-object or unparseable line is omitted and makes the read partial. A well-formed but incomplete object passes through for Bend2 to interpret. If a query exhausts its page or byte budget, or more entries share an indexed nanosecond than the bounded exact query can verify, the adapter returns available evidence with `partial: true`. HTTP and envelope errors fail the operation so callers can retry. These interfaces perform transport and syntax work. Bend2 owns evidence identity, interpretation, attribution and coverage.

For the Grafana overview, `readOverview({ ...window, threadObservationStartNs }, endpoint)` reads T3 activity runs and operations alongside the separate thread observation scan. The Loki adapter selects the source record types consumed by the Overview transform. Unparseable T3 history still marks coverage partial. Both scans keep their own window and independent page-count, byte and time budgets. Activity uses 512 entries per normal page to cover more of the trailing window within the same limits.

For Thread Details, `readThreadTraceHours(window, endpoint)` yields one batch per UTC hour, clipped to the supplied half-open window. Each batch reads T3 runs, operations and lifecycle triggers, T3 CI and PR links, GitHub Actions records, and Codex tool receipts in separate scans. The scans run one at a time to bound Loki load. A scan that times out or leaves an unread suffix after reaching its budget retries over two half-open slices, with at most six rounds of subdivision. If a resulting slice still leaves evidence unread, the batch retains partial coverage. A single indexed T3 activity nanosecond gets an exact retry of up to 4,096 entries, which covers repeated running observations at one start clock. Full responses at that bound still report partial coverage. Each batch carries overall, lifecycle, and CI coverage flags. T3 history capture records web and mobile user input and T3 notifications using scoped IDs, run IDs and source clocks. The event records omit message bodies and attachments. Backfill revisits recent threads once to collect their trigger metadata.

Time and Tokens and Thread Details share the normalized source batches for complete UTC hours in the same worker. The cache uses the Loki origin, tenant and exact hour as its key, coalesces concurrent reads and keeps up to 64 hours within a 128 MiB serialized-memory budget. The most recently closed hour is eligible for reuse for two minutes from scan start. Older hours expire after ten minutes, including hours far behind the cutoff. The next reader refreshes an expired hour from Loki, so a late import can appear in the next publication after expiry if its timestamp is still in the read window. Coverage describes the retained scan. Clipped boundary hours always scan their exact ranges. Failed reads propagate for retry, and partial batches retain their diagnostics and are not kept for subsequent reads. A worker restart starts with an empty cache.

Time and Tokens still reads its spend inputs independently. It derives Codex command syntax from the shared receipts. If the syntax budget is exceeded, it falls back to the original split-and-read path. Both jobs send evidence in UTC-hour order through their existing Transform entry points, which pair receipts across hours and retain the original Loki references.

Partial Thread Details reads also emit safe diagnostics for each affected UTC-hour scan. A diagnostic contains the input lane, the half-open millisecond interval and a fixed reason code. Recovered splits do not report the abandoned read, and a hard error still fails the read for Restate to retry. The scan interval bounds the affected query. The receipt carries no original log line, labels, or warning text.

Codex spend reads retain the rollout turn ID on usage and tool requests when
the source supplies it. Requests also retain the native call ID so callers
can resolve the corresponding tool result. Capture keeps existing event IDs
on replay and omits the turn field from requests without turn context.
For a top-level wrapped call to `tools.apply_patch` with a literal argument,
the request keeps the wrapper name and records the patch tool without its
arguments. Conditional bodies and computed patch arguments do not supply
this evidence.

Backfill revisits checkpointed rollouts for projection upgrades. The wrapped
edit upgrade covers files modified within seven days plus the usage lookback
hour. The action turn upgrade covers files and observed tool requests within
the 48-hour thread trace window. It republishes requests with an explicit
rollout turn so recent priced receipts can recover an exact action link.
The existing per-poll file and record limits still apply. The offset and
projection revision are committed together after publishing each chunk so
an interrupted reread resumes from the saved checkpoint. Source IDs remain
stable across the reread. Newly appended records go through ordinary capture.

## T3 thread observations

The existing live T3 shell inventory poll writes version 2 `t3_thread_observation` and `t3_thread_observation_coverage` receipts to a separate private spool. The Alloy stream is `{plow_source="t3_thread_observation"}`. Call `read({ ...window, includeThreadObservations: true }, endpoint)` to include those receipts, including when reading an exact observation reference. Ordinary reads, discovery, and default reference validation keep their existing source selection.

With that opt-in, supply `threadObservationStartNs` as a decimal nanosecond string to read observations over `[threadObservationStartNs, endNs)` and ordinary evidence over `[startNs, endNs)`. Both windows must be nonempty and at most eight days. Each scan has its own page and byte budget. The result is partial if either scan is partial. With no separate start, both sources share the original window and budget. An exact reference can still be read outside its scan window.

| Fields | Source and meaning |
| --- | --- |
| `schemaVersion`, `eventId`, `threadKey`, `threadId` | Version 2. The scoped thread key combines the configured source alias and native thread ID. An observation ID also includes its shell receipt time. |
| `title`, `status` | Screened shell title and status of the latest displayed run. Status is `idle`, `preparing`, `queued`, `starting`, `running`, `waiting`, `completed`, `interrupted`, `failed`, `cancelled`, or `rolled_back` when supplied. Titles over 256 characters or matching credential markers are omitted. |
| `latestRunId`, `latestRunRequestedMs`, `latestRunStartedMs`, `latestRunCompletedMs` | Native ID and phase endpoints for the latest displayed run. |
| `activeRunId`, `activityRunStatus`, `activityRunStartedMs`, `blockedOnThreadWait` | Independently reported active run facts. Activity status is `preparing`, `starting`, `running`, or `waiting` when supplied. Use latest-run clocks for the active run only when the IDs agree. |
| `pendingRuntimeRequest` | Either null or `{kind, createdMs, blocking}`. Kinds are `command`, `file-read`, `file-change`, `mcp-elicitation`, `permission`, `dynamic_tool_call`, `user_input`, or `auth_refresh`. |
| `archivedAtMs`, `settledAtMs`, `settledOverride` | The shell's lifecycle facts when supplied. |
| `observedMs`, `timestampMs`, `sourceRevisionMs` | Successful shell response receipt time, Loki indexing time (the same value), and the source thread revision from `updatedAt`. |

Clocks are epoch milliseconds. Missing optional facts are null, and a supplied false boolean stays false. Stock shell version 2 provides run identifiers and run clocks. Transform owns status precedence and freshness thresholds. Missing or stale observations are unknown. Absence from a poll does not establish closure. The reader retains the existing shell request and 15-second delay between cycles, plus source and processing time.

Each successful poll writes a `t3_thread_observation_coverage` v2 receipt with `scope`, `eventId`, `observedMs`, `timestampMs`, `scannedCount`, `candidateCount`, `emittedCount`, and `partial`. Admission gives priority to native live run, wait, and pending-request evidence, including evidence with an unchanged source revision. Other thread receipts require a source revision within five minutes so recent transitions are visible. Bend2 selects eligible rows, and the spool adapter writes at most 511 thread receipts and one coverage receipt per poll clock. If fewer thread receipts are emitted than admitted candidates, the marker sets `partial: true` and Extract propagates it in readback. A successful empty poll still has a coverage receipt. Retained v1 receipts remain readable for provenance, with the deployed stock shell mismatch limiting their lifecycle fields.

## Submission and replay

After a positive Loki readback, [the handoff](handoff.ts) sends the reference to `POST /PlowEtl/source/send` with its stable `Idempotency-Key`. The HTTP success is Restate admission. The handler owns processing completion. File positions and the Alloy sending queue establish earlier transport checkpoints.

Use the same command for a recent interval, an interrupted interval, or an older retained interval. Supply decimal nanosecond bounds and private candidate endpoints.

```sh
PLOW_LOKI_ORIGIN=http://127.0.0.1:3100 \
PLOW_LOKI_TENANT=plow-fixture \
PLOW_RESTATE_INGRESS=http://127.0.0.1:8080 \
  node extract/handoff.ts START_NS END_NS
```

The command reports counts and exits nonzero if any submission fails or the discovery is partial. Replay the same window after admission recovers. Narrow capped windows before retrying. A long outage or newly imported old events require rescanning their indexed event time, which can precede the wall-clock arrival by days. Loki is the durable recovery input while the entries are retained. Platform owns scheduled sweeps, Restate registration and downstream replay safety after an ingress idempotency key expires.

## Harness JSONL imports

Feed newline-complete JSONL to the importer from a retained file or a live pipe. Use the private spool already mounted by Alloy. For Claude Code, supply an existing local transcript or saved headless NDJSON. For Pi, supply one session JSONL starting at its header. For Antigravity CLI, supply the documented headless `stream-json` output. For live following of one local transcript on Linux, replace file redirection with `tail -n +1 -f -- "$transcript" |` before the importer and stop following when that file is complete.

```sh
PLOW_CAPTURE_SCOPE=claude-installation node extract/harness/import.ts claude-code "$PLOW_CAPTURE_SPOOL" < "$transcript"
PLOW_CAPTURE_SCOPE=pi-installation node extract/harness/import.ts pi "$PLOW_CAPTURE_SPOOL" < "$pi_session"
PLOW_CAPTURE_SCOPE=antigravity-capture node extract/harness/import.ts antigravity "$PLOW_CAPTURE_SPOOL" < "$headless_stream"
```

Each complete input row is staged as an immutable, content-addressed chunk. Reuse the scope and spool when replaying the same input. A Claude or Pi scope identifies a source installation. An Antigravity scope identifies one stream capture. Use a distinct alias for separate Antigravity captures that resume the same conversation so their step indexes stay scoped. The importer reports malformed, oversized, and incomplete JSON lines as partial and exits with status 2 after preserving the complete records. Valid events outside the supported projection are skipped. The stream can be replayed from its beginning to recover a truncated final record after it is completed.

The importer performs external stream and file I/O and decodes nested foreign JSON fields. Capture omits prompt content, tool inputs and outputs, raw responses, and other unneeded fields. Claude receipt timestamps come from the original envelope when present. Antigravity headless step durations are reported in seconds and the recorded events have no source wall-clock timestamp. Loki indexes clockless receipts at observation time. On recovery into a new empty spool, the observation clock can change while the receipt digest and source coordinates remain stable. Google documents the local transcript path but does not specify its record schema, so Antigravity history here means retained headless streams. [Claude Agent SDK types](https://code.claude.com/docs/en/agent-sdk/typescript) · [Antigravity stream contract](https://antigravity.google/docs/cli/headless/)

Extract stores source-native receipts. [Transform](../transform/README.md) owns pairing tool calls and results, reconciling source identities and replay, and normalizing usage and cache metrics in Bend2. Claude tool-use and tool-result timestamps bound the observed envelope. Claude can repeat message usage across frames with one message ID, and the assistant output count can be provisional. The headless result usage and cumulative per-model usage stay distinct. Claude's ordinary input count excludes cache reads and writes. Antigravity step and cumulative usage are distinct, and its input accounting must be verified for the source version and mode before calculating cache reuse. Pi preserves its entry and nested message clocks separately, plus native parent entry IDs and reported usage. Runtime Transform maps Codex, Claude, Pi, and Antigravity tool receipts. A shared usage report is still outside the runtime policy. [Pi session format](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/session-format.md) · [Claude cache accounting](https://code.claude.com/docs/en/monitoring-usage) · [Antigravity usage examples](https://antigravity.google/docs/cli/headless/)

## Bash syntax facts

T3 history preserves reviewed command input beside the existing clocks. This includes both literal Bash wrapper quote forms and bounded source-inspection pipelines when every command and argument passes the projection. Unreviewed arguments stay in the private source.

The Codex capture worker decodes up to eight nested tool calls and retains fingerprints for literal shell requests in JavaScript wrappers using the pinned Tree-sitter JavaScript grammar. Codex shell requests and local T3 command executions can carry the same HMAC of the exact shell text. The workers use a shared private key under `PLOW_COMMAND_MATCH_STATE` or their capture-state directory. Codex retains bounded literal shell inputs with their arguments across programs and directories. Credential-shaped inputs receive a shortened or redacted preview. When one exec wraps multiple commands, previews appear in request order on the same call. The fingerprint stays separate from the reviewed command preview and supplies evidence for Transform to check alongside the source clocks. Capture omits it when the key or a literal request is unavailable.

In a private loopback candidate with a read-only provider log mount, `PLOW_T3_RETAIN_COMMAND=true` carries the command string already present in the Codex provider frame into the local Loki record. The default keeps the existing projection with structured command actions. The opt-in may retain secrets embedded in shell text. Keep the data on the private candidate. Reapplying the collector keeps file positions, so a changed projection does not backfill previously consumed files.

[The syntax decoder](syntax.ts) uses the pinned Tree-sitter Bash grammar. Its preorder node list includes named nodes and grammar tokens. Parent indexes are zero-based with `-1` at the root. Start and exclusive end offsets are UTF-16 code-unit offsets into the original string. Leaf text is copied as observed. A parse error is preserved in `hasError`. If the source text is absent or exceeds the parser's input or node limits, syntax is absent. Syntax describes how Bash grammar parses the observed command. It supplies no evidence about the actual shell, which branches ran, or per-command durations.

## Verify

```sh
npm ci --ignore-scripts
bash extract/enablement/verify.sh
bash platform/enablement/legacy.sh
```

The [Extract verification](enablement/verification.json) starts pinned Alloy and Loki in a dedicated loopback Compose project and uses a synthetic HTTP implementation of the Restate ingress contract. It exercises the CLI, retained replay and duplicate admission keys, live arrivals, malformed rows, missing clocks, native identity, parser errors and pagination. The separate legacy check exercises the existing downstream Grafana entry point. Platform verifies Restate durability and the assembled ETL path.

Collectors publish progress using the [collector status spool contract](alloy/collection-status.md).

The legacy Platform stack assembles the Extract-owned [Alloy service](enablement/deploy/alloy.compose.yaml) and, when enabled, the [GitHub collector service](readers/github/enablement/legacy.compose.yaml).

`readPullRequestMerges` reads a half-open Loki range of merged `github_pr` receipts for cycle time. The collector anchors these receipts at merge time. Extract returns the standard evidence envelopes with a partial flag when its bounded scan could not return the whole range.

`readPullRequestLinks` reads explicit T3 links for the GitHub merge identities before `readPullRequestThreadEvidence` reads run clocks, trigger receipts, and other PR links on those threads. The second read preserves other PR links on the same thread for spend attribution. T3 link receipts retain the provider’s creator or agent source. Backfill refreshes this projection for recently updated threads while retaining existing checkpoints. `readPullRequestUsage` reads token usage for only the Codex session IDs selected by Transform. Thread and usage reads visit recent UTC day slices across key batches before spending the scan budget on older evidence. Restate can ask for narrower batches when the first pass missed a thread start. Each reader reports whether its own scan was partial so missing thread or usage evidence stays visible separately from merge coverage.

`readCodexUsage` and `readCodexActions` project the receipt fields used for spend reconciliation, pricing, and action attribution. Their envelopes retain the original Loki reference, including its line digest and labels, and report when a bounded scan returns partial evidence.
Scheduled spend preparation also reads scoped assistant response markers through `readCodexActions`. The marker carries the collected session, turn, clock and source reference.
