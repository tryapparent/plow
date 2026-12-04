# Plow agent instructions

Plow is a public MIT-licensed project for observing how coding-agent work reaches users.

## Architecture

- Alloy collects existing Codex, T3, and GitHub evidence into Loki. Tempo holds traces, and Mimir holds host and collector metrics.
- Grafana and Grafana MCP read prepared execution and ranking data from PostgreSQL. Plow health also reads collector reports from Loki.
- The ETL target is **Loki → Restate → Bend2 → PostgreSQL → Grafana**. Restate starts from an acknowledged Loki write, coordinates retries, and passes Bend2’s results to Load for replay-safe publication. Grafana reads prepared results.

See [Architecture](ARCHITECTURE.md) for the current paths and the migration.

## Glossary

| Term | Meaning |
| --- | --- |
| Codex rollout | The event log of a Codex session. |
| Source evidence | An observed record from an input such as a Codex rollout, T3 log, or GitHub workflow. |
| Source reference | A locator for reading a specific source record again. |
| Tool envelope | The interval between an observed tool request and its result when both clocks are known. |
| Coverage | Which sources and time windows the analysis could observe, including gaps. |
| Ranking snapshot | A published ranking tied to a source cutoff, coverage, and policy revision. |

## Ownership

Plow delivers agent observability through five value streams. The following roots are the target for new work and the staged migration of existing capabilities.

| Root | Owns |
| --- | --- |
| `extract/` | Alloy collection and routing, Loki source evidence, Codex/T3/GitHub adapters, and foreign-format syntax decoding. Prefer native Alloy receivers. Keep custom readers focused on unsupported protocols and formats. |
| `transform/` | Bend2 modules for evidence identity, pairing, classification, coverage, and runtime rankings. Keep the modules and their input and output shapes together. |
| `load/` | PostgreSQL execution records and ranking snapshots, migrations, transactional publication, and replay-safe writes. |
| `dashboard/` | Grafana panels, datasources, provisioning, access, and run drill-down. Use native Grafana controls and read prepared results for ETL views. |
| `public/` | The public site, its assets, and its delivery. |
| `platform/` | Shared Restate runtime, handoffs between stage entry points, assembled Compose stack, and end-to-end integration checks. |

Keep stage interfaces beside the code that provides them. Use published stage interfaces for cross-stream access. Platform coordinates stage calls and retries. The streams own their domain decisions and data.

Each stream owns tests next to its code and its build, CI, deploy, and `verify.sh` entry points under `enablement/`. Keep root CI workflows thin and route them to owner entry points. Keep the Restate SDK, database driver, and syntax decoder outside `transform/`. All authored transformation code is Bend2.

Do not write new unit tests. Verify changes through the real entry points using integration checks and synthetic evidence where needed.

