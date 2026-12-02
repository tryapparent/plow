# CI investigation coverage

Open **CI investigation coverage** in **Drill-downs**. The table reads the
latest prepared 24-hour spend publication. The displayed UTC clocks identify
the window, source cutoff and publication. The time picker cannot change
those bounds.

The retained population includes requests from any repository and requests
without a repository assignment. An exact-action request has a single
observed action in the same known turn. A known target is an exact GitHub
repository and run named by that action. A matched request has a verified CI
recovery interval. A priced match also has an estimated API cost.

The **Exact Plow** column uses the published workflow subtotals for
`tryapparent/plow`. The publication has no repository-specific counts for
exact actions or known targets, so those cells say **Unknown**. An
unpriced request can match. Zero observed matches leaves the cost unknown,
even with complete CI, usage and target coverage. The flags describe the
inputs to the publication and the counts describe attained attribution.

The Load interface projects counters already computed in Bend2. Its SQL
sums the prepared Plow workflow subtotals at a single cutoff and preserves
null estimates. Earlier publications without investigation counters still
expose their publication clocks and revisions.

## Viewer and MCP replay

1. Find the dashboard in `GET /api/search?type=dash-db` and read
   `GET /api/dashboards/uid/plow-ci-investigation-coverage` as a Viewer.
2. Send panel 1 target A unchanged in `queries` to `POST /api/ds/query`,
   with a range such as `from: "now-24h"` and `to: "now"`. The same
   request works through the Grafana MCP Viewer bridge.
3. Read the match counts with the collection flags and UTC window on the
   same frame. Use **Spend opportunities** to return to the shortlist.

The Dashboard verification fixture includes three matches across two
repositories, of which two match Plow and one of those two is priced.
The positive case reports partial usage and target coverage. A subsequent
complete case has zero matches and an unknown estimate.
