# Demo Plow’s delivery vision

This loopback deployment is a synthetic walkthrough for someone seeing Plow for the first time. It shows where a delivery got stuck, which change could help, and what evidence establishes that users could access the result.

From the repository root on a host with Docker Compose:

```sh
docker compose -f dashboard/enablement/demo/compose.yaml up -d --build --wait
docker compose -f dashboard/enablement/demo/compose.yaml port grafana 3000
```

Open `http://127.0.0.1:<port>/d/plow-vision-demo/delivery-demo` using the reported port. Set `PLOW_DEMO_PORT` to reserve a stable loopback port, or leave it unset to request a free port. `PLOW_DEMO_GRAFANA_IMAGE` can identify a prebuilt Plow Grafana image. When reusing one, pass `--no-build`.

1. Start in **Plow Overview · Synthetic demo**. The field banner, model call share, critical-path treemap, and PR cycle time use a seven-day synthetic window. Biggest bottlenecks ranks blockers by distinct outcomes affected in the same week. Model call share rises across the sample week. Thread activity covers the final 24 hours in UTC. Click any critical-path tile and open its contributors to see the activity breakdown and outcome-based bottleneck ranking, including individual command categories under Commands. Click an **Export reports** band to open its native Thread Details waterfall.
2. Open **Delivery comparison** and compare time from thread start to verified access. In the two illustrative deliveries, the CI queue drops from 95 to 15 minutes and the elapsed time falls from 192 to 112 minutes.
3. Open **Inspect delivery evidence**. Follow the T3 thread, GitHub PR and CI, publication, and access observations. Compare the separate queue and runner-start clocks and the merge and landed-CI clocks.
4. Compare the third delivery. It has a publication receipt and an unknown access result. Its elapsed time to verified access is unknown, so the comparison chart includes the two deliveries with both endpoints.

The dashboards label their data as synthetic. The two runner scenarios illustrate a controlled comparison. They do not estimate an expected improvement for real teams. Their stages partition elapsed time for this example. **Checks & merge** represents the entire interval from runner start to merge, including any time outside check execution.

The Compose project runs the repository’s Plow Grafana image with ephemeral state and its own provisioning. The native TestData datasource serves prepared CSV and trace frames, with a shared ranking fixture for both dashboards. A small Node provisioning step encodes their fixture clocks relative to midnight UTC, where the sample is refreshed daily. The trace query uses Grafana’s browser-side TestData adapter and is verified in the native waterfall. The deployment uses Grafana JSON and YAML for its native panel and provisioning formats. It needs no production data, collector credentials, or ETL service. Anonymous access is Viewer-only, and the published port binds to the host’s loopback interface. To present remotely, use a screen share or forward the loopback port through an existing authenticated connection.

Run `bash dashboard/enablement/demo/verify.sh` for an isolated check of the rendered dashboard inputs through Grafana’s Viewer API. For a visual walkthrough, check Overview, Bottlenecks and Thread Details in Plow and Grafana Dark at 1440×900 and 1024×768. Use Tab and Enter on **Bottlenecks** and **Open Export reports waterfall**. Click a treemap tile, confirm the selected contributors sum to its total, then open an Export reports band and inspect the failed publish span. Check the horizontal bars, readable legends, the third delivery’s unknown clocks, and the absence of real source links.

Stop the demo with:

```sh
docker compose -f dashboard/enablement/demo/compose.yaml down
```
