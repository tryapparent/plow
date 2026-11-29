# Plow historical runs in Grafana

The loopback stack provisions the `plow-run-breakdown` dashboard and the `plow-agent-observability` datasource instance. The datasource type matches the plugin ID `plow-agent-observability-datasource`. It queries the `plow-fixture` Loki tenant over the Compose network.

Open `/d/plow-run-breakdown/plow-historical-runs`. The Run ID textbox defaults to `fixture-run` and supplies `$runId` to query A on panel 1. The date selector defaults to two UTC minutes around the fixture's original clocks. Use that same window when invoking the panel from Grafana MCP.

Use the native table's selector to switch between intervals, findings, and coverage. The fixture includes a two-second tool call and a call with a missing result. Unobserved timestamps and durations are shown as **Unknown**. The findings table explains the missing result. Coverage describes the bounded source read.

The [datasource plugin](../datasource/) interpolates the textbox variable, reads bounded Loki evidence, invokes the compiled Bend2 policy, and encodes its output as Grafana data frames. Follow the [loopback candidate instructions](../../platform/legacy/README.md) to run the integrated stack.

## Dashboard palette

The Compose deployment defaults to the Plow theme. Its canvas is Ink (`#1A130D`), its panels and shell use lighter Ink-toned surfaces, its text uses Cream (`#FFF4DF`), and its primary controls use Meadow (`#6A934F`). The dashboard headings use Young Serif and the native charts, tables, and controls keep Grafana’s interface font. Plow uses 12 px of native panel padding and 36 px panel titles. Collection Health gives the guidance and tables more vertical room. Existing personal theme preferences take precedence. Select **Plow** in Profile preferences or set `PLOW_GRAFANA_THEME=gildedgrove` to change the deployment default.

Grafana 12.3 validates theme IDs against a built-in server list. The image reuses its experimental `debug` ID as **Plow** in the theme picker. Gilded Grove, Zen, and other regular presets are still available. The Docker build validates the exact Grafana asset before replacing the theme definition and writes a new content-addressed filename and integrity hashes. On upgrade, revalidate that patch against the new image and confirm the default, a saved preference, and a switch back to a stock theme in Grafana.

Activity is the default home from both the private Grafana root and the Access gateway. Activity links to Collection Health and Codex traces, and each Plow view links back to Activity. Open run and trace detail from the relevant overview to carry its selected identity and time range.

Expand **Starred** in the Grafana sidebar to switch between Activity, Collection Health, and Plow Codex traces. The deployment seeds these favorites once for the shared Plow Viewer. Viewers can change the shared favorites after setup.

The Plow dashboard header pairs Ink with the [original cream wordmark](assets/plow-cream.png) and uses Meadow (`#6A934F`) for its outline.

