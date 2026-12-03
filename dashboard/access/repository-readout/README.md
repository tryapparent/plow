# Repository decision readout

## Get a first decision

Start with a coding-agent session or a group of sessions from a defined
agent or team and time window. Plow needs their observed history to assess
how the agents worked. In the existing Plow Viewer, use
[Thread Details](../../README.md#thread-details) to find a thread or run
and check its evidence window and coverage. If no matching history is
available, check the trace publication and collector status in
[Plow health](../../README.md#plow-health). If the source has never been
connected, use the [agent setup guide](../../../extract/agent-setup.md)
for histories you are authorized to collect.

Give a fresh agent with Grafana Viewer MCP access the observed thread or
run link, or identify the sessions and time window you want it to assess.

> Review the observed agent sessions I supplied. Give me one next action
> supported by a specific session observation. Include its evidence link,
> the publication cutoff and the biggest gap that could change the decision.
> If you cite a duration, name what it measures. Use explicit run start and
> end evidence for whole-run elapsed time.
> If usable session evidence is missing, tell me what history or linkage
> to check first.

When a session has linked GitHub evidence, use the full `owner/repo` to look
up repository context. The readout uses its own published windows. Check
that a result links to the sessions before using it to explain their
behavior. Call `grafana_api_request` with the URL-encoded key. The readout
matches keys by case. GitHub collection uses lowercase keys, so retry an
empty mixed-case lookup with lowercase.

```json
{"method":"GET","endpoint":"/api/plow/repository-readout?repository=tryapparent%2Fplow"}
```

Use these checks to choose the first action.

- If recoveries repeat, check the pinned attempts for the leading workflow.
  If a runtime lead is stronger, compare the hour's observation counts and
  per-occurrence times and open its representative receipt. Verify the
  supporting evidence before proposing a change.
- If Plow shows changes in repository health, cite the direction only for a
  comparable metric. Give the measured or priced count and the observed merge
  count for both cohorts.
- If cohorts are partial and no lead warrants investigation, say which
  comparison lacks evidence. If health and both candidate lists are empty,
  confirm the exact key first, then check whether the sources cover it.
  Empty results alone cannot distinguish a key mismatch from missing coverage.
  A successful call alone gives no basis to recommend shipping.

## Read the evidence

- **Repository health** shows timing and price samples out of all observed
  merges in each seven-day cohort, with source coverage, comparison status,
  publication time and cutoff. Read each mean in light of its own measured
  subset. A missing cohort or partial comparison leaves direction unavailable.
- **Persistent bottlenecks** returns up to three published same-head CI
  recovery candidates from the exact repository. Open `evidence_url` for the
  pinned attempts and request receipts. `estimated_usd_nano` can be null.
  `priced_requests`, `matched_requests` and `priced_runs` show how much of
  the recovery evidence contributes to the estimate. The estimate describes
  observed usage.
- **Recent regressions** returns up to three fleet runtime outliers whose
  representative receipt belongs to the exact repository. Compare hourly
  totals, observation counts and per-occurrence means before treating a
  result as a slowdown. `receipt_url` opens the representative observation.
  The attempt and commit are investigation leads. Spend anomaly coverage is
  fleet context because its prepared rows lack repository attribution.

Each publication has its own cutoff. An empty candidate list reports that
the query found no qualifying evidence in the available publication.
Coverage objects retain the publication's overall scope, including for a
valid repository key with no matching rows. A null coverage object means
that the expected publication is unavailable. Use the cutoffs and evidence
gaps to qualify any decision to ship.

## Time an onboarding trial

Sample authorized session histories across unfamiliar repositories. Include
usable and partial histories and a control with no observed sessions in
the requested window. Give a fresh agent one session or group at a time
with its time window and any known repository link. With the history
available in Plow, start the clock when you give the agent that scope and
stop at its first defensible decision. Record lookup time and, for newly
connected histories, time to the first usable publication separately.

For each trial, record the supporting session receipt, cutoff and coverage.
Count a recommendation only when its session evidence supports it. Record
missing history or insufficient linkage as a coverage outcome, with the
next check the agent named. A coverage outcome does not count toward
repositories with useful advice.

## Implementation and verification

The existing stdio bridge translates the single GET request to a fixed
PostgreSQL target through Grafana's native read-only query path. The route
runs on the bridge's private loopback listener with the existing Grafana
Viewer token. Grafana requires a SQL string for this datasource, so the
bridge validates the GitHub repository key before inserting it as a
literal. The bridge handles protocol I/O and extraction of the result from
Grafana's data frame.

The query projects and bounds already prepared PostgreSQL facts from the
same views as Time and Tokens panels 50, 45, 16 and 44. Filtering at read
time lets the caller supply a repository without republishing the
rankings. Recovery scoping occurs before the result limit. Runtime and
spend anomaly calculations stay in the published Bend2 results. The
readout has no database credentials or publisher of its own.

On Clanker, use the guarded runner for the focused fixture.

```sh
/home/simon/.local/bin/t3-build -- bash dashboard/enablement/verify.sh --repository-readout
```

For a live operator check, run the following against the same deployed
Compose project, files and Viewer inputs used by the existing registration.
The normal protected release refreshes the bridge image. Reopen an existing
MCP session to pick up the refreshed image.

```sh
bash dashboard/enablement/verify.sh --mcp-readout tryapparent/plow -p "$project" -f "$assembly"
```
