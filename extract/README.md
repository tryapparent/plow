# Extract

Alloy owns file positions, provider-log decoding, OTLP routing and durable Loki export. The [established capture commands](../collect/README.md) stage the normalized Codex, T3 and GitHub records for those receivers. The Codex file and archive reader and T3 and GitHub clients cover source formats and protocols that Alloy does not read directly. The mounted Alloy paths moved under this directory. The entry point, component names, receivers, queue, tenant, volumes and legacy source commands retain their existing identities.

## Evidence readback

[The public Extract module](loki.ts) exports `discover(window, endpoint)` and `read({ ...window, reference? }, endpoint)`. The endpoint takes an HTTP(S) `origin` and a single Loki `tenant`. A window takes decimal-string `startNs` and `endNs` and covers the half-open indexed-time interval `[startNs, endNs)`, up to eight days. Use smaller windows for dense streams. The module requests categorized Loki labels so indexed stream labels and structured metadata remain distinct.

| Indexed `plow_source` | Stored evidence |
| --- | --- |
| `codex_history` | Rollout tool call and result envelopes with native call and session IDs and source clocks, through live file following or retained archive replay. |
| `t3` | The single-run reader's native T3 run and verified session binding. |
| `t3_history` | Run revisions, operation envelopes, PR links and source coverage from the bounded native T3 API. |
| `t3_file_actions` | Provider command lifecycle frames with thread, turn and item IDs, structured actions and native item clocks. The provider log clock supplies indexed time when the item clock is unavailable. |
| `github_history` | The [GitHub collector's](../collect/github/README.md) scoped workflow, attempt and pull request evidence. Records with unknown source clocks retain null and use Alloy's observation clock for indexing. |

Collector health remains on its separate tenant, and Codex live spans and retained trace replay continue through Tempo. Source windows describe acknowledged Loki entries. They cannot establish which native events were never emitted, retained or collected. The original record, clock fields and available structured metadata determine what the caller can infer about provenance and coverage.

`discover` returns `{references, partial}`. A version-one reference contains `version`, `labels` (including `plow_source`), `timestampNs`, and `lineSha256` over the UTF-8 Loki line. `validReference(value)` validates the wire shape. Labels are sorted when computing the idempotency key. Exact redelivery within one tenant converges even when label order or Loki observation metadata differs. Native event IDs live in the source records, where Transform can reconcile copies with different indexed clocks, revisions or encodings. The Loki endpoint and tenant come from the single-tenant runtime configuration.

`read` returns `{evidence, partial, referenceFound?}`. Each evidence row contains `reference`, the decoded JSON object as `record`, `metadata`, and optional `syntax`. The reader checks an exact reference independently when it falls outside the context window or the context scan did not return it. `referenceFound` reports wire-level presence, including presence of a line with invalid JSON. A non-object or unparseable line is omitted and makes the read partial. A well-formed but incomplete object passes through for Bend2 to interpret. If a query exhausts its page or byte budget, or more entries share an indexed nanosecond than the bounded exact query can verify, the adapter returns available evidence with `partial: true`. HTTP and envelope errors fail the operation so callers can retry. These interfaces perform transport and syntax work. Bend2 owns evidence identity, interpretation, attribution and coverage.

## Submission and replay

After a positive Loki readback, [the handoff](handoff.ts) sends the reference to `POST /PlowEtl/source/send` with its stable `Idempotency-Key`. The HTTP success is Restate admission. The handler owns processing completion. File positions and the Alloy sending queue establish earlier transport checkpoints.

Use the same command for a recent interval, an interrupted interval, or an older retained interval. Supply decimal nanosecond bounds and private candidate endpoints.

```sh
PLOW_LOKI_ORIGIN=http://127.0.0.1:3100 \
PLOW_LOKI_TENANT=plow-fixture \
PLOW_RESTATE_INGRESS=http://127.0.0.1:8080 \
  node extract/handoff.ts START_NS END_NS
```

The command reports counts and exits nonzero if any submission fails or the discovery is partial. Replay the same window after admission recovers. Narrow capped windows before retrying. A long outage or newly imported old events require rescanning their indexed event time, which can precede the wall-clock arrival by days. Loki is the durable recovery input while the entries are retained. Platform owns scheduled sweeps, Restate registration and downstream replay safety after an ingress idempotency key expires.

## Bash syntax facts

In a private loopback candidate with a read-only provider log mount, `PLOW_T3_RETAIN_COMMAND=true` carries the command string already present in the Codex provider frame into the local Loki record. The default keeps the existing projection with structured command actions. The opt-in may retain secrets embedded in shell text. Keep the data on the private candidate. Reapplying the collector keeps file positions, so a changed projection does not backfill previously consumed files.

[The syntax decoder](syntax.ts) uses the pinned Tree-sitter Bash grammar. Its preorder node list includes named nodes and grammar tokens. Parent indexes are zero-based with `-1` at the root. Start and exclusive end offsets are UTF-16 code-unit offsets into the original string. Leaf text is copied as observed. A parse error is preserved in `hasError`. If the source text is absent or exceeds the parser's input or node limits, syntax is absent. Syntax describes how Bash grammar parses the observed command. It supplies no evidence about the actual shell, which branches ran, or per-command durations.

## Verify

```sh
npm ci --ignore-scripts
bash extract/enablement/verify.sh
bash infra/lgtm/check.sh
```

The [Extract verification](enablement/verification.json) starts pinned Alloy and Loki in a dedicated loopback Compose project and uses a synthetic HTTP implementation of the Restate ingress contract. It exercises the CLI, retained replay and duplicate admission keys, live arrivals, malformed rows, missing clocks, native identity, parser errors and pagination. The separate legacy check exercises the existing downstream Grafana entry point. Platform verifies Restate durability and the assembled ETL path.
