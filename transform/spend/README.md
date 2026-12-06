# Codex spend preparation

The native Transform executable accepts `transform-spend-v1` with
`windowStartMs`, `cutoffMs`, `partial`, and the evidence envelopes from
Extract. The reporting window includes its start and excludes its cutoff.
Pass earlier observations of the same session when available so the first
in-window observation can be reconciled. The result retains source locators,
pricing revision, sample status, and a count of unresolved receipts.

The scheduled worker uses `transform-spend-v2` to reduce the size of the
native input. Each row packs the source reference and projected record
fields in positional arrays. Bend2 restores the evidence fields and
uses the same reconciliation as the object input. Both formats preserve
the available source hour, exact timestamp and digest.

An equal cumulative total and equal last-request counters indicate a repeat.
A positive cumulative jump larger than the last-request total counts the
reported request and marks a gap. Conflicts and decreases yield no estimate.
A fork needs a preceding cumulative observation before an estimate can be
assigned to the child. No cumulative total is summed as request usage.

Codex sometimes records a paid compaction in its native response ledger and
leaves the legacy cumulative counter unchanged. The collector retains that
charge only when the compaction checkpoint names the same native response
and both ledgers reconcile their surrounding ordinary requests. Bend2 removes
the exact zero-breakdown legacy reset by session, clock and source digest.
It prices the compaction separately and keeps the legacy baseline for the next
ordinary request. Unsupported or incomplete pairs leave the original evidence
as it was. Pi already retains native compaction counters in its import. The
Claude Code and Antigravity adapters do not expose Codex's paired ledgers.

Codex tool requests between reconciled usage receipts supply purpose
evidence. The scheduled input includes bounded command heads and known
tool operations, including literal calls inside a functions.exec wrapper.
Arguments and tool results do not vote. Repeated usage receipts do not
close another request or add a vote. An explicit tool-result wait, an
empty process-output poll, or an observed blocking CI watch supplies
Wait evidence. Registering a PR watch or writing redacted process input
leaves purpose unknown. Each paid poll remains a distinct request.
The classifier uses the strict majority of recognized operations within
a request, with Mixed for recognized evidence lacking a majority.

The `codex-scoped-five-minute-v2` attribution revision groups reconciled
requests by scoped Codex session and the UTC five-minute bucket containing
their usage receipt clock. Each request contributes one vote, including an
unpriced request with sufficient evidence. Cumulative gaps and requests
without classifiable evidence contribute to the denominator only. A window
with fewer than one third classifiable requests is Unattributed. Otherwise
a label needs more than half of the classifiable votes and a window without
a winner is Mixed. If Wait and one identifiable non-Wait intent each hold exactly half of the classifiable votes, the window uses the non-Wait intent. All priced requests in the bucket contribute to its
winning label. Investigation types count together for the parent vote. A majority
of the Investigate votes can refine the window label to code and repository
inspection, GitHub and CI inspection, runtime and logs, or web and visual
research. A window with no dominant investigation type retains Investigate.
Literal in-place sed flags supply Implement evidence while read-only sed
supplies code inspection. The rolling 24-hour publication clips its first and last
buckets to the included receipts. The last cumulative point uses the
exact publication cutoff. Hourly and daily points use each receipt's
original UTC clock.

Exact receipt evidence uses the original request interval and explicit
turn checks. A window label cannot supply an invocation ID, action locator
or CI match. When Codex republishes a command preview with a higher revision
for the same session, invocation, turn, tool and clocks, the spend worker
uses the newer preview and its original source locator. Identical-revision
preview disagreements and contradictory action clocks, tool names, call IDs
or explicit turns count toward unresolved coverage and withhold action
evidence from the affected request. The receipt and anomaly views
retain request-level evidence, while activity tiles and the Implement
share use the new window policy.

A same-turn assistant response between consecutive usage receipts supplies
request-level model evidence when the action scan is complete, the cumulative
delta reconciles and no tool request occurs in the interval. Its original
locator is published as `sourceResponse`. The response supplies no purpose vote.
The locator identifies the source event for later verification against an
independently observed run.

When no tool or assistant response can be linked, a matching native provider
receipt can establish a model request. The session, legacy clock and exact
legacy receipt digest must match. A native response identity can witness
only one legacy charge, and conflicting witnesses leave the request
unassigned. The witnessed request keeps its original price and contributes
no purpose vote. It has a provider receipt locator even when Codex has no
visible assistant response for the request.

