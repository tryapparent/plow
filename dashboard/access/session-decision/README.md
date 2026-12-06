# Plow or Plant for observed sessions

Ask whether to spend the next working day improving delivery mechanics or
shipping a small product change. Start with two to four relevant coding-agent
sessions you can access. Use their scoped thread keys from Thread Details and a
UTC window within the current trace publication. A thread key selects the
coding-agent runs observed in that thread during the window. Choose sessions
that represent the work you intend to repeat.

Call `grafana_api_request` through the Plow Viewer MCP with the following
request. The example uses synthetic keys. Copy the exact keys and URL-encode
each query parameter. Timestamps are Unix milliseconds.

```json
{"method":"GET","endpoint":"/api/plow/session-decision?thread=fixture%3Await-a&thread=fixture%3Await-b&from=1796331500000&to=1796335200000"}
```

You can add `repository=owner%2Frepo` when you want to restrict the selected
sessions to that repository. Plow checks for an exact retained PR wait or a
uniquely linked merge in the requested interval. A conflicting or missing
repository link leaves the session outside that decision. The response names
the condition for each requested session. A repository name without a session
selection returns HTTP 400. A valid selection with zero observed sessions
returns an abstention and instructions to find a covered window.

HTTP 400 includes `invalid_session_scope` and the accepted request shape.
HTTP 401 includes `viewer_authentication_failed`. Reconnect the Viewer MCP to
load its configured token. If authentication still fails, ask the Plow
operator to check the Viewer credential. HTTP 403 from Grafana includes
`viewer_access_denied` and points to dashboard or datasource access.

Read the choice, next action, case for each option and caveat together. Follow
the linked PR receipts and the selected thread waterfalls before spending the
work block. A merge receipt establishes the merge clock. Rollout and verified
access have separate evidence. Spend rows cover whole runs contained in the
requested window. Read their priced, unpriced and ambiguous counts, publication
cutoffs and covered bounds. A null estimate is unknown. A priced subtotal
covers the linked subset and does not determine the recommendation.

## How the decision works

The decision requires at least two measured sessions and usable history for
every requested session. A usable session has a run fully within the requested
interval, all overlapping runs are terminal and contained, and there is a measured
work slice. A timing gap that could overlap the requested interval makes the session
unusable. A later run missing its end clock can leave an earlier window usable
when its known start is at or after the window end. The thread-wide diagnostic
count remains available in the readout. A legacy publication without gap windows
uses that count conservatively. The requested window must be covered by the trace
publication. Incomplete source reads, unavailable diagnostics, excluded revision
conflicts and truncation all cause the session policy to abstain.

- **Plow** when at least two selected sessions each spent two minutes or more
  in confirmed PR-linked check waits across at least two different PRs, and
  the combined credited wait is at least ten minutes. Spend one work block
  examining the receipts for a common and changeable cause. A PR can recur,
  and sessions can overlap in wall time.
- **Plant** when at least two usable sessions have linked merge receipts and
  both the total observed CI waits and generic process waits are each below
  five minutes. Ship a small change and retain its next delivery observation.
- **Abstain** when the selected history or evidence does not support either
  move. Distinguish an empty selection from an incomplete sample and an
  observed sample with ambiguous friction.

If that policy would abstain and the request names a repository whose latest
published Plant score is below 50% and data quality is below
75%, return a provisional **Plow** for recovering missing timing and spend
evidence. The default comparison uses 50 preceding PRs. Set `preceding` to
`50`, `100`, `500`, or `all` to match the dashboard comparison. The response
includes the comparison, its scores in basis points and its source cutoff
in `repository_score`. The `repository_coverage` decision basis identifies
this case. Session counts and coverage continue to describe the actual
selection. A decision based on measured sessions takes precedence.

These are initial intervention thresholds for a single working day. They need
independent evaluation before wider use. A process wait measures an observed
block. A confirmed PR wait identifies what the agent was waiting for. Neither
measurement identifies a fix, expected savings, or a regression in per-run
execution time.

## Implementation and verification

The existing authenticated Viewer bridge projects bounded observed records
from the current prepared trace, spend, and merge publications. Native Codex and
historical T3 run roots use the same evidence window and session policy. It passes
them to the compiled [Bend2 decision policy](../../../transform/thread-trace/session-decision.bend)
and returns the result with links. The policy clips credited intervals to the
requested window and keeps blocked agent-session time separate from spend and
merge evidence. Bounds are at most four threads, 48 hours, 256 run rows and
2048 credited intervals. A sentinel row marks either cap as reached and
the response abstains. The bridge compiles the small synchronous decision
for its Node runtime with the shared pinned compiler. The work per request
is bounded, so it can run inside the bridge without a separate service.

Run the fixture with the regular build guard on Clanker. It opens fresh
Viewer MCP sessions against synthetic native Codex sessions, a known repository
with unmatched sessions, a partial window and a repository scope conflict. It also
checks a gap at the exclusive window end, the same gap in a wider window,
legacy gap evidence without clocks and repository scope on a historical T3 run.

```sh
/home/simon/.local/bin/t3-build -- bash dashboard/enablement/verify.sh --session-decision
```

For protected rollout acceptance, reconnect the Viewer MCP to pick up the
released bridge. Run one request each for a real covered cohort, the same
repository with a synthetic unknown session key, and a window cutting through
one of the covered cohort's runs. Check that the first choice, both options
and its decisive sources are understandable from the response. Ask the owner
or a fresh reader to choose the next action before sharing the intended
result. Record whether the reader could trace it and any observed outcome.
