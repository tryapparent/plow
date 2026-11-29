# Plow architecture

Plow helps developers understand what coding agents did, where their time went, and which runs or tool executions merit investigation. [AGENTS.md](AGENTS.md#ownership) defines the ownership model for the ETL migration.

## Target ownership

| Root | Responsibility | Current implementation paths on main |
| --- | --- | --- |
| `extract/` | Alloy collection and routing, Loki source evidence, Codex/T3/GitHub adapters, and syntax decoding | [`extract/`](extract/README.md), established readers in [`extract/readers/`](extract/readers/README.md), and the telemetry services in [`infra/lgtm/`](infra/lgtm/README.md) |
| `transform/` | Bend2 evidence identity, pairing, classification, coverage, and runtime ranking | [`transform/`](transform/README.md) and the [existing analysis CLI](analyze/policy/README.md) |
| `load/` | PostgreSQL writes, migrations, and transactional publication of execution records and snapshots | [PostgreSQL publication and read interface](load/README.md) |
| `dashboard/` | Grafana views, datasources, provisioning, access, and drill-down | [runtime ranking candidate](dashboard/README.md), [legacy Grafana views](dashboard/legacy/README.md), [Grafana SDK datasource](dashboard/datasource/README.md), and [`dashboard/access/`](dashboard/access/README.md) |
| `public/` | The public site, its assets, and delivery | [Public packaging, Caddy deployment, and verification](public/enablement/README.md) |
| `platform/` | Shared Restate runtime, stage wiring, assembled Compose stack, and end-to-end verification | [Restate and ETL Compose assembly](platform/README.md), [legacy root Compose](compose.yaml), and [`platform/verification/`](platform/verification/) |

Each value stream owns its tests and its build, CI, deployment, and verification entry points under `enablement/`. Keep interfaces beside the code that provides them. Platform assembles those interfaces. Move legacy paths with their callers, tests, mounts, and path checks. Retire root `infra/` once its consumers have moved. Keep existing entry points usable during the migration.

Git hooks and CI use the same changed-path policy to select the owner verification entry points. Changes to published stage interfaces, shared deployment inputs, or assembly wiring also select the affected consumers or Platform's end-to-end check. [Verification routing](tooling/README.md#push-hook)

## Current data flow

```text
Codex rollouts, T3 evidence, GitHub CI → Alloy → Loki
Live Codex OTLP spans                 → Alloy → Tempo
Host and collector metrics            → Alloy → Mimir

Grafana / Grafana MCP → Plow datasource → bounded evidence reads → Bend2 → results
```

The [Activity dashboard](dashboard/legacy/README.md#activity) shows run, tool, and CI timing. The [historical run policy](analyze/policy/README.md) pairs Codex tool requests and results and preserves missing or ambiguous endpoints. The optional Activity refresh publishes prepared summaries to Loki. The [Most-read files panel](dashboard/legacy/README.md#activity) uses structured T3 provider-log evidence when the local receiver is configured. The [Codex trace view](dashboard/legacy/traces.md) reads native OTLP spans from Tempo.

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

The Restate handler uses a bounded Loki reference and retries if the acknowledged evidence is temporarily unavailable. The [Extract readback interface](extract/README.md#evidence-readback) supplies exact references, and a replayable scan reconciles missed triggers. Tree-sitter supplies syntax facts when needed. Bend2 decides which actions and clocks the evidence supports. Tempo supplies native trace detail, and Mimir can supply context when the execution host is verified.

Load publishes a snapshot with its source cutoff, coverage, and policy revision in one transaction. Stable execution identities make repeated publication safe. Refresh rolling snapshots when new evidence arrives and as records age out. Grafana reads the prepared ranking and opens execution evidence through source references.

The first ranking shows the top three categories by **cumulative observed tool runtime in the last 24 hours**, with execution count and share of all observed active threads. Distinct concurrent invocations contribute their own runtime. Select one supported timing level per execution to avoid counting an outer wrapper and its children for the same work. Unknown clocks, conflicting evidence, and unavailable source coverage remain visible. Individual commands in a compound shell keep their measured durations unknown until separate timing evidence exists. Transform v1 reports labeled sequential and parallel estimates separately when execution evidence confirms the child occurrences.

## Evidence and verification

Preserve source IDs and clocks through each stage. Keep high-cardinality IDs in Loki structured metadata or record bodies. Follow the [evidence and privacy rules](AGENTS.md#evidence-and-privacy) for local analysis, private runtime data, and any shared output.

The [legacy loopback verification guide](infra/lgtm/README.md) covers the existing Compose stack. The [Platform ETL check](platform/README.md#verify-on-loopback) exercises synthetic evidence through Loki, Restate, Bend2, PostgreSQL, and Grafana. It verifies duplicate replay, a missed trigger, retry after an ambiguous publication, and Compose reapplication. Treat implementation in a candidate, merge, rollout, and verified access as separate milestones.
