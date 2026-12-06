# Transform

Transform v1 pairs source evidence, publishes canonical execution records, and ranks the three categories with the most measured invocation runtime in the 24 hours ending at the supplied cutoff. The policy and wire types are in [runtime/](runtime/). The existing [analysis CLI](cli/README.md) provides JSON and compiler I/O for both the legacy views and this interface.

## Run or package the policy

The Platform worker runs a native Bend2 executable for ranking and Overview. Build it with `node transform/cli/main.ts --compile-native "$out"` using Node 22.18 or later and Clang 14 or later. Run `"$out/transform" +RTS --threads 2 -RTS` with one JSON request on stdin. The worker sets a two-thread budget per invocation. Overview divides larger groups of independent thread batches across the CPU pool and sorts the combined result before publishing.

The worker image compiles the ranking, overview, PR-cycle and spend dispatch through `--compile-native-worker-source`. Its Thread Details lane uses the separately compiled streaming policy. The standalone `--compile-native` command also includes native trace compatibility. The separate worker entry point keeps the combined compiler graph out of the hosted image build.

The native build pins the MIT-licensed [ezjson package](https://bendlib.github.io/bendlib/pkg/0x597f8af3f77d8983aacfa076df42d235/index.html) by content in the shared compiler bundle. The small [stdin effect](native/stdin.c) reads the inherited descriptor directly because the worker can supply a socket as stdin and the pinned Bend2 File API opens handles by path. Bend2 handles the JSON conversion and policy execution.

The Platform worker uses the compiled `thread-trace.mjs` policy to process one hour of evidence at a time. `node transform/cli/main.ts --thread-trace-stream` accepts newline-delimited JSON with a header containing `windowStartMs`, `cutoffMs` and `observedMs`, followed by hourly `evidence` arrays and their `partial`, `t3Partial` and `ciPartial` flags. An explicit `{"complete":true}` frame ends the stream. Bend2 accumulates coverage and keeps the receipt indexes across hours, then resolves pairing and ownership for a single publication after the stream completes. Build the module with `node transform/cli/main.ts --compile-thread-trace "$out"` and set `PLOW_THREAD_TRACE_MODULE` to its absolute path. To compare ranking and Overview against a compiled native binary, set `PLOW_TRANSFORM_BINARY` to its absolute path and run `bash transform/enablement/verify.sh`.

Each current Extract frame also carries a `diagnostics` array of scan receipts. Bend2 preserves these receipts in order and reports whether all frames supplied them. It independently counts the same conflicting revisions that set the existing Transform partial flag. A revision conflict count describes the publication as a whole. Transform cannot recover the interval of the original evidence from the conflict marker. The Time and Tokens summary keeps its existing contract.

Ranking and thread traces resolve evidence ID conflicts across the window before pairing. The pairing policy groups receipts by source, session, and invocation, then processes large batches of independent invocations with Bend2 parallel calls. It joins the batches in invocation-map order and preserves the original receipt order within each group. Thread traces prepare Codex calls in parallel with T3 and CI evidence, then resolve session ownership and attach spans before publication. The native trace adapter builds typed trace rows as it walks the decoded JSON, retaining only the Codex fields used for pairing, source references, and redacted tool details.

Trace assembly sets the activity classification independently of the command classification. Agent run keeps its enclosing duration, and slices credited directly to it use `model_call` as an estimate that can include harness overhead. Commands use `command_execution`, with a separate command classification when available. Human and notification waits and linked CI use their own activity classifications. The thread waterfall derives agent spans from start and completion clocks and omits request-to-start spans. After assembly, critical-path calculation uses the supplied integer clocks and activity classifications. The earliest and latest span clocks define the observed thread bounds. An active thread contributes through its latest observed clock. A paired Codex call uses the same observed bounds for parent selection. This keeps the call's original operation and clocks visible within the active run when one run contains the whole call. Keep process handle lookup within that run using its start clock. Scheduled requests and agent handoffs use `scheduled_wait` and `agent_handoff_wait`. With partial lifecycle coverage or an unresolved earlier run, a confirmed trigger measures the observed run-end to request interval. Trigger clocks must match the requested run. An upgraded scheduled trigger supersedes a legacy human trigger for the same receipt. At each level, intersect children with their parent and walk backward from the latest-finishing child. Each sibling can contribute the portion before the cursor, even if its end overlaps a later sibling. Equal finish times prefer the earlier start, then the span ID. Zero-duration spans can mark thread bounds but do not advance the walk. Gaps take the parent classification, with `unlabeled` for missing values. The output merges adjacent intervals with equal classifications and carries only the thread key, classification, and time bounds. Recompute the complete path when a new publication arrives.

A T3 check-result message identifies the original PR watch and its resumed run. When its timestamp matches the observed notification trigger, trace assembly attributes the gap from the later of watch registration and the preceding run end to the recorded check result. It does not use the latest job completion as a substitute for the check result. Matching GitHub evidence can nest within the wait when the repository, PR, head and clocks agree. Thread-trace assembly is compiled separately from the Overview policy, which shares the activity index. The critical path uses the resulting hierarchy and counts each interval once. UTC-overlapping GitHub spans outside the verified wait hierarchy remain in the waterfall and are excluded from path attribution.

Thread trace publication pairs Codex requests and responses by session and call ID. It carries the request's optional `toolName` and redacted `toolInput` into the span. Recognized shell inputs and process waits get activity labels. Other named calls retain their tool identity, and historical calls without a name use the generic Codex tool call label. Replayed timing-only records can share a span with enriched requests. A replay can supply a higher numeric `toolInputRevision` for the same Codex request. Missing revisions count as zero. The highest revision with a preview supplies the input, and conflicting inputs at that revision are omitted. Preview revisions do not change the request or response clocks. The trace also consumes the optional safe nested action names to distinguish shell batches, file edits, process polls and mixed calls. A wrapper with a single clock is credited once. Scoped process handles and yielded cells identify an operation when there is a unique producer. Typed parallel launch slots use result position, including completed slots, to keep command identity aligned. Mixed waits retain known candidates and one blocking clock. The path carries the original poll span ID plus a time-operation label so CI and rollout can keep their separately observed phase bounds. The preview limit allows 1,024 command characters plus the `exec_command: ` prefix.

A T3 command may link beneath a Codex request in the same resolved run. A matching private command fingerprint and an execution start inside a single request envelope support a link even when the command completes after the tool responds. Older receipts can link inside a fully enclosing shell envelope when reviewed input agrees or a single identified shell candidate remains. Contradictions and ambiguous candidates leave the command under the agent run. One Codex envelope can parent multiple commands when each has matching evidence. Both source intervals retain their original clocks.

For wrapped Codex calls, retained shell previews take priority over wrapper
summaries. When the request has no preview, a command fingerprint, scoped poll
request, or recognized nested tool names can identify the kind of operation.
The summary names only what the wrapper evidence establishes. It supplies no
extra child clocks, and contradictory previews remain unavailable.

Reviewed shell input can also produce estimated child spans. A simple command uses its recognized category on the measured span. For a compound command, the transformer divides the measured interval evenly across sequential stages and gives every command in a pipeline its stage's interval. Each child identifies the command, its structured classification when recognized, and its allocation method. Unsupported control flow retains the measured command only. Codex compound
previews use the same reviewed plan to publish ordered stages as a separate
display field keyed to the measured call. They take the same preview revision
as the call input. Keeping the stages outside the interval hierarchy preserves
the only observed duration and the exact spend match on the call.
The same selected preview supplies the time ranking's individual command
labels. After critical-path clipping, each credited slice is split evenly
among sequential stages. Commands in one pipeline divide that stage's
credit evenly. As with other estimates, any leftover milliseconds go to
the first stages or commands in source order. The estimate intervals
partition the original credit, preserve the span ID, and carry an
explicit estimate flag. Their boundaries allocate credit for the ranking.
Observed execution clocks still belong to the enclosing call. A poll
with a uniquely linked compound process uses the launch label, with
verified wait targets and phases taking priority. Unsupported shell
structures keep their existing labels.

Each credited interval can carry a separate investigation name. Bend2
publishes that name only when the parsed command or named step identifies
specific work, or an observed wait names an identifiable target. A bare
delay, a compound wait without a known active stage, and generic agent
time retain their original labels and bounds. The PR cohort reader sums
those intervals into attribution coverage and keeps the original spans
available for drill-down.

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

The fixed 24-hour window ends at `cutoffMs`. Include the bounded lookback used to find T3 runs crossing the start boundary. The overview uses `t3_activity_run` and `operation` records from `t3_history`, `github_actions_job` records from `github_history`, and version 2 `t3_thread_observation` and `t3_thread_observation_coverage` records from Extract's live shell inventory. The native Codex observation stream supplies version 2 thread states and poll coverage on the same cutoff. Evidence must have been observed by the cutoff. A replay of the same evidence, in any order, produces the same publication.

- `workShare.ratio` in a version 2 publication is the mean of each measured thread's provider runtime outside observed tools divided by its total measured provider and admission time. The fraction has twelve decimal places. The historical point's timestamp is `cutoffMs`. The ratio is null when `measuredThreadCount` is zero.
- `workShare.buckets` and `operations` use the thread clock partition. Each thread's overlapping spans resolve to one category at a time. Distinct threads add their own time. Provider runtime, commands and other tool activity have separate categories. `executionCount` counts measured intervals after the partition. Independently measured GitHub job queue and execution intervals are clipped to the window and add their job minutes under CI. Version 3 groups these intervals by the collector’s reviewed job name when it is available. Jobs may overlap and CI does not feed the share.
- `measuredMs` adds provider and admission time. `gapMs` measures observed intervals outside runs, including gaps caused by missing clocks. `denominatorMs` adds those two values. These aggregate millisecond totals are null when no intervals are observed. The share uses the per-thread mean independently of these totals.
- `activeThreads` uses the latest version 2 receipt per scoped thread key. A receipt is fresh through 60 seconds after collection. Supported states include starting, running, waiting for approval or input, and waiting on another thread. A stale previously active receipt appears as unknown. Archived and inactive threads stay out of the roster. Settled threads require newer observed activity or an active override.
- `phases` carry observed run and blocking request clocks in UTC, clipped at the window start. Displayed-run clocks apply to an active run when their IDs agree. Conflicting starts and missing endpoints stay unknown. A thread wait can identify a phase with both endpoints unknown.
- A fresh poll marker distinguishes observed coverage with no active threads from missing lifecycle coverage. The latest marker per source and scope contributes its partial flag. Conflicting latest receipts contribute coverage gaps and leave unresolved threads out of the roster.

An idle native observation feeds the thread metadata publication. A running
native observation extends an open Thread Details run through the last clock at
which the App Server witnessed its exact scoped root turn. Retained rollout
receipts establish the actual start and completion. A terminal receipt
supersedes the sampled interval.

Run the compiled CLI integration check in [verification.json](enablement/verification.json) with synthetic evidence.

Activity and waterfall-operation regressions compute basis points with a wide
integer intermediate. The native runtime limits `Nat` to 48 bits, while
multiplying a spend deviation in nanodollars by 10,000 can exceed that limit.
The comparison keeps exact integer rounding and the 50 percent threshold.
Only a final basis-point value above the publication's numeric limit is capped.

## PR cycle time

The `transform-pr-cycle-time-v1` mode takes `windowStartMs`, `cutoffMs`, `evidence` and `partial`. It uses the UTC day containing the cutoff and the preceding 27 UTC days. Merge timestamps use the half-open interval from the window start to the cutoff. Duration is merge time minus open time, including draft and review elapsed time. Use the GitHub repository and PR number as identity. Identical clocks count once. Missing, reversed, or conflicting clocks leave the result partial and contribute no duration. Percentiles use nearest rank, the value at rank ⌈p × n⌉ in ascending order for percentile fraction p and n samples. The report includes UTC-day summaries and UTC-hour summaries nested under each day. Empty buckets emit zero samples and null percentiles. Hour buckets end at the observed cutoff.

Repository health adds explicit T3 PR associations and run and trigger receipts to `evidence`, with `t3WindowStartMs` and `t3Partial`. For each uniquely linked merge, the cycle starts at the earliest observed run start and ends at the confirmed GitHub merge. It subtracts the union of observed intervals from terminal runs to matching human-triggered requests, clipped to those bounds. Other waits stay in elapsed time. A known thread creation before the scan or a first observed start after PR open leaves the start unmeasured.

An explicit Codex PR association can use retained Codex root-turn receipts
for execution evidence. Pair start and terminal events by installation,
session, and turn. Use each event envelope's millisecond clock and check it
against the coarser native clock when available. This preserves the source's
resolution without treating the start of a reported second as an execution
boundary. A failure flag can enrich a prior compatible terminal event at the same clock
while keeping its original receipt identity and measured duration. Conflicting boundaries and
terminal events without a start leave lifecycle coverage partial. A unique
start remains usable for delivery timing when the terminal event is missing
or disputed. Its execution interval stays open for spend coverage. Turn gaps
carry no inferred human-wait duration.

An evidence envelope for a T3 run may also carry `runObservations` with observation and revision clock pairs from repeated copies of that run body. Each pair and the original observation can supply the latest eligible revision or the first dated witness. The latest running clock at the selected revision bounds execution, while the first dated witness can establish that a run was queued before cancellation. Fold these clocks before indexing to avoid rebuilding an identical run row for every observation. Different run bodies retain independent revision and conflict handling.

When the scheduled history read is partial, Bend2 identifies recent uniquely linked PRs still missing a start. Restate rereads up to 64 distinct threads with a narrower selector and reconciles the additional receipts before selecting Codex sessions. The initial coverage flag remains partial because other keys may still have missing evidence.

Per-PR timing splits at the GitHub open clock. Observed human waits are clipped there and removed from both phases. If the open clock is missing or disputed, the combined duration can still be available.

The prepared cycle selects Codex sessions from overlapping observed runs on eligible PR threads. The caller supplies the bounded token receipts and any fork corrections as `usageEvidence`, with `usageWindowStartMs` and `usagePartial`. Spend reconciliation applies an observed fork correction only to the matching parent session, clock and source digest before checking for collisions. Other variants still participate in reconciliation. Both regular receipt envelopes and the compact spend wire format are accepted. Reconciliation counts priced requests only when their session and clock place them in one exact run and in the PR's pre-merge cycle. Shared PR ownership, missing run usage, gaps and unpriced requests leave the PR's cost unmeasured. The reader publishes before-open and after-open subtotals for safely attributed priced receipts, including current-day merges. Open-time receipts belong to the after-open phase. The spend status identifies whether the subtotals are complete. Shared or ambiguous attribution leaves both fields unknown. The published observed total adds the two amounts when both are available. The two averages compare adjacent seven-day merge cohorts ending at UTC midnight. The report shows a direction only with complete evidence and at least five measured PRs in both cohorts.

PR cycle timing uses a unique creator from the available Codex and T3 claims.
Agent and older links without a source remain fallback claims. Conflicting
creator claims remain ambiguous. Other PR links on the selected thread
still constrain spend attribution.

Known Codex turn boundaries can establish a gap without identifying who
started the next turn. If such a gap overlaps a PR cycle, the sample retains
its scoped owner, source clocks, raw elapsed time, and independent spend
evidence. The sample reports `partial-human-wait` and leaves human wait and
adjusted time unavailable. Adjusted-time cohorts count only measured phases.

T3 can attach a Codex session to a run while it is queued. A queued receipt without a start clock contributes no execution interval unless another observation for that run indicates possible execution. A cancellation without a start clock requires a queued receipt for the same run and session observed by the cancellation clock, with no observation indicating possible execution. This prevents a queued request from claiming usage during another run's observed execution. Uncorroborated cancellations, contested activity, and overlapping execution retain their uncertainty. This rule applies to spend attribution. Timing and human waits use the reconciled lifecycle directly.

For a run with a known start and session that T3 still observes as running, priced receipts before that observation can contribute to the observed execution prefix. The observation bounds the known interval without supplying an end clock. A PR spend window entirely inside that prefix can reconcile exactly. A window that extends past the observation stays partial, and a competing run still prevents a unique match. When partial lifecycle evidence leaves a PR phase without any observed execution interval, Bend2 identifies its thread for a bounded reread before the worker requests Codex usage.

A known execution interval with no priced request can contribute zero spend when a native charge and its prior receipt bound the whole interval. The legacy and native ledgers must reconcile the positive successor charge exactly. A missing, conflicting, or narrower witness leaves spend coverage partial.

The Plant gauges use merge count per repository. The 10 newest merges form the recent cohort. Bend2 prepares comparisons against the preceding 50, 100, 500, and all available merges in the publication. Bend2 assigns separate pricing targets whose half-open windows end at merge and start at the later of the observed thread start and preceding merge. If adjacent PRs overlap or a required clock is missing, the shared spend window is unavailable. The sequential estimate can include post-merge work for the preceding PR, and no branch handoff is inferred from free-form commands. The independent targets preserve the existing stricter per-PR spend estimate.

The spend heatmap can use those same pricing targets when a thread has at
least two retained merges and exact attribution is ambiguous. Both phases
must have an estimate. The publication labels partial and complete sequential
estimates and keeps them separate from exact PR-cycle evidence.

Plant adds the before-open and after-open amounts for each PR, separately for
time and estimated spend. A PR contributes to a metric's mean when both of
its phases are known. Time and spend can use different subsets of PRs.
Pairing phases on the PR keeps one phase's missing values from skewing a
comparison of totals.

Each metric scores the prior cohort mean divided by the sum of the prior and
recent means. Two observed zero means yield 50%. The metric scores and their
equal-weight average are rounded half up to whole basis points. Plant is
unavailable if either metric has no paired PR totals in either cohort.
Time excludes observed human waits. Spend can include provisional subtotals
when both phases have observed priced receipts.

The four independent phase scores and their sample counts remain available
for diagnosis. Data quality counts available phase measurements against four
slots per PR. Numeric baselines include slots for absent PRs in short cohorts.
All uses the number of preceding published merges. Bend2 prepares each
supported baseline for Grafana to select.

### Explicit PR targets

The Codex collector preserves explicit PR targets on supported literal tool calls. Pairing keeps the newest compatible preview and the original request and result clocks. A wrapper with a PR call and other work still classifies as a mixed tool batch. The wrapper has one observed interval and one linked provider receipt when available. Its targets do not establish ownership for activity between calls or satisfy complete PR coverage.

### Process wait targets

An exact native GitHub Actions observer ties a measured Codex poll to its
repository, workflow run, attempt and head. In a Codex-only trace, the matching
job can own the portion of the critical path inside that poll. A known observer
without a measured job preserves the observed CI wait. A different attempt
supplies no job for that poll.

Codex receipts can carry scoped process and cell handles. The CLI syntax decoder extracts literal handles, validated process-return headers and the success receipt from the bounded GitHub Actions observer. The supported post-merge command shape also supplies its declared repository and head without retaining the raw shell script. Older receipts and harnesses without a comparable handle chain continue to use their observed tool and timing evidence.

Bend2 requires one compatible producer before each consumer. When the wait belongs to a measured agent run, producers from before that run are outside the search window. Codex can reuse a cell ID between runs in the same rollout. The display group spans the first and last linked poll and retains each poll's own clock and evidence. A success receipt with the same repository and head supplies the CI attempt link and the observed transition to the rollout and Viewer verification phase. A missing or disputed transition leaves that wait with process attribution. The critical path consumes the original blocking intervals with the observed phase boundary applied. The parent and phase envelopes are for display. Gaps retain their previous attribution.

The post-merge observation can supply the missing association for an otherwise unlinked GitHub attempt. The trace uses the exact repository, run, attempt and landed SHA. If attempt execution clocks are unavailable, measured jobs and their steps still appear beneath Main CI. These contextual source spans preserve their own clocks. The critical path continues to credit the observed waits.

A literal observer launch can also declare the full attempt identity up front. This keeps the association when the observer redirects its output or the attempt fails. A parallel poll and its yielded cell use that identity if every process has one compatible producer in the same agent run and exactly one producer declares a CI target. The original poll links the attempt, and collected jobs and steps appear under the wait group. The launch proves which attempt was requested. The mixed poll remains process wait time with its measured request and response clocks. A measured Codex cell wait also retains its process wait classification when its handle or target is unresolved. Named operation credit still requires an identifiable target.

## Repeated file reads

The thread trace publication infers file reads from paired Codex calls with a unique enclosing run. It accepts a single simple literal `cat`, `head`, `tail`, or numeric `sed -n …p` command with one path, either directly or in a single recognized shell wrapper. Paths are literal strings scoped to the run because the retained preview does not consistently identify its working directory. Counts represent observed call envelopes and do not require a successful command result. Replay, compound commands, dynamic paths, searches and unavailable previews add no reads. Bend2 emits repeated paths with the latest matching call clocks.

The repository revisit report builds on the same per-run read counts. It is prepared by the streaming thread-trace policy used by Platform. The native trace entry point continues to emit per-thread file reads. Both entry points share the trace evidence preparation module. The native compiler need only load the shared trace code and its serializer. It also recognizes a literal `nl -ba FILE | sed -n RANGEp` line-inspection pipeline. Based on attached GitHub Actions attempts, Bend2 retains threads with a failed attempt and a unique repository. It groups contained relative paths by repository and counts contributing threads, contributing runs, and inferred calls beyond the first in a run. At least two independent threads must revisit a path. Each row keeps the exact clocks of its latest example. An attempt associates the thread with a repository and does not establish a working directory for its commands.

### GitHub Actions command credit

The GitHub collector supplies redacted Bash previews with exact step ownership.
The trace pass reparses those previews with the Codex shell planner and applies
the same allocator to the exclusively credited interval. Successful steps can
contribute individual commands, and each estimate retains the original step
span. Failed steps preserve their measured step credit because the log header
alone does not prove which commands ran. Unsupported scripts and action bodies
without runner command evidence remain at step granularity. When Extract
supplies a resolved GitHub wrapper, the ranking uses its repository and
root-relative invocation, including the reviewed mode. The ranking credits the
observed step interval to that invocation. The original trace span remains the
evidence for the time, including setup inside that step.

Command receipts for prepared verification actions carry measured child clocks
and outcomes. The waterfall retains both children when proofs run concurrently.
The critical path uses their measured bounds and credits elapsed overlap once,
leaving setup or other uncovered time on the wrapper step. Compatible sparse
replays preserve measured child detail.

Each Plant comparison carries a phase trend for the four Stat tiles. A point
uses the paired inputs from a rolling window of ten consecutive merges wholly
within the latest ten and the selected preceding PRs. The trend is computed
once per repository and sliced for each published selection. The phase amounts use the same
estimated spend and adjusted-time evidence that feeds the score.
