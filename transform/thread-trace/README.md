# Thread trace timing gaps

Codex-only threads use the same scoped session key in PR ownership and
trace publication. The hourly reader keeps source-native turn and PR
receipts alongside Codex tool calls. The streaming Transform accumulates
turn boundaries across batches and reconciles them before attaching calls.
Completed run spans retain the start receipt's evidence ID, use the original
start and terminal clocks, and can supply the same exact session-and-run
binding used for attributed spend. A native creator receipt can also attach
GitHub attempts through the recorded repository and PR number.
During coexistence, a session already bound to a retained T3 run keeps its
historical thread and run identity. Suppressing that session's duplicate
Codex run spans and PR claims preserves tool ownership and avoids counting
the same execution or GitHub attempt under two thread keys.

GitHub workflow attempts can have a terminal outcome without an exact completion clock. The last job's completion is a lower bound and GitHub's update clock is mutable. Neither supplies the attempt's execution end. Skipped jobs have no worker execution interval. GitHub can also carry a completed job forward into a retry. The exact-attempt reader marks jobs whose execution ended before that retry began, so their original outcome remains available without creating a retry timing gap. The collector revisits retry job receipts in the recent trace window through its existing bounded scan. Thread Details leaves these spans unmeasured, and their expected absence does not count as a timing gap for Plow or Plant.

Gap origins use the same order as the published clock windows. A GitHub gap carries the source repository and head separately from local run and operation gaps. The reader can check a later GitHub gap against the PR’s landed commit. The overflow sentinel carries unknown origin and unbounded clocks.

An explicitly observed running prefix appears in the detailed critical path up to the retained observation. Its gap starts there and keeps an open end. The global time summary still excludes provisional running intervals. Spend bindings expose that same distinction between the last confirmed execution clock and the possible remainder of an open run.

The trace can read a newer running revision while starting a publication just
after its scheduled cutoff. The detailed trace can show the run through the
cutoff. Spend requires a running observation made by that cutoff, so the trace
also resolves the earlier run revisions independently. A later compatible
observation preserves the latest admissible prefix for the same run, session
and start clocks. Missing or conflicting cutoff evidence leaves the spend
prefix unknown.

The execution filter and spend binding builder accumulate retained T3 runs in reverse and restore their original order once. This keeps their compiled JavaScript stack bounded when a retained window contains many runs, while preserving the order passed into trace assembly.

Missing clocks on other job records, reversed measured clocks, and incomplete agent runs still contribute timing gaps. A PR watch uses its own observed clocks to measure agent blocking. The attempt and job spans give context for that wait when their clocks are available.

The trace publishes a possible time window for each gap alongside the diagnostic
reason counts. A known start or end bounds the side it measures. Zero denotes an
open endpoint. Conflicting or reversed clocks leave both sides open. The
decision policy can exclude a gap whose bounds place it outside the decision
window. After 64 gaps on one thread the producer publishes one open window in
their place so large histories retain a bounded payload and abstain
conservatively.

## CI work during waits

A PR-watch result binds work by repository, PR and head, with an observed
attempt inside or completing within that wait. Direct CI wait slices retain
the exact run, attempt and head from the observer receipt. The interval
partition descends through eligible jobs and steps, keeping overlapping
siblings exclusive. It uses observed clocks and a deterministic order, since
GitHub job receipts do not provide the workflow dependency graph.

Command estimates use the same allocator as other shell spans. They retain
the step's span ID. Queue and uncovered wait intervals remain in the
coverage denominator. The waterfall retains the original agent wait.

The wait-credit pass accumulates intervals in clock order without retaining
one stack frame per interval. A single thread can contain thousands of
intervals. Adjacent slices are coalesced before allocating command estimates.

For a PR-watch match whose attempt started before registration, an observed
job completion for the same repository, run, attempt and head may establish
overlap. The completion is a binding witness only. Credit still comes from
measured job and step intervals clipped to the wait.

## Command spend attribution

Trace preparation emits price-independent command shares for identified Codex
calls. It uses the same stage and pipeline allocator as time on a partition
of one billion parts. The shares describe the parsed command structure, so
a short, overlapping or clipped interval still has a complete allocation.
Exact receipt matching and pricing remain at request level.

PostgreSQL joins the independent trace and usage snapshots at read time.
It applies each part by subtracting the rounded-down amounts at adjacent
boundaries. This preserves the original whole nanodollar amount on each
receipt. Older trace snapshots use the original span operation until the
next native trace publication. CI job clocks remain timing evidence.
