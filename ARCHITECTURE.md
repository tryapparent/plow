# Plow architecture

Plow helps developers understand what coding agents did, where their time went, and which runs or tool executions merit investigation. [AGENTS.md](AGENTS.md#ownership) defines the ownership model for the ETL migration.

## Target ownership

| Root | Responsibility | Current implementation paths on main |
| --- | --- | --- |
| `extract/` | Alloy collection and routing, Loki source evidence, harness/T3/GitHub adapters, and syntax decoding | [`extract/`](extract/README.md), established readers in [`extract/readers/`](extract/readers/README.md), Extract-owned [legacy Alloy](extract/enablement/deploy/alloy.compose.yaml) and [legacy GitHub](extract/readers/github/enablement/legacy.compose.yaml) service definitions, and the shared telemetry services in [`platform/legacy/`](platform/legacy/README.md) |
| `transform/` | Bend2 evidence identity, pairing, classification, coverage, and runtime ranking | [`transform/`](transform/README.md) and the [existing analysis CLI](transform/cli/README.md) |
| `load/` | PostgreSQL writes, migrations, and transactional publication of execution records and snapshots | [PostgreSQL publication and read interface](load/README.md) |
| `dashboard/` | Grafana views, datasources, provisioning, access, and drill-down | [Time and Tokens, Plow health, and drill-downs](dashboard/README.md) and [protected Grafana access](dashboard/access/README.md) |
| `public/` | The public site, its assets, and delivery | [Public packaging, Caddy deployment, and verification](public/enablement/README.md) |
| `platform/` | Shared Restate runtime, stage wiring, assembled Compose stack, and end-to-end verification | [Restate and ETL Compose assembly](platform/README.md), [legacy Compose](platform/legacy/compose.yaml), and [`platform/enablement/verification/`](platform/enablement/verification/) |

Each value stream owns its tests and its build, CI, deployment, and verification entry points under `enablement/`. Keep interfaces beside the code that provides them. Platform assembles those interfaces. The repository-root `compose.yaml` runs the standalone stack with [automatic initialization and a persistent spool](platform/self-host/README.md). Use `docker compose -f platform/legacy/compose.yaml` for the legacy stack. Retain the pinned release directory and its entry point for rollback.

Platform owns the shared repository checks and changed-path planner used by Git hooks and CI. Each stream declares the cross-stream inputs to its verifier in its own `enablement/verification.json`. Changes to declared stage interfaces, deployment inputs, and assembly wiring select their consumers. [Verification routing](platform/enablement/git/README.md#push-hook)

## Current data flow

```text
Harness receipts, T3 evidence, GitHub CI → Alloy → Loki
Live Codex OTLP spans                 → Alloy → Tempo
Collector diagnostics                 → Alloy → Mimir

Grafana / Grafana MCP → PostgreSQL published views
Plow health           → Loki collector reports
```

Restate publishes linked T3, Codex, and GitHub Actions intervals to PostgreSQL. A separate hourly invocation reads GitHub merge evidence and publishes daily PR cycle time percentiles and sample counts. Thread Details reads the prepared intervals for one scoped thread. The Grafana datasource encodes those intervals as OTLP for the native Tempo panel.

## Removing the live T3 dependency

The Codex path identifies a PR by its canonical GitHub repository and number. A successful creation call records the creating thread as `codex:<installation>:<native-thread-id>`. The GitHub collector supplies an independent merge receipt. A unique creator wins over a general association. Distinct creator claims stay ambiguous. An observed native root turn supplies the start, and paired turns bound attributable usage. Historical T3 keeps its scoped keys, retained receipts, and original links. [Codex creation and replay](extract/README.md#pull-request-cycle-evidence)

| Surface | Evidence required for cutover |
| --- | --- |
| PR links, cycle and spend | Use the explicit Codex creation receipt from each supported creation path. At a shared cutoff, compare the same GitHub merges by repository and PR number. Verify exact owner, start, merge, spend and price coverage. Keep ambiguous and unlinked rows in the denominator. A Codex gap with unknown trigger keeps raw elapsed time and spend evidence. It leaves human wait and adjusted phase time unavailable. |
| Thread Details and Time and Tokens | Follow the PR to its exact run in Grafana. Verify source receipt replay, terminal statuses, sampled active state, screened title, tool nesting and exact-run cost. Check an existing T3 link against retained data after live capture is disabled in the candidate. |
| Human, CI and other waits | Compare known trigger reasons and clock boundaries. Capture human submission provenance separately from a gap between turns. Exact GitHub check linkage needs the repository, PR, head and wait bounds. Check pending and resolved approval, CI success and failure, scheduled requests and handoffs where those states occur. |
| Viewer API and MCP | Replay the saved queries and session decision for covered, partial, missing and conflicting evidence. Compare both publication cutoffs and follow decisive source links. |
| Merge-triggered Plow | Prove admission and completion at the replacement destination for the same replay-keyed batch. Preserve the existing repository activation clock, remainder and score gate. A lost response or replay must resolve to the original batch execution. [Current dispatch contract](platform/runtime/merge-trigger.md) |

A read-only Codex App Server client samples names and status on an existing local Unix socket. It records an exact active root turn witness when the metadata and latest turn summary support it. An independent coverage receipt distinguishes an empty loaded inventory from a disconnected or incomplete read. [Codex thread observation](extract/README.md#codex-thread-observation)

For inter-turn wait attribution, a trusted client can record the submitting actor and new turn ID without storing input text. A prompt event alone establishes submission and turn identity, while actor provenance determines whether Plow can exclude the wait. [Codex App Server thread events](https://learn.chatgpt.com/docs/app-server#track-thread-status-changes) [Codex prompt hook inputs](https://learn.chatgpt.com/docs/hooks#userpromptsubmit)

Run the candidate with Codex and GitHub sources only, including a separate replay of retained T3 historical links. For a live pilot, collect the native receipts for the same merge cohort as the current publication. Compare per-PR ownership and metric completeness before comparing aggregate values, and inspect every owner or coverage change. Use isolated publications during the comparison so the existing schedule and merge trigger have one active owner. Switch live capture and delivery independently after their respective proofs pass. Keep the existing checkpoints, Restate journal and source data available for rollback and historical readback.

## Target ETL data flow

```text
Sources → Extract / Alloy → Loki evidence
                               │
               acknowledged write and source reference
                               ↓
                  Platform / Restate invocation
                               │ reads the referenced Loki evidence
                               ↓
                     Transform / Bend2
                               │ execution facts, ranking, coverage
                               ↓
                  Load / PostgreSQL publication
                               │ read-only queries
                               ↓
                           Dashboard
```

The Restate handler uses a bounded Loki reference and retries if the acknowledged evidence is temporarily unavailable. The [Extract readback interface](extract/README.md#evidence-readback) supplies exact references, and a replayable scan reconciles missed triggers. Tree-sitter supplies syntax facts when needed. Bend2 decides which actions and clocks the evidence supports. Alloy sends native traces to Tempo and collector diagnostics to Mimir. Plow’s prepared views use source evidence for run timing and attribution. They have no dependency on host CPU or memory samples.

Load publishes a snapshot with its source cutoff, coverage, and policy revision in one transaction. Stable execution identities make repeated publication safe. Time and Tokens uses scheduled critical-path, timeline and spend publications, and reads screened titles from the separate thread observation read model. Historical rankings and Overview are retained for saved queries and on-demand replay. Grafana opens execution evidence through source references.

The first ranking shows the top three categories by **cumulative observed tool runtime in the last 24 hours**, with execution count and share of all observed active threads. Distinct concurrent invocations contribute their own runtime. Select one supported timing level per execution to avoid counting an outer wrapper and its children for the same work. Unknown clocks, conflicting evidence, and unavailable source coverage remain visible. Individual commands in a compound shell keep their measured durations unknown until separate timing evidence exists. Transform v1 reports labeled sequential and parallel estimates separately when execution evidence confirms the child occurrences.

## Glossary

| Term | Meaning |
| --- | --- |
| Codex rollout | The event log of a Codex session. |
| Source evidence | An observed record from an input such as a Codex rollout, T3 log, or GitHub workflow. |
| Source reference | A locator for reading a specific source record again. |
| Tool envelope | The interval between an observed tool request and its result when both clocks are known. |
| Coverage | Which sources and time windows the analysis could observe, including gaps. |
| Ranking snapshot | A published ranking tied to a source cutoff, coverage, and policy revision. |

## Evidence and verification

Preserve source IDs and clocks through each stage. Keep high-cardinality IDs in Loki structured metadata or record bodies. Follow the [evidence and privacy rules](AGENTS.md#evidence-and-privacy) for local analysis, private runtime data, and any shared output.

The [legacy loopback verification guide](platform/legacy/README.md) covers the existing Compose stack. Platform CI runs [protected Grafana access against the legacy assembly and Thread Details against the ETL assembly](platform/enablement/verification.json) using Dashboard-owned assertions. The [Platform ETL check](platform/README.md#verify-on-loopback) exercises synthetic evidence through Loki, Restate, Bend2, PostgreSQL, and Grafana. It verifies duplicate replay, a missed trigger, retry after an ambiguous publication, and Compose reapplication. Treat implementation in a candidate, merge, rollout, and verified access as separate milestones.
