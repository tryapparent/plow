# CI investigation coverage

Expand **CI investigation coverage** on **CI/CD**. The table reads the
latest prepared 24-hour spend publication. The displayed UTC clocks identify
the window, source cutoff and publication. The time picker cannot change
those bounds.

The **Retained population** spans all repositories and includes receipts
without a repository assignment. Observed usage counts distinct scoped
receipts that reconciliation counted. Priced usage is a parallel subset of
observed usage. A receipt with a gap in its cumulative usage can contribute
observed usage and price and is excluded from exact-action matching.

An exact-action request has a single observed action in the same known turn.
A known target is an exact GitHub repository and run named by that action.
A matched request has a verified CI recovery interval. A priced match also
has an estimated API cost.

The **Exact Plow** column uses the published workflow subtotals for
`tryapparent/plow`. The publication has no repository-specific counts before
the match stage, so those cells say **Unknown**. An unpriced request can
match. Zero observed matches leaves the cost unknown.

Each excluded counted receipt contributes one reason from the existing
match decision. Only reasons with observed exclusions appear. The separate
ambiguous receipt ID count measures distinct conflicting scoped identities
excluded before receipt counting. The usage publication status and unresolved
usage receipt count describe the broader spend report. Collection and target
flags describe inputs, which can be complete even when coverage yields zero
matches.

Load exposes the published Bend2 counters and sums the prepared Plow
workflow subtotals at a single cutoff. Earlier publications retain their
existing counts, flags and clocks. Newly introduced counters and reasons
stay unknown until a publication supplies them.

## Viewer and MCP replay

1. Find the dashboard in `GET /api/search?type=dash-db` and read
   `GET /api/dashboards/uid/plow-ci-verifier` as a Viewer.
2. Find panel 31 in the coverage row and send target A unchanged in `queries` to `POST /api/ds/query`,
   with a range such as `from: "now-24h"` and `to: "now"`. The same
   request works through the Grafana MCP Viewer bridge.
3. Read the match counts, observed reasons, collection flags and UTC window
   on the same frame. Return to **Recurring CI recoveries** for the shortlist.

The Dashboard verification fixture includes three matches across two
repositories, of which two match Plow and one of those two is priced.
The positive case reports partial usage and target coverage, four observed
exclusion reasons, and an ambiguous scoped ID. Missing and legacy fixtures
keep absent counts unknown. The complete empty fixture reports zero usage
and matches with an unknown estimate.
