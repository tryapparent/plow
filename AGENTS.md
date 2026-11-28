# Plow agent instructions

Plow is a public MIT-licensed project for observing how coding-agent work reaches users.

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

Alloy writes source evidence to Loki. Restate triggers processing from a source reference after the write is acknowledged. The handler reads the evidence, invokes Bend2, and passes prepared facts to Load. PostgreSQL publishes executions and ranking snapshots for read-only Grafana queries. Preserve source identities, clocks, and coverage through the handoffs. Tempo and Mimir continue to provide traces and host metrics.

Each stream owns tests next to its code and its build, CI, deploy, and `verify.sh` entry points under `enablement/`. Record user-facing verification recipes in `enablement/verification.json`. Keep root CI workflows thin and route them to owner entry points. Keep the Restate SDK, database driver, and syntax decoder outside `transform/`. All authored transformation code is Bend2.

Do not write new unit tests. Verify changes through the real entry points using integration checks and synthetic evidence where needed.

The existing [collection](collect/README.md), [analysis](analyze/policy/README.md), [dashboard](grafana/README.md), and [Compose](infra/lgtm/README.md) paths serve current entry points during migration. Move each capability with its callers, tests, deployment inputs, and path checks. Update the [architecture](ARCHITECTURE.md) as the layout lands. Use owner-local deployment files and `platform/` for shared runtime wiring. Retire root `infra/` after its consumers have moved.

## Infrastructure as code

- Define all Plow infrastructure in version-controlled code and configuration. Cover services and containers, systemd units and timers, deployment workflows, runtime configuration schemas, persistent storage, networking, DNS, TLS, access policies, and monitoring. Use the tooling appropriate to each component, including tracked systemd units for host services and Compose for services deployed through Compose.
- Keep a single version-controlled source of truth for each component. Provision, update, and roll back through the tracked entry points. Host files and provider settings must be reproducible from those definitions and documented environment inputs. Apply authorized external changes from code even when a provider requires a separate apply step.
- Declare required secret references, environment inputs, and storage locations in code. Inject real secrets and environment-specific private values at deployment time. Keep credentials, private values, and runtime data out of Git.
- When changing existing infrastructure, bring any manual configuration needed for that change under version control before calling the work complete. For new or changed infrastructure, verify the tracked definition on a clean target or isolated candidate and check that reapplying it converges without duplicate resources or data loss.

## Plow hosting

- Keep Grafana prototype checks on loopback.

## Bend2 is the implementation language

- Use Bend2 by default for authored code. Implement all Plow product behavior in Bend2. This includes pairing, correlation, filtering, classification, validation of evidence, state updates, selection and ranking, attribution, and metric calculations. Apply this rule to new code and migrate the complete decision when changing existing behavior.
- Keep host code to external I/O, foreign-format decoding and encoding, compiler wiring, and the Grafana SDK. Make domain decisions in Bend2.
- If the pinned compiler or runtime blocks a required Bend2 implementation, record the exact limitation and affected behavior. Get an explicit scope decision before adding a host-language implementation of that product behavior.
- Keep non-Bend host and tooling exceptions in the [exact-path registry](.githooks/bend-exceptions.json). New exceptions require an explicit decision and a concrete reason. The commit and push hooks check new paths.
- Review every changed host branch for misplaced product decisions. Exercise the compiled Bend2 code through the real entry point before claiming completion. Keep generated modules out of Git.

## Evidence and privacy

- Treat thread start, merge, landed CI success, publication, and verified access as distinct facts. Shipping requires evidence for the intended surface and an explicit delivery mapping. Preserve partial coverage and unknown clocks.
- Keep elapsed delivery time, hosted queue, hosted execution, tool envelopes, and observed processes distinct. Preserve overlaps and parent/child spans.
- Local-only Plow collection, storage, and analysis may retain and display the source fields a feature needs, including actual file paths, tool names, and arguments. Treat existing collector allowlists and redaction as implementation choices that may be revised for local use. Apply disclosure controls at the boundary where data is shared or exported.
- Use bounded, read-only source requests. Commit synthetic fixtures only. Keep real imports, raw prompts, outputs, private identifiers and links, local paths, and credentials out of Git and public artifacts.
- Keep imports repeatable and document provenance, coverage, and failure behavior. Check the replay and the relevant partial-data case when changing an import or join.

## Directory width

Keep at most ten immediate files and ten immediate subdirectories in each affected first-party directory. The [hook documentation](CONTRIBUTING.md#commit-hook) defines the limited exclusions and root allowances.

## Comments

Put explanations in visible Markdown documentation. Staged code and configuration may retain or remove existing lexical comments. Adding, editing, or duplicating a comment is rejected by the [commit hook](CONTRIBUTING.md#commit-hook).

## Verification and delivery

- Verify the changed entry point. Plow's dashboard is desktop-only for design and acceptance. Review the actual build at representative desktop widths, in affected themes, and with relevant keyboard paths and data states. Skip phone and mobile-width layout work and verification unless explicitly requested. Use the approved design reference when available.
- Record the exact commands and evidence for the change and state any gaps.
- Assigned Plow implementation work includes standing authorization to merge its eligible PRs and let the existing automatic Clanker rollout proceed. Treat a draft PR as a checkpoint, follow checks and review, resolve in-scope blockers, and finish after verifying the merge and applicable rollout. Proceed without asking for separate merge or routine rollout confirmation.
- New production services, manual deployments outside the existing release process, source-side instrumentation, and spend require separate authorization.
- Honor explicit draft-only requests, merge holds, and required approvals. When T3 requires a PR watch, register it and yield. Resume the merge work when the watch reports an update.
- Follow [CONTRIBUTING.md](CONTRIBUTING.md) for review and publication.
