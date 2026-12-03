# Repository decision readout

In a fresh agent session with the existing Plow Grafana Viewer MCP
registration, call `grafana_api_request` once. Pass a full repository
key, including the owner, with its original case.

```json
{"method":"GET","endpoint":"/api/plow/repository-readout?repository=tryapparent%2Fplow"}
```

Ask the agent to compare the three sections and decide whether to ship or
investigate. If a candidate changes the decision, open its evidence before
proposing a change.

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
