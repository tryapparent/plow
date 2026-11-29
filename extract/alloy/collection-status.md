## Status spool contract

Publish append-only JSONL or atomic immutable chunks matching `/spool/health/*.jsonl`. Choose a unique prefix for each writer. Use an operator-selected, stable, non-sensitive `scope` alias of up to 64 letters, numbers, spaces, underscores or hyphens, starting with a letter or number. Keep source IDs, repositories, paths, raw errors, URLs and private content out of the spool. Each worker owns its source decisions and validates its own allowlisted `gapCode`. Gap codes are short tokens using letters, digits, underscores or hyphens.

| Field | Value |
| --- | --- |
| `kind`, `schemaVersion` | `collector_health`, integer `1` |
| `collector` | `t3`, `codex_history`, `github` |
| `scope`, `lane` | Safe alias, `live` or `backfill` |
| `status` | `working`, `idle`, `retrying`, `blocked`, `complete` |
| `observedMs` | Positive UTC epoch milliseconds for the report itself |
| `lastSuccessMs`, `newestSourceMs`, `oldestScannedMs` | Source clocks in UTC epoch milliseconds or null |
| `scannedUnits`, `eligibleUnits`, `ingestedRecords` | Counts or null |
| `scanProgress` | Producer-calculated share of eligible units scanned, rounded down to one decimal. Empty when no positive denominator is known. |
| `unit` | `thread`, `session`, `page`, `attempt`, or `record`. Required when a scanned or eligible count is supplied. |
| `gapCode` | Optional worker-allowlisted token |

Use a single writer for each collector, scope and lane stream. Emit distinct `observedMs` values for different snapshots within that stream. Backfill snapshots use the current observation clock even if their source watermarks are historical. Loki indexes these envelopes in one health stream. Its normal out-of-order acceptance window applies to delayed snapshots across all writers. Replaying the identical snapshot preserves its selection and does not advance its time. Replay outside the acceptance window requires an isolated rebuild or a separate operator-controlled migration.

The Alloy module projects the status envelope fields, guards their wire types and routes them over OTLP with `observedMs` as Loki's event time. Source clocks and counts stay in the JSON body. Loki queries retrieve the newest encoded envelope in each series in the dashboard time range, keeping all fields from that one snapshot. Grafana formats the fields and displays the reported values. Source coverage and gap decisions belong to the producing workers and their Bend2 policies.
