# Loopback Grafana fixture stack

From the repository root, run the end-to-end fixture check with Docker Compose, Node 22, curl, jq and OpenSSL.

```sh
bash platform/enablement/legacy.sh
```

The check starts an isolated Compose project, validates Alloy, checks evidence in Loki, checks traces in Tempo and host metrics in Mimir, and verifies replay after recreating Alloy. It removes the candidate services and volumes and prints the private evidence path.

For Grafana, use the [dashboard candidate checks](../../dashboard/README.md#verification). The existing telemetry deployment uses its own named volumes and keeps its Loki, Tempo, Mimir and Alloy ports on IPv4 loopback.

## Managed Grafana MCP

Run the opt-in Compose service as a local stdio MCP server under an authorized client on the Docker host. The command starts one disposable container per session. It binds no host port and works with both the existing private Grafana deployment and the Access deployment. The legacy Cloudflare `/app/mcp` route is separate.

1. In the existing Grafana organization, create a dedicated service account with the Viewer role and a short-lived token. Save it in a mode-0700 directory outside the release. Set the file to mode 0444 so the unprivileged container can read the single-file bind mount when Docker is rootless. The private directory controls host access. Set `PLOW_MCP_TOKEN_FILE` to the absolute file path and `PLOW_LGTM_WORKDIR` to the deployed stack's runtime directory in the MCP client's launch environment.
2. From the pinned release directory, run `docker compose -p plow-grafana -f platform/legacy/compose.yaml build grafana-mcp`. Configure the client's working directory to that release, command to `docker`, and arguments to `compose -p plow-grafana -f platform/legacy/compose.yaml run --rm --no-deps -T grafana-mcp`. Once Grafana uses the [Access socket](../../dashboard/access/README.md), add `-f dashboard/access/enablement/compose.yaml` before `run`. Include the existing `PLOW_TAILNET_ORIGIN` for the Access overlay.
3. Call `grafana_api_request` with GET `/api/search` to find a dashboard and GET `/api/dashboards/uid/<uid>` to read its provisioned panel targets. Use POST `/api/ds/query` with the same targets, resolved variables, and absolute time range as the corresponding Grafana panel. Compare the frames for a known publication.
4. To rotate the credential, replace the private token file, restart the MCP client session, verify a known query, and revoke the previous token. To roll back, remove the client registration and revoke its Viewer token. This leaves Cloudflare and the Grafana deployment in place.

The local bridge allows only dashboard search, dashboard reads, and the query endpoint. It supplies the service account token to Grafana and discards tool-supplied HTTP headers. Keep the deployed data sources read-only. The socket variant runs with an isolated network namespace and a read-only bind of Grafana's socket directory. Run `bash dashboard/access/enablement/check.sh` to check the protected socket with a synthetic Viewer.

The [protected Dashboard timer](../../dashboard/README.md#protected-deployment) builds the bridge image under the existing `plow-grafana` project after exact main CI passes. A build failure stops delivery before the producer and Grafana updates. Fresh sessions use the refreshed image at `plow-grafana-grafana-mcp:latest`. Running sessions keep the image they started with.

## Private Clanker deployment

Deploy a pinned source revision from a durable release directory. Preserve Git file modes with `git archive REV | tar -xp -C RELEASE_DIRECTORY` so nonroot containers can read the mounted configuration. Set a private, persistent runtime directory as `PLOW_LGTM_WORKDIR`. Seed its `spool/codex.jsonl` and `spool/t3.jsonl` with bounded, allowlisted records. Keep the directory mode at 0700. Leave the old stack and unrelated Serve routes in their own projects.

```sh
export PLOW_LGTM_WORKDIR=/private/plow/runtime
export PLOW_TAILNET_VIEWER=viewer@example.invalid
export PLOW_TAILNET_HTTPS_PORT=19480
export PLOW_GRAFANA_PORT=19481
export PLOW_TAILNET_SUDO=true
export PLOW_PG_READER_FILE=/private/plow/postgresql-reader
bash platform/enablement/deploy/legacy.sh
```

The deployment publishes Grafana on the configured loopback port in the `plow-grafana` Compose project. Its dedicated Tailscale Serve HTTPS endpoint forwards the authenticated tailnet identity to Grafana. Grafana admits only preprovisioned identities. The script creates or confirms the requested Viewer and leaves the random bootstrap administrator credential in the private runtime directory. Choose ports unused by other services. It keeps Loki, Tempo, Mimir, and Alloy on loopback. Follow the returned URL from a device signed in as the Viewer.

Reapply with the same runtime directory and environment to retain the volumes and the Viewer. To stop serving just this endpoint, use `tailscale serve --https="$PLOW_TAILNET_HTTPS_PORT" off`. To stop the Compose project while preserving telemetry, run `docker compose -f platform/legacy/compose.yaml -p plow-grafana stop` from the deployed release directory with the same runtime environment. Verify Grafana's authenticated `/api/user` returns the intended read-only identity and open Time and Tokens and check the current publication.

Protected delivery uses [the recovery helper](../enablement/deploy/recover-dashboard.py) on Clanker. It only recreates the existing PostgreSQL, Loki and Tempo services when the local rootless daemon reports the duplicate OCI ID failure on an exited container. It checks the pinned image, Compose identity, retained named volume and absence of remaining processes in the old scope before reapply. An operator stop or different failure waits for operator recovery.

The Access deploy holds the existing Grafana release lock while preparing the Compose container, checking the socket and starting the container. Preparing retires the previous container record before the socket is checked, including a same-release duplicate-ID failure. It clears an unserved socket when managed Grafana is inactive. A live peer receives SIGTERM only when its executable, systemd parent, retired Docker scope, user namespace and Grafana mounts all match. It uses a kernel PID handle from the connected peer so PID reuse cannot redirect the signal. These Linux daemon, procfs and socket operations run in host Python because the compiled Bend2 pipeline does not expose those interfaces. Verify the recovery boundaries with `python3 platform/enablement/verification/dashboard-recovery.py`.

Deployment seeds Time and Tokens and Plow health in the Viewer’s **Starred** menu through Grafana’s user API. It saves a per-user completion marker under `PLOW_LGTM_WORKDIR` after both requests succeed. A failed seed can be retried on deploy, and reapplying after a successful seed preserves changes the Viewer makes to the list. Keep the markers with the Grafana volumes when restoring a deployment.

The [GitHub collector deployment](../../extract/readers/github/README.md#compose-deployment) runs continuous polling and historical backfill in one worker. Set `PLOW_GITHUB_CREDENTIAL_LAYOUT=per-alias` and provision a separate repository-scoped credential file for each configured alias. Existing single-repository deployments can keep the default legacy layout. Use `bash platform/enablement/deploy/legacy.sh --github-only` for worker-only activation or set `PLOW_GITHUB_ENABLED=true` to include it when reapplying the whole stack.

### Host and capture aliases

Set these independent mappings in the same private Compose environment used for reapply. Use stable, non-sensitive aliases. For production, set a unique host alias for each measured host in the Mimir deployment and keep one writer per alias. Preserve the alias for the same host across container recreation.

| Measured or captured source | Compose input | Published alias |
| --- | --- | --- |
| Linux Docker host supplying the read-only `/proc/stat` and `/proc/meminfo` binds | `PLOW_HOST_ALIAS`, defaults to `loopback-fixture` for local candidates | Mimir `plow_host` and `instance` on the allowlisted node metrics |
| Configured Codex sessions and archives | `PLOW_CODEX_SCOPE` | Codex capture and health scope |
| Configured T3 endpoint | `PLOW_T3_SCOPE` | T3 capture and health scope |

Host aliases use 1–64 ASCII letters, digits, underscores or hyphens and start with a letter or digit. The host scrape drops samples with an invalid alias. The Compose binds refer to the machine running the Docker daemon. On Clanker, verify the daemon host, compare the CPU counters and RAM total with that host's procfs, and check fresh samples under the configured alias. `PLOW_HOST_PROCFS` points Alloy at the directory holding those two files and is set by Compose.

Capture scope identifies an input. T3 may report remote work, and Codex archives may have been copied from elsewhere. Equal aliases or overlapping timestamps cannot establish the execution host. Run context requires a verified source and execution host plus a UTC run window covered by that host's samples. Query the host series in Mimir. Keep private alias values and any source attestations outside Git.

New samples carry `plow_host_source="host-proc"`. Existing samples remain queryable in Mimir under their original labels.  The existing Mimir writer and Loki and Tempo routing continue unchanged.

### Optional Codex trace fan-out

The `codex-trace-fanout` Compose profile adopts an existing standalone Codex Collector. Its pinned image adds Alloy as a second destination after the legacy authenticated input and redaction pipeline. The original Codex listener, evidence receiver, and credentials are reused.

Set these inputs in the private deployment environment. Set `PLOW_TEMPO_ALLOY_PORT` to a free fixed IPv4 loopback port distinct from the source and evidence ports. Reapply the LGTM stack without enabling the profile to publish Alloy on that port. Confirm the mapping with `docker compose -f platform/legacy/compose.yaml -p plow-grafana port alloy 4318`.

- `PLOW_CODEX_TRACE_BASE_CONFIG` is the absolute path to the exact legacy `otelcol.yaml` from a verified, retained release. Keep this pinned at every reapply.
- `PLOW_CODEX_TRACE_ENV_FILE` is the absolute path to a private mode-0600 env file containing `PLOW_CODEX_OTLP_TOKEN`, `PLOW_OTLP_EVIDENCE_TOKEN`, and the existing `PLOW_CODEX_OTLP_PORT` and `PLOW_OTLP_EVIDENCE_PORT` values. Inject credentials through the existing secret store.
- `PLOW_LGTM_RESTART=unless-stopped` enables restart after a host reboot or process failure.

Validate the merged configuration before changing who owns the source port. Run these commands with the same Compose files, project and environment used for the LGTM deployment.

```sh
docker compose -f platform/legacy/compose.yaml -p plow-grafana run --rm --no-deps codex-trace-fanout \
  validate --config=/etc/plow.yaml --config=/etc/plow-fanout.yaml
```

The overlay preserves the original `otlp_http` exporter in the traces pipeline. Check the pinned base exporter list before changing the base version. At the authorized cutover, stop the standalone Collector, retain its configuration for rollback, then start the tracked service with `docker compose -f platform/legacy/compose.yaml -p plow-grafana up -d --no-deps codex-trace-fanout`. Only one Collector can bind the original port. The evidence receiver stays running. Check a fresh authenticated Codex export in both sinks and compare the exact span identity and clocks. Reapply the same command on future releases, or persist `COMPOSE_PROFILES=codex-trace-fanout` with these inputs in the deployment environment after adoption. To roll back, remove the profile from that environment, stop the Compose service with `docker compose -f platform/legacy/compose.yaml -p plow-grafana --profile codex-trace-fanout stop codex-trace-fanout`, and restart the original Collector on its existing port.

Verify both outputs with `bash platform/enablement/verification/codex-traces.sh /path/to/verified/legacy/release/source`.

### Historical Codex trace discovery

Tempo uses `storage.trace.wal.ingestion_time_range_slack: 48h` so recently backfilled traces can contribute their original clocks to block metadata. Historical TraceQL search selects backend blocks by that metadata. A successful exact lookup can precede discovery. By default Tempo cuts the head block by 30 minutes or its size limit, flushes it, and refreshes the backend blocklist every five minutes. [Tempo configuration](https://github.com/grafana/tempo/blob/v2.10.2/docs/sources/tempo/configuration/_index.md)

For a bounded pilot, select only pre-fan-out traces whose earliest retained timestamp will still be less than 48 hours old when Tempo cuts the traces to its WAL. Leave time for dry-run, ingestion and the WAL cut when choosing the lower bound. Use a single source instance, an explicit historical window of up to 24 hours and at most 32 exact IDs. Confirm writer exclusion and use the replay checkpoint. Recheck eligibility before retrying a pending write.

Slack applies to the whole Tempo instance. It changes how late or future clocks can affect new block metadata. A block mixing late and fresh traces can cover a wider date range and become a candidate in more searches. Out-of-range clocks can still be stored in spans and read by ID. Changing the setting leaves previously persisted block metadata in place. Retention still uses the block end time, so an all-historical block can have less time left than a new block for recent data. [Tempo range calculation](https://github.com/grafana/tempo/blob/v2.10.2/tempodb/encoding/common/slackTimeRange.go) [Tempo block retention](https://github.com/grafana/tempo/blob/v2.10.2/tempodb/retention.go)

The inspected legacy replay source was the receiver's allowlisted SQLite span and event projection. The inspected storage locations had no retained native OTLP export. Replay preserves the available native IDs and nanosecond clocks and labels the result `plow.replay.coverage=partial`. Completeness of individual traces and coverage across the historical period remain unknown. An empty historical search alone cannot establish source absence.

For an isolated Tempo 2.10.2 standalone check, use a fresh writable local backend and bind query and OTLP HTTP to distinct IPv4 loopback ports. Replay a synthetic trace about 27 hours old through the SQLite replay CLI. Verify the native span identities, parent and clocks by exact lookup. On this disposable instance, force the block cut and wait for the block to appear in the backend blocklist. Compare the matching historical window with an adjacent window and the recent window. Send a separate recent span through OTLP and confirm recent search and both exact lookups.

```sh
curl -fsS -X POST "$tempo_query/flush"
curl -fsS "$tempo_query/metrics" | rg '^tempodb_blocklist_length'
curl -fsSG "$tempo_query/api/search" \
  --data-urlencode 'q={ instrumentation:name = "plow.codex" && (true) } with (most_recent=true)' \
  --data-urlencode "start=$from_epoch_seconds" --data-urlencode "end=$to_epoch_seconds"
curl -fsS "$tempo_query/api/v2/traces/$trace_id"
```

In the standalone check, the 27-hour trace appeared in its historical window after one backend block was indexed with the original seconds in its metadata. The 2-minute default indexed the 27-hour fixture with block times at the WAL cut and returned an empty historical search. With 48-hour slack, the 47-hour probe was discoverable and the 49-hour probe was available by exact ID with an empty historical search. The test used a two-second blocklist poll to exercise the normal indexing path sooner.

[Plow health](../../dashboard/README.md#plow-health) reads allowlisted collector reports from a separate Loki tenant.