Use [named field overrides and value mappings](https://grafana.com/docs/grafana/latest/visualizations/panels-visualizations/configure-value-mappings/) for table colors. Original Cream highlights elapsed values and a complete source read. Wet Earth marks unknown elapsed values, findings, and a partial source read. The labels carry the evidence state and Grafana supplies contrasting text on each fill in both themes. Keep Meadow for graphics. Complete describes the bounded source read, and the findings and unknown calls describe gaps in the evidence it returned.

The dashboards use a common Ink and Cream header with a Meadow outline. Meadow highlights measured activity and receipt rates. Amber marks waiting time, muted violet shows CI execution, and red marks failures or collector problems. Timelines and tables keep the corresponding labels. Grafana supplies the charts, controls, navigation and theme selection. [Shell branding](https://grafana.com/docs/grafana/latest/setup-grafana/configure-grafana/configure-custom-branding/) requires Grafana Enterprise or a supported paid Grafana Cloud account.

### Plow typography and Collection Health artwork

The signed Business Text panel renders the Plow headings in Young Serif and the Collection Health coverage guidance in Source Serif 4. The heading component preserves each dashboard’s panel ID and uses semantic text and an image with alternate text. It renders independently of the evidence queries. The templates use scoped styles with Grafana’s default HTML sanitization.

Collection Health panel 2 uses **The Long Field**, the original image from the Plow landing page. The horizon stays visible behind the cream wordmark and heading in both the dashboard and the focused panel. The tracked Dockerfile verifies the plugin archive by SHA-256 and copies the original artwork, fonts and font licenses from the [Plow brand site assets](../../public/assets/). Grafana serves the assets from its own origin in both the root and subpath deployments. The tracked cream PNG is the original from the [Plow brand guide](../../public/brand.md).

## Activity

Open `/d/plow-activity/activity`. Use **Last 24h** or **Last 7 days** to move
the Grafana UTC viewport and select the matching analysis window. The
latest successful live T3 capture checkpoint anchors the analysis. The
coverage panel displays the cutoff, the oldest observed T3 clock, and gaps.
With summary mode enabled, the four overview panels read published snapshots.
Source coverage shows the freshness of the measured T3 watermark, the summary
input cutoff and the publication clock. A stale or partial snapshot keeps its
measured evidence visible. Use Grafana's **Refresh** control to retry
when a snapshot is missing or a request fails.

Expand **Activity details** to load the thread timeline, linked CI timeline
and exact runs from raw evidence. The datasource reads up to eight days of
context, including carry-in, and requests recent checkpoint receipts separately.
A capped or warned read is partial. A failed source call returns a downstream
error. An older carry-in beyond the read bound is unknown.

Where time went adds disjoint intervals for each thread. Overlapping
threads contribute independently. Provider time takes precedence over
admission on the same thread. Use the table selector to choose Operations.
Category and operation links filter the threads shown in the timeline.
Between recorded runs requires a completion and a later request. Bounded
gaps with missing clocks are visible separately. Agent work share is the
mean of measured per-thread provider shares. The last day uses six four-hour
buckets and the last week uses seven daily buckets. Empty buckets remain
null.

CI occupancy lives on separate attempt and job lanes. An exact T3 link can
bind on repository, run, attempt and SHA, or on the GitHub attempt's explicit
PR identity and a unique T3 owning PR association. Jobs require the matching
exact attempt. Reruns stay separate. Missing attempt completion stays
unknown. What to fix keeps confirmed outcome delay, observed admission, and
failed-job execution separate. A confirmed outcome requires independent
clock evidence. Source coverage shows the absence of a confirmed outcome
feed.

**Most-read files** ranks up to 10 file paths in the selected Grafana time
range, up to seven days. It counts a parsed read once per successful command
and file. **Reads** shows the count on a common bar scale. **Sessions** shows
how many distinct Codex sessions contributed reads. File paths wrap in the
table. The panel notice describes gaps in the source query or command parsing.
The panel requires the local T3 provider-log receiver.

Exact run drilldown opens the existing historical-run dashboard with the
measured full-run bounds. The Activity dashboard and historical runs share
a tracked provisioned JSON bundle, unpacked at image build time into native
dashboard files. Any additional independently authored dashboard can use a
separate file provider pointing at its provisioned directory.

Run `node --test transform/cli/main.test.ts` for source-clock edge cases,
replay, nullable buckets, provider and admission overlap, unrelated CI, and
exact detail links. `bash platform/enablement/legacy.sh` exercises both dashboard
query contracts through Grafana and Grafana MCP.


### GitHub Actions step drill-down

In Activity, open **Linked CI timeline** over a window containing a linked Actions attempt. Individual step lanes sit alongside attempt and job clocks. Hover a step for its interval and select it to open **Open GitHub step log**. GitHub checks repository access and log retention. Step colors follow the native timeline and step labels use recognized command categories when available.

Run `node --test transform/cli/transform.test.ts` for a synthetic four-second Rust build step attached through an exact T3 CI link. The same fixture includes another head SHA that must remain excluded. In a loopback candidate, submit the fixture records to Loki under `t3_history` and `github_history` using their source clocks. Open Activity over the fixture range and check that the step shows the four-second interval and the expected job and step link.
