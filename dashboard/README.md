# Runtime ranking in Grafana

Open **Runtime ranking** in Grafana. The first table shows up to three categories ordered by published measured runtime, with the execution count and the number of affected threads out of all active threads in the window. Select a category or use the Category picker and **Open invocations** to open up to 1,000 invocations from that exact snapshot. Select an invocation or use the Invocation picker and **Open source** to see its recorded source identities, clocks and Loki receipt coordinates. A reused invocation ID is scoped to its source and session.

**Published window** shows the source cutoff and publication clock in UTC. The cutoff displays as stale after 15 minutes by default. This compares the cutoff with the database clock. Set the `plow.stale_after_minutes` PostgreSQL setting on the reader role to change the display threshold. **Source coverage** shows the prepared coverage state and counts. A stale or partial snapshot keeps its measured rows visible. An empty snapshot keeps its window and coverage visible. Reload to check for a newer publication.

The overview reads all three panels from one PostgreSQL query. Grafana reuses the result for the window and coverage panels. The invocation and source routes carry the original snapshot ID. SQL reads the published views, orders the rows for display and formats clocks. Transform owns ranking, thread attribution, and evidence coverage.

## Opt-in candidate

Include [etl.compose.yaml](deploy/etl.compose.yaml) in the loopback assembly alongside Load's PostgreSQL fragment. Start the `grafana-etl` service after the database and migrations are ready. Grafana uses the existing Plow image, with its own data volume, dashboard provider and native PostgreSQL datasource. PostgreSQL stays on the Compose network. The Grafana port binds to loopback.

| Input | Default or source |
| --- | --- |
| `PLOW_ETL_GRAFANA_PASSWORD_FILE` | Required candidate administrator password file |
| `PLOW_PG_READER_FILE` | Required Load reader password file |
| `PLOW_ETL_GRAFANA_IMAGE` | Build from the tracked Grafana Dockerfile |
| `PLOW_ETL_GRAFANA_PORT` | Ephemeral loopback port |
| `PLOW_ETL_GRAFANA_ROOT_URL` | `http://localhost:3000/` |
| `PLOW_ETL_PG_HOST` | `postgres:5432` |
| `PLOW_ETL_PG_DATABASE` | `plow` |
| `PLOW_ETL_PG_USER` | `plow_dashboard` |
| `PLOW_ETL_PG_SSLMODE` | `disable` for the private candidate network |

Both password files must be readable by the candidate container. Grafana loads the reader password from a mounted file and stores it in the provisioned datasource's secure settings. Give the database login the Load reader role and view grants only. Grafana requires sign-in. Use Viewer access for dashboard readers. Source receipts are for authorized, private use.

The existing [Activity, historical runs and trace provision](legacy/README.md), [backend datasource](datasource/README.md), and [access gateway](../infra/access/README.md) remain on their existing rollout during the staged migration.

## Verification

Run `bash dashboard/enablement/verify.sh`. It creates an isolated PostgreSQL and Grafana candidate, seeds synthetic rows in the published read-interface shape, and queries the provisioned panels over Grafana's Viewer API. It exercises rank order, the active-thread denominator, stale and partial evidence, unknown clocks, an empty newer publication, exact source identity from the earlier snapshot, and Compose reapply. Set `PLOW_ETL_GRAFANA_IMAGE` to reuse a locally built Plow image. The script removes candidate services and locally generated credentials on exit.

For renderer acceptance, open the candidate in Chromium at 1440×900 and 1024×768 in Plow and stock Light. Use the keyboard to open a category and an invocation, copy the source receipt, and return to the selected invocations. Use the synthetic data to check partial, stale, empty and unknown readings, and recover a failed query by restoring PostgreSQL and reloading the page.
