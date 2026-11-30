# Transform

Transform v1 pairs source evidence, publishes canonical execution records, and ranks the three categories with the most measured invocation runtime in the 24 hours ending at the supplied cutoff. The policy and wire types are in [runtime/](runtime/). The existing [analysis CLI](cli/README.md) provides JSON and compiler I/O for both the legacy views and this interface.

## Run or package the policy

The Platform worker runs a native Bend2 executable for ranking and Overview. Build it with `node transform/cli/main.ts --compile-native "$out"` using Node 22.18 or later and Clang 14 or later. Run `"$out/transform" +RTS --threads 2 -RTS` with one JSON request on stdin. The worker sets a two-thread budget per invocation. Overview divides larger groups of independent thread batches across the CPU pool and sorts the combined result before publishing.

The native build pins the MIT-licensed [ezjson package](https://bendlib.github.io/bendlib/pkg/0x597f8af3f77d8983aacfa076df42d235/index.html) by content in the shared compiler bundle. The small [stdin effect](native/stdin.c) reads the inherited descriptor directly because the worker can supply a socket as stdin and the pinned Bend2 File API opens handles by path. Bend2 handles the JSON conversion and policy execution.

The Platform worker uses the compiled `thread-trace.mjs` policy to process one hour of evidence at a time. `node transform/cli/main.ts --thread-trace-stream` accepts newline-delimited JSON with a header containing `windowStartMs`, `cutoffMs` and `observedMs`, followed by hourly `evidence` arrays and their `partial`, `t3Partial` and `ciPartial` flags. An explicit `{"complete":true}` frame ends the stream. Bend2 accumulates coverage and keeps the receipt indexes across hours, then resolves pairing and ownership for a single publication after the stream completes. Build the module with `node transform/cli/main.ts --compile-thread-trace "$out"` and set `PLOW_THREAD_TRACE_MODULE` to its absolute path. To compare ranking and Overview against a compiled native binary, set `PLOW_TRANSFORM_BINARY` to its absolute path and run `bash transform/enablement/verify.sh`.

Ranking and thread traces resolve evidence ID conflicts across the window before pairing. The pairing policy groups receipts by source, session, and invocation, then processes large batches of independent invocations with Bend2 parallel calls. It joins the batches in invocation-map order and preserves the original receipt order within each group. Thread traces prepare Codex calls in parallel with T3 and CI evidence, then resolve session ownership and attach spans before publication. The native trace adapter builds typed trace rows as it walks the decoded JSON, retaining only the Codex fields used for pairing, source references, and redacted tool details.

Trace assembly sets the activity classification independently of the command classification. Agent run keeps its enclosing duration, and slices credited directly to it use `model_call` as an estimate that can include harness overhead. Commands use `command_execution`, with a separate command classification when available. Human and notification waits, admission, and linked CI use their own activity classifications. After assembly, critical-path calculation uses the supplied integer clocks and activity classifications. The earliest and latest span clocks define the observed thread bounds. An active thread contributes through its latest observed clock. At each level, intersect children with their parent and walk backward from the latest-finishing child, accepting siblings whose end is at or before the cursor. Equal finish times prefer the earlier start, then the span ID. Zero-duration spans can mark thread bounds but do not advance the walk. Gaps take the parent classification, with `unlabeled` for missing values. The output merges adjacent intervals with equal classifications and carries only the thread key, classification, and time bounds. Recompute the complete path when a new publication arrives.

Thread trace publication pairs Codex requests and responses by session and call ID. It carries the request's optional `toolName` and redacted `toolInput` into the span. Recognized shell inputs and process waits get activity labels. Other named calls retain their tool identity, and historical calls without a name use the generic Codex tool call label. Replayed timing-only records can share a span with enriched requests. A replay can supply a higher numeric `toolInputRevision` for the same Codex request. Missing revisions count as zero. The highest revision with a preview supplies the input, and conflicting inputs at that revision are omitted. Preview revisions do not change the request or response clocks. The preview limit allows 1,024 command characters plus the `exec_command: ` prefix.

A T3 command may link beneath a Codex request in the same resolved run. A matching private command fingerprint and an execution start inside a single request envelope support a link even when the command completes after the tool responds. Older receipts can link inside a fully enclosing shell envelope when reviewed input agrees or a single identified shell candidate remains. Contradictions and ambiguous candidates leave the command under the agent run. One Codex envelope can parent multiple commands when each has matching evidence. Both source intervals retain their original clocks.

Reviewed shell input can also produce estimated child spans. A simple command uses its recognized category on the measured span. For a compound command, the transformer divides the measured interval evenly across sequential stages and gives every command in a pipeline its stage's interval. Each child identifies the command, its structured classification when recognized, and its allocation method. Unsupported control flow retains the measured command only.

Use Node 22.18 or newer. From the checkout, run `node transform/cli/main.ts` with one request on stdin. Build the reusable artifact with `node transform/cli/main.ts --compile-transform "$out"`, where `$out` is an existing private build directory. A packaged caller sets `PLOW_TRANSFORM_MODULE="$out/transform-v1.mjs"` and runs the same CLI. The packaged invocation needs Node, the CLI file and the compiled module. The compiler and pinned Base library are build dependencies. No network service is needed at runtime.

A minimal request looks like this:

```json
{
  "mode": "transform-v1",
  "cutoffMs": 1700000000200,
  "partial": false,
  "evidence": [
    {"source":"fixture","eventId":"a","sessionId":"s","invocationId":"i","threadId":"t","kind":"start","atMs":1700000000000,"syntax":{"group":"single","commands":[{"program":"cargo","args":["build"]}]}},
    {"source":"fixture","eventId":"b","sessionId":"s","invocationId":"i","threadId":"t","kind":"end","atMs":1700000000150},
    {"kind":"activity","threadId":"other-thread","atMs":1700000000160}
  ]
}
```

The cutoff and clocks use nonnegative integer UTC milliseconds up to the pinned Bend2 runtime limit of 2⁴⁸−1. The cutoff must leave room for a full 24-hour window. A missing clock is null or omitted. An `observedMs` on an endpoint can establish window visibility if its source clock is missing. An end event can carry a trusted `durationMs` from a receipt bound to that specific invocation. An activity point establishes that a thread was observed in the window. An activity row with a session ID also asserts a thread binding for Codex envelopes. Callers supply stable source, event, session, invocation and thread identifiers in a single consistent identity namespace.

The CLI also accepts Extract's retained evidence envelopes in the same array. A version 1 locator provides `reference.labels.plow_source`, optional `plow_hour`, `reference.timestampNs` and `reference.lineSha256`. `record` is the decoded source object and `syntax` can contain Extract's Bash node facts. The policy reads these source records:

| Source | Facts used |
| --- | --- |
| `t3_file_actions` | Provider `item/started` and `item/completed` for a command execution. The invocation key uses the native item ID, with the provider thread and turn as its session scope. Only `item.startedAtMs` and `item.completedAtMs` provide endpoint clocks. The fallback observation clock can place an incomplete receipt in the window. |
| `codex_history` | Session and call IDs pair `function_call` with `function_call_output`. The elapsed clock describes the tool envelope. These rows contribute execution and coverage evidence. |
| `claude_code_history` | Pairs tool-use and tool-result receipts by scoped session and call ID. Uses source clocks when present for a tool envelope. |
| `pi_history` | Pairs tool calls and results by scoped session and call ID. Session-entry clocks describe the recorded tool envelope. Nested message clocks and parent entry IDs remain in the receipts. Conflicting endpoint clocks keep duration unknown. |
| `antigravity_history` | Groups tool updates by scoped conversation and step index. A DONE update can provide an elapsed step duration, rounded to milliseconds. Unknown source endpoints remain null, and observation time only establishes visibility. |
| `t3`, `t3_history` | Run receipts supply observed thread activity and session bindings. A session claimed by different threads leaves a Codex envelope unattributed. |
| `github_history` | `github_actions_step` supplies observed CI step clocks and allowlisted shell facts. Step durations are retained separately from measured agent invocation rankings. |
| Usage and other non-tool receipts from supported harnesses | These remain readable by source and are excluded from runtime calculations. |

Provider command and Codex envelope receipts use a unique native-session-to-T3-thread binding when present. A provider receipt with no matching run binding retains its native thread ID. Conflicting bindings leave the receipt unattributed. Pass `partial: true` when the evidence read was incomplete. Submit revised evidence for the same cutoff as a distinct publication revision. The policy observes no wall clock of its own.

## Result

The result supplies `version: 1`, `windowStartMs`, `cutoffMs`, `executions`, `rankings`, `estimatedRankings` and `coverage`. The stable execution key is the tuple `(source, sessionId, invocationId)`. The result includes nullable `threadId`, `startMs`, `endMs`, `durationMs`, `windowRuntimeMs`, `clockKind` and `category`, alongside `timingStatus`, `classificationStatus` and paired source `receipts`. A locator retains its stream source, optional hour, nanosecond timestamp text and line digest. Generic normalized inputs expose their event IDs.

The ranking window is open at its start and closed at its cutoff. Paired durations are clipped to the window. A trusted elapsed-only receipt retains its full duration and any missing absolute endpoints. An authoritative end clock places up to that duration in the window. An observation clock alone can show the receipt in coverage while leaving its window runtime null. Missing, contradictory and reversed clocks leave duration null unless an independently trusted elapsed receipt supplies it. An event ID reused for conflicting invocations or clocks invalidates the affected timing. Concurrent distinct executions add their individual times. Tool envelopes and reported elapsed steps stay separately identified and do not contribute to the invocation ranking.

The ordered `rankings` rows carry `rank`, `category`, `runtimeMs`, `executionCount` and `affectedThreadCount`. Ties use the category name. An affected thread counts once for the category. `coverage.activeThreadCount` is the denominator for every category and includes independently observed activity with no invocation. Coverage also lists the execution, measured, unknown-timing, unclassified, unattributed, invalid-evidence and unplaced-evidence counts. `coverage.partial` records an incomplete read or evidence with invalid identity or no window clock.

A single literal shell command can use the carried-forward command categories for Rust build and test, Git push and inspection, JavaScript tests and other known commands. Existing provider `commandActions` can classify file inspection when the retained actions all support that category. Compound or unrecognized syntax keeps its whole-invocation clock, with category `Compound shell invocation` or null as applicable.

Each execution supplies `estimates` and an optional `estimateMethod`. A normalized syntax plan supplies `group` and an ordered `commands` array. Each command supplies `program`, `args` and `executed: true` when receipt evidence confirms that occurrence. A `sequential` plan with at least two commands, all confirmed, gets an even split, with remainder milliseconds assigned in occurrence order. A `parallel` plan gives each confirmed occurrence the group duration. Each estimate carries both total and window milliseconds. The separate `estimatedRankings` applies the same top-three rule to estimated child durations. Raw syntax alone supplies neither occurrence confirmation nor child timing. Use independently timed child receipts as separate normalized invocations when their identity and timing are established.

## Prepared Overview

Send `{mode:"transform-overview-v1", cutoffMs, partial, evidence}` to the same CLI. Build `overview-v1.mjs` with `node transform/cli/main.ts --compile-overview "$out"` and set `PLOW_OVERVIEW_MODULE="$out/overview-v1.mjs"` in a packaged process. The overview and ranking have independent artifacts and publication keys. The CLI forwards compiled results to stdout and serializes Bend2 decimals as JSON numbers.

The fixed 24-hour window ends at `cutoffMs`. Include the bounded lookback used to find T3 runs crossing the start boundary. The overview uses `t3_activity_run` and `operation` records from `t3_history`, `github_actions_job` records from `github_history`, and version 2 `t3_thread_observation` and `t3_thread_observation_coverage` records from Extract's live shell inventory. Evidence must have been observed by the cutoff. A replay of the same evidence, in any order, produces the same publication.

- `workShare.ratio` in a version 2 publication is the mean of each measured thread's provider runtime outside observed tools divided by its total measured provider and admission time. The fraction has twelve decimal places. The historical point's timestamp is `cutoffMs`. The ratio is null when `measuredThreadCount` is zero.
- `workShare.buckets` and `operations` use the thread clock partition. Each thread's overlapping spans resolve to one category at a time. Distinct threads add their own time. Provider runtime, commands and other tool activity have separate categories. `executionCount` counts measured intervals after the partition. Independently measured GitHub job queue and execution intervals are clipped to the window and add their job minutes under CI. Version 3 groups these intervals by the collector’s reviewed job name when it is available. Jobs may overlap and CI does not feed the share.
- `measuredMs` adds provider and admission time. `gapMs` measures observed intervals outside runs, including gaps caused by missing clocks. `denominatorMs` adds those two values. These aggregate millisecond totals are null when no intervals are observed. The share uses the per-thread mean independently of these totals.
- `activeThreads` uses the latest version 2 receipt per scoped thread key. A receipt is fresh through 60 seconds after collection. Supported states include starting, running, waiting for approval or input, and waiting on another thread. A stale previously active receipt appears as unknown. Archived and inactive threads stay out of the roster. Settled threads require newer observed activity or an active override.
- `phases` carry observed run and blocking request clocks in UTC, clipped at the window start. Displayed-run clocks apply to an active run when their IDs agree. Conflicting starts and missing endpoints stay unknown. A thread wait can identify a phase with both endpoints unknown.
- A fresh poll marker distinguishes observed coverage with no active threads from missing lifecycle coverage. The latest marker per scope contributes its partial flag. Conflicting latest receipts contribute coverage gaps and leave unresolved threads out of the roster.

Run the compiled CLI integration check in [verification.json](enablement/verification.json) with synthetic evidence.

## PR cycle time

The `transform-pr-cycle-time-v1` mode takes `windowStartMs`, `cutoffMs`, `evidence` and `partial`. It uses the UTC day containing the cutoff and the preceding 27 UTC days. Merge timestamps use the half-open interval from the window start to the cutoff. Duration is merge time minus open time, including draft and review elapsed time. Use the GitHub repository and PR number as identity. Identical clocks count once. Missing, reversed, or conflicting clocks leave the result partial and contribute no duration. Percentiles use nearest rank, the value at rank ⌈p × n⌉ in ascending order for percentile fraction p and n samples. An empty day emits zero samples and null percentiles.
