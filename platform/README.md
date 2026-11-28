# Plow ETL platform

The candidate is an opt-in Compose project for validating the handoff from acknowledged Loki evidence to PostgreSQL and Grafana. It uses its own project name and volumes. Published candidate ports bind to loopback. The existing Clanker Compose project continues to serve the legacy entry points during the migration.

## Stage interfaces

| Stage | Interface |
| --- | --- |
| Extract | The exported `read` and `discover` functions in `extract/loki.ts`. Supply a bounded half-open range of decimal nanosecond timestamps and the Loki origin and tenant. Reads return evidence rows and a partial flag. Reads for a source reference confirm whether Loki contains that exact row. |
| Transform | The versioned JSON stdin/stdout interface in `analyze/policy/main.ts`, backed by the compiled Bend2 module. Supply `mode: "transform-v1"`, `cutoffMs`, `evidence` and `partial`. |
| Load | The JSON stdin/stdout interface in `load/postgres/publish.ts`. `upsert` writes canonical executions. `publish` writes both executions and a coherent ranking snapshot in one transaction. PostgreSQL provides the read interface to Dashboard. |
| Dashboard | A dashboard-owned Compose fragment provisions Grafana with a read-only PostgreSQL credential. The latest ranking query uses the prepared snapshot, cutoff and coverage. |

## Restate ingress

Call the asynchronous `/send` form for admission or the synchronous form when the caller needs the result.

| Method | Input | Effect |
| --- | --- | --- |
| `POST /PlowEtl/source` | Extract's stable v1 Loki reference | Confirm the acknowledged record, read its bounded evidence context and upsert canonical executions. |
| `POST /PlowEtl/reconcile` | `startMs` inclusive, `cutoffMs` exclusive | Reprocess evidence whose individual trigger may have been lost. |
| `POST /PlowEtl/roll` | A fixed cutoff | Transform the trailing 24 hours and atomically publish the resulting execution and ranking facts. |

Extract may retry a source request with the same Restate idempotency key. Restate journals the prepared facts and the publication receipt. A lost acknowledgement from Load can cause a write to run again with the same prepared facts. Load's transaction and replay identity govern the resulting rows and publication time.

Recurring ticks use five-minute cutoffs. The Grafana candidate treats a cutoff older than 15 minutes as stale. A later cutoff can pick up evidence that arrived after an earlier read. Operators can reconcile older retained evidence with an explicit bounded range. Extract and Bend2 govern evidence coverage, and the orchestrator passes their partial flags through to publication.

## Verify on loopback

Run `bash platform/enablement/verify.sh` from a checkout containing the stage entry points. Docker Compose, Node, curl, jq, and OpenSSL are required. The script creates an isolated project, provisions ephemeral local credentials, and exercises source acknowledgement, reconciliation, publication retry and replay, and the provisioned Grafana query. It removes the candidate containers and volumes on exit and reports the private evidence directory.

The candidate uses `platform/compose.yaml` explicitly. The root Compose entry point continues to own legacy deployments.
