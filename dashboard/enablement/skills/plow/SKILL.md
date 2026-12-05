---
name: plow
description: Decide whether to improve coding-agent delivery or ship product work using Plow's current Plow or Plant readout. When the choice is Plow, rank the top time, estimated API spend, and remaining overall opportunities on the Plow dashboard and delegate investigation and implementation.
---

# Plow

## Check the current decision

Use the authenticated Plow Grafana Viewer MCP tool `grafana_api_request`. Start with the repository or workflow and time window the user supplied. Otherwise use the current project when it can be identified and select recent representative completed sessions for work the user expects to repeat. Use the exact scoped thread keys from Thread Details or the live `plow-time-tokens` dashboard's **Thread activity** and **Threads** saved targets. Include quiet sessions when representative.

Read **Plow health** (`plow-health`) for the current thread trace window and source cutoff. Select two to four distinct threads and a UTC interval of at most 48 hours inside that publication. The interval must contain the selected runs in full. An in-progress or clipped run can invalidate the cohort.

If the Viewer responds with HTTP 401, report an unavailable decision and follow
the returned credential recovery guidance. Reconnect once to load the
configured token before asking the operator to check it. HTTP 403 requires the
operator to check Viewer access. Both statuses prevent reading the evidence.

Call `GET /api/plow/session-decision?thread=KEY1&thread=KEY2&from=START_MS&to=END_MS` with repeated, URL-encoded `thread` values and Unix millisecond bounds. Add `repository=OWNER%2FREPO` when the decision should require that GitHub repository linkage. Use the readout's `choice` as the Plow or Plant score. Keep the requested, observed and usable session counts, window, cutoff, coverage and decisive receipts with it.

- **Plant** means report the decision and the next product-work action from the readout. End the Plow workflow there.
- **Abstain** means follow the named evidence gap. Recover the original scope with a covered window or matching thread keys where available. If the result remains inconclusive, report the gap and end the workflow. Missing or stale evidence leaves the current choice unknown.
- **Plow with `decision_basis: repository_coverage`** means use the next working day to recover repository evidence toward at least 75% data quality. Report the repository scores and cutoff. Repeat the session decision after coverage improves before ranking delivery bottlenecks. Pass `preceding=50`, `100`, `500`, or `all` when the user selected a dashboard comparison. The default is `50`.
- **Plow** means inspect the linked PR waits and thread waterfalls to see what recurs. Keep the next-working-day horizon. If the apparent recurrence resolves into unrelated one-offs, report why the intervention has insufficient support.

## Choose the three best opportunities

Read the live **plow** dashboard at `GET /api/dashboards/uid/plow-time-tokens`. This is Time and Tokens, the successor to Plow Overview. Use its saved datasource targets with `POST /api/ds/query`, keeping each target's datasource and `refId` and passing `from` and `to` as epoch-millisecond strings. For the PR panels, substitute the SQL-quoted repository and preceding PR count (`50`, `100`, `500`, or `all`). Use the requested scope or the saved default. Query underlying targets for panels that reuse another panel's results. Read selected and complete PR counts before interpreting the operation results. The live thread timeline uses its separate publication.

- For **time**, start with Time by identified operation (12) and Recent regressions · wait & runtime (16). Panel 12 also feeds Persistent bottlenecks · repeated operations (53).
- For **spend**, start with Estimated API spend by operation (31) and Recent regressions · operation spend (44). CI/CD panel 45 reports recurring CI recoveries in a separate publication.
- Follow operation spans, Thread Details and pinned CI attempts or source receipts. For an exact GitHub repository, `GET /api/plow/repository-readout?repository=OWNER%2FREPO` also provides repository health, recoveries and runtime leads. Match receipts to the target scope before attributing fleet-wide results to a repository.

Rank by recurring, realistically avoidable impact in the scoped work, using frequency, per-occurrence impact, confidence in the evidence and likely fix effort. Use credited blocking time or exact execution clocks and state which one. Account for overlap when estimating time saved. Use priced requests for estimated API spend and report priced coverage. Unknown prices stay unknown. A large category total, higher activity count or representative commit is a lead. Confirm the suspected waste with receipts before treating it as recoverable.

Select the largest credible time opportunity, the largest credible spend opportunity, and the strongest distinct remaining opportunity in either category. Compare the third slot by likely benefit relative to the relevant time or spend baseline, confidence and fix effort. Keep minutes and currency in their own units. Count a shared cause once. For each selection record the observed baseline, affected count, window and cutoff, receipt links, likely cause, plausible improvement and the check that could prove it. Label uncertain savings as estimates. Leave a slot open with its evidence gap when there is no defensible distinct candidate.

## Delegate and verify the improvements

Assign one subagent to each selected opportunity. Start independent assignments in parallel. Give each child the scoped evidence and baseline, the repository and base, an edit boundary, the time or spend metric to improve and the expected verification. Give concurrent edits isolated worktrees through the host's supported delegation mechanism. If candidates require the same files or depend on one another, sequence those assignments, passing the verified base to the next child.

Ask each child to confirm the cause from the evidence and implement the smallest authorized fix that preserves the delivery outcome. Have it exercise the normal entry point and return the change, verification, observed result and remaining uncertainty. A refuted hypothesis should produce the decisive evidence. If a distinct ranked candidate remains, assign it to that slot within the same work block. Follow repository and host rules for edits, spend, external changes and delegated completion.

Own the result. Review returned changes, reconcile overlaps, and verify combined changes when they interact. Report the choice and cohort, the selected opportunities and their evidence, and each child's outcome and verification. Mark savings as measured only when a comparable before-and-after observation supports them. Keep protected receipt details within their authorized audience.