Put new capabilities in their owning directories and enable them by default. Fixes can stay in the [legacy paths](ARCHITECTURE.md#target-ownership) without requiring a move in the same PR. When moving a capability, carry its callers, tests, deployment inputs, and path checks. Update [Architecture](ARCHITECTURE.md) as the layout lands. Use owner-local deployment files and `platform/` for shared wiring. Retire root `infra/` after its consumers have moved.

## Feature maps

Read the owning stream’s `features.json` before changing or verifying a feature. Use its names to identify the affected behavior, follow the entry point, and check the expected result with the linked verification. Describe features from a user’s or operator’s perspective. Update the map in the same PR when a feature is added, changed, renamed, or removed.

[Extract](extract/features.json) · [Transform](transform/features.json) · [Load](load/features.json) · [Dashboard](dashboard/features.json) · [Public](public/features.json) · [Platform](platform/features.json).

## Infrastructure as code

- Define all Plow infrastructure in version-controlled code and configuration. Cover services and containers, systemd units and timers, deployment workflows, runtime configuration schemas, persistent storage, networking, DNS, TLS, access policies, and monitoring. Use the tooling appropriate to each component, including tracked systemd units for host services and Compose for services deployed through Compose.
- Keep a single version-controlled source of truth for each component. Provision, update, and roll back through the tracked entry points. Host files and provider settings must be reproducible from those definitions and documented environment inputs. Apply authorized external changes from code even when a provider requires a separate apply step.
- Declare required secret references, environment inputs, and storage locations in code. Inject real secrets and environment-specific private values at deployment time. Keep credentials, private values, and runtime data out of Git.
- When changing existing infrastructure, bring any manual configuration needed for that change under version control before calling the work complete. For new or changed infrastructure, verify the tracked definition on a clean target or isolated candidate and check that reapplying it converges without duplicate resources or data loss.

## Plow hosting

- Keep Grafana prototype checks on loopback.

## Grafana panels

- Use visualizations for human-facing Grafana panels. Use tables or lists only when the panel requirements explicitly call for them. Choose the visualization for the reader's question and use the `chart-selection` skill when available.
- Preserve structured query results for Grafana MCP and exact evidence access. Agent-friendly rows can remain the datasource output while the panel renders a visualization for people.

## Bend2 is the implementation language

Write Bend2 as pure, typed transformations, with I/O at the edges and ownership arranged so independent branches can work on their own data. Use explicit parallel calls to split heavy work into roughly balanced chunks, compile to the native backend to run those chunks across CPU cores, and combine the results deterministically. For Plow’s traces, decode compact records, resolve shared ownership and conflicts, then pair independent groups in parallel while preserving the same output.

- Implement in Bend2 wherever possible. This includes pairing, correlation, filtering, classification, validation of evidence, state updates, selection and ranking, attribution, and metric calculations. Apply this rule to new code and migrate the complete decision when changing existing behavior.
- Keep host code to external I/O, foreign-format decoding and encoding, compiler wiring, and the Grafana SDK. Make domain decisions in Bend2.
- Use another language only when Bend2 cannot implement the requirement. Record the specific limitation beside the owning code. Git hooks warn when changed implementation files use another language.
- Review every changed host branch for misplaced product decisions. Exercise the compiled Bend2 code through the real entry point before claiming completion. Keep generated modules out of Git.

## Evidence and privacy

- Treat thread start, merge, landed CI success, publication, and verified access as distinct facts. Shipping requires evidence for the intended surface and an explicit delivery mapping. Preserve partial coverage and unknown clocks.
- Keep elapsed delivery time, hosted queue, hosted execution, tool envelopes, and observed processes distinct. Preserve overlaps and parent/child spans.
- Plow aggregates data the user already has access to. Use bounded, read-only source requests. Redact passwords and tokens before storing evidence and preserve other run details. Give the user and explicitly trusted teammates full run details by default. Users decide what to share outside Plow.
- Commit synthetic fixtures only. Keep real run data and credentials out of the public repository.
- Keep imports repeatable and document provenance, coverage, and failure behavior. Check the replay and the relevant partial-data case when changing an import or join.

## Directory width

Keep at most ten immediate files and ten immediate subdirectories in each affected first-party directory. The [hook documentation](platform/enablement/git/README.md#commit-hook) defines the limited exclusions and root allowances.

## Architectural rationale

Document architectural decisions and their rationale in visible Markdown alongside the affected code. Check this convention during review.

## Definition of Done

On Clanker, run CPU-heavy local builds, test suites, and pushes whose pre-push hooks run those suites through `/home/simon/.local/bin/t3-build`. Wrap the outer command once. For a guarded push, run `t3-build -- bash platform/enablement/git/transport/push.sh` with the usual push arguments and leave the hooks enabled. While the runner is at capacity, wait for admission.

For a finite local command such as a guarded push or dashboard proof, keep one command session until it reports an exit status. When no independent work remains, use the host's supported bounded wait on that session to reduce model turns. Send verbose output to a private job log and read it when the outcome or an actionable failure calls for it. Inspect the terminal exit status and the required verification evidence before advancing.

In T3 Code with Codex, resume an `exec_command` session with empty-input `write_stdin` and an explicit `yield_time_ms` of up to 60,000 ms, subject to the task deadline. Give the outer `functions.exec` call a matching wait budget. If it returns a cell ID, resume that cell with `functions.wait` using a matching wait budget. If the result still has a process session ID, continue waiting on that same session.

- Verify the changed entry point. Record the commands, evidence, and any gaps. When user-facing behavior changes, update the owning stream’s `enablement/verification.json` in the same PR with reproduction steps and the expected result.
- For dashboard changes, inspect the actual build at representative desktop widths, in affected themes, and with relevant keyboard paths and data states. Use the approved design reference when available. Include a screenshot in the handoff. Phone and mobile-width checks apply only when requested.
- Merge the eligible PR and confirm CI passed on the exact commit landed on `main`.
- Ship the change to the intended user surface through its normal delivery path. Confirm delivery from CI/CD when the change requires a rollout. Link the passing CI run, delivery evidence when applicable, and the relevant verification recipe in the handoff.

Assigned implementation work authorizes merging eligible PRs and the existing automatic Clanker rollout. Follow checks and review, and resolve in-scope blockers. Issue links and PR keywords such as `Closes` and `Refs` are optional.

- New production services, manual deployments outside the existing release process, source-side instrumentation, and spend require separate authorization.
- Honor explicit draft-only requests, merge holds, and required approvals. When T3 requires a PR watch, register it and yield. Resume the merge work when the watch reports an update.
