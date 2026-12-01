# Codex spend preparation

The native Transform executable accepts `transform-spend-v1` with
`windowStartMs`, `cutoffMs`, `partial`, and the evidence envelopes from
Extract. The reporting window includes its start and excludes its cutoff.
Pass earlier observations of the same session when available so the first
in-window observation can be reconciled. The result retains source locators,
pricing revision, sample status, and a count of unresolved receipts.

An equal cumulative total and equal last-request counters indicate a repeat.
A positive cumulative jump larger than the last-request total counts the
reported request and marks a gap. Conflicts and decreases yield no estimate.
A fork needs a preceding cumulative observation before an estimate can be
assigned to the child. No cumulative total is summed as request usage.

The pricing revision records a Standard short-context text API equivalent
estimate based on [OpenAI's published rates](https://developers.openai.com/api/docs/pricing).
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