A witnessed preceding legacy receipt can establish the first request's
baseline when the spend scan starts after that receipt. Transform verifies
that the baseline and the current reported request add to the current
cumulative total. The witness retains the preceding clock and digest.
An earlier receipt read by the spend worker takes precedence.

Operation spend uses the trace publication's scoped T3 run bindings to
place a model response, a model request, or context compaction. Both the
response or provider clock and the usage receipt must fit one complete run
or a uniquely bound run's observed prefix. An overlapping binding for the same session, a
usage gap, a competing receipt, or partial source coverage leaves the
amount unmatched. An accepted allocation uses the usage clock for PR
reconciliation and preserves the response clock and locator for drill-down.
For a context compaction both clocks come from the same native charge receipt.

For a matched provider receipt, the native charge can occur before a tool
returns and the legacy counter is logged. When both clocks fit a uniquely
observed run, PR spend uses the native clock and retains the original
price and legacy receipt identity. The same proof selects the attributed
operation receipts. Overlapping runs, ambiguous proof, and clocks outside
the observed run leave the original legacy attribution in place.

Daily reported tokens sum the last-request totals of reconciled usage
receipts, including requests that could not be priced. Provider share uses
the number of those requests by observed model provider divided by all of
those requests in the same window. Receipts without a provider count toward
the Unknown slice. Replays and unresolved usage contribute to neither
measure. Empty evidence publishes no provider slices. The present input
coverage is retained Codex usage.

The scheduled spend report also accepts terminal GitHub Actions attempt
evidence. A recovered run has an observed failure followed by a higher
successful attempt with the same repository, workflow, run and commit.
Repeated records count once. Conflicting outcomes and attempts without
completion clocks are excluded and reported in CI coverage. The report orders workflows with at least two
observed recoveries by their number of recovered runs and supplies an
example failure. This analysis has independent coverage from model pricing.

The worker can also report the observed estimated cost of direct GitHub run
lookups during verified recoveries. A request needs one exact action in an
explicit turn. A direct shell command must identify GitHub.com and the
repository and run with literal arguments. The action clock must be strictly
between a failure and success in one unambiguous recovery. An explicit attempt
must belong to that recovery. Wrapper previews, missing clocks and conflicting
attempt evidence cannot provide the link.

The optional investigation summary reports exact-action and known-target
request counts, matched runs and requests, priced subsets, and separate source
and parser coverage. It publishes estimated cost by repository and workflow
when at least one linked request has a price. It reports null cost when prices
are unavailable. The observed cost measures associated requests. Savings from
avoiding the investigation require separate evidence.

The pricing revision records Standard text API equivalent estimates for
[GPT-6.2 Sol](https://developers.openai.com/api/docs/models/gpt-6.2-sol)
and [GPT-6.2 Astra](https://developers.openai.com/api/docs/models/gpt-6.2-astra).
Above 272,000 input tokens, the full request uses twice the input and cache-read
rates and 1.5 times the output rate. The estimator accepts up to the published
922,000 input-token limit.
Amounts are integer billionths of a US dollar. Cache reads receive their
own rate and are deducted from ordinary input. Reasoning already included
in the output count is charged once. Unsupported cache writes, contexts,
counter shapes, and prices have an explicit unpriced status. The API
equivalent is independent of subscription charges and realized provider
billing.

Claude Code message and result receipts can overlap. Pi can report usage in
assistant messages, compaction, and tool results. Antigravity can repeat step
updates and populate a result summary without a source clock. These shapes
need their own request identities and counter semantics before inclusion in
a spend total. The Codex reconciliation input consumes Codex
`token_count` receipts.

## Activity comparisons

The 24-hour reports compare the highest eligible observation in the last
hour with the mean of observations in the preceding 23 hours. A group
needs five prior samples, a positive baseline and an increase of at least
50 percent. Comparisons are scoped to a common metric, category and fine
activity. The spend observation needs a priced request with a single
supported action class. The time observation needs an exact observed
command or wait receipt. Derived command estimates and ambiguous receipt
revisions stay out of the comparison. A report with incomplete relevant
coverage publishes no ranking. The source locator points to the specific
observed outlier and the comparison policy is versioned.

Anomaly reports include the number of groups with recent observations and
the number eligible for comparison. Zero recent activity, insufficient
prior history, incomplete collection, a completed comparison with no
outliers, and ranked outliers have distinct statuses. Source scan gaps
also have a separate flag from unresolved receipt identity.
