# GitHub evidence collection

Run the Node 22.18+ producer with a separate fine-grained token or externally rotated installation token for each repository. Grant **Pull requests: read** and **Actions: read** on that repository. The producer issues authenticated GETs to the fixed GitHub API origin. The optional loopback HTTP origin is for synthetic verification. Requests never follow redirects or API-supplied URLs. Link headers supply page numbers only.

| Environment input | Value |
| --- | --- |
| PLOW_GITHUB_REPOSITORIES | Required comma-separated alias=owner/repo pairs. Up to 16 unique repositories and aliases. Repository is normalized to lowercase. Aliases start with a lowercase letter or digit and may contain up to 48 lowercase letters, digits, underscores or hyphens. |
| PLOW_GITHUB_CREDENTIAL_LAYOUT | Set to `per-alias` to use one credential file per alias. The default `legacy` layout supports the existing single-repository setup. |
| PLOW_GITHUB_CREDENTIAL_DIR | Absolute directory path for the per-alias layout. Each configured alias reads `github-read-<alias>` from this directory. |
| PLOW_GITHUB_READ_TOKEN_FILE | Single credential path required by the legacy layout. |
| PLOW_GITHUB_ACTIONS_SINCE | Required default Actions history floor as a UTC timestamp. Keep it stable for an existing checkpoint. |
| PLOW_GITHUB_ACTIONS_SINCE_BY_ALIAS | Optional JSON object mapping a configured alias to its own inclusive Actions history floor. Set it before adding a repository and keep it stable with its checkpoint. Both bounds also apply to reconciliation. PR backfill covers the visible list. |
| PLOW_GITHUB_STATE | Private durable state, default /state/github. Contains checkpoint, write-ahead batch, staged IDs and terminal receipts. |
| PLOW_SPOOL | Private shared spool root, default /spool. Keep its github subdirectory mode 0700. Configure ownership for this producer to write to the shared health subdirectory as well. |
| PLOW_GITHUB_JOB_NAMES | Optional JSON array of up to 512 reviewed names for repositories outside `tryapparent/plow` and `tryapparent/apparent`. Defaults to verify, build, test, lint, release and checks. Unapproved names become Other jobs. Keep the list stable with existing terminal receipts. |
| PLOW_GITHUB_MAX_STEPS | Optional work budget, default 40 operations per cycle, range 1–256. |
| PLOW_GITHUB_MAX_REQUESTS | Optional request budget, default 160 per cycle, range 24–512. |
| PLOW_BEND_BUNDLE | Path to the pinned compiler bundle produced by npm run hooks:install. Mount read-only in the runtime for offline compilation. |
| PLOW_GITHUB_ORIGIN | Defaults to https://api.github.com. The only override allowed is plain HTTP on 127.0.0.1. |

Keep one writer per state root and use distinct aliases across instances. Pre-create state, spool and credential directories with private permissions. Use the tracked entry point from a read-only checkout. Mount state and spool writable by the runtime user. Mount the compiler and credential directory read-only. Each credential must be a regular file owned by the worker's effective UID with mode 0400 or 0600 and a maximum size of 4 KiB. Symlinks are rejected. The worker reopens each file at the start of every cycle, so the credential provider can rotate it with an atomic rename in the mounted directory.

```sh
flock -n -F "$PLOW_GITHUB_STATE/writer.lock" node extract/readers/github/main.ts
```

Run with `--once` for one bounded cycle. It returns an error after writing health if every configured credential is unreadable. The continuous process yields 15 seconds between cycles. Requests have an 8 MiB body cap, a 10-second timeout and a shared two-minute cycle deadline. Each alias uses only its configured credential. An unreadable credential or denied API request affects the failing repository while other aliases continue to run. Rate limits suspend requests only for the affected repository, including across restarts. A rotated credential resumes when the relevant retry time arrives.

## Inventory and checkpoints

- PR history starts at the last ascending creation page and walks backward. Recent additions append at the tail. Each page verifies its boundary against the newer page and restarts discovery when the boundary moves. Live PRs independently scan recent updates with a delayed upper watermark and a two-minute overlap.
- Both PR scans page over all states to keep checkpoint boundaries stable and discover PRs that merge later. Bend2 stages only PRs with a confirmed merge clock because PR cycle time and spend consume merges. Open and closed-unmerged rows still inform scan progress. Existing merged receipts retain their identities, and retained spool batches and Loki records remain available for replay.
- Actions live rechecks a rolling day for recent reruns and uses its last successful upper watermark with overlap to bridge a longer gap. Historical Actions scans newest-first in disjoint creation windows of up to seven days. A result at GitHub's 1,000-result ceiling splits the window, newer half first. A capped one-second window remains a coverage gap while older windows drain. Action sweeps renew six hours after inventory exhaustion to discover reruns of older runs within the configured floor. GitHub's creation query does not expose a global rerun update cursor.
- Each queued run drains exact attempts from latest through first. The producer compares exact attempt metadata around a bounded, paginated job inventory. A job without an attempt field binds through its exact-attempt endpoint only when run ID and SHA match. A terminal attempt receives a durable receipt after staging evidence from its terminal job inventory. Active, unreadable or capped attempts remain in the durable retry backlog. Retries share the cycle's request budget and do not block fresh inventory. HTTP 404 or 410 remains unavailable, including when GitHub masks authorization or an item expired. The configured floor bounds which Actions runs can be discovered by creation time. GitHub only returns retained evidence, and the producer emits `retention_unknown` even after exhausting the visible inventory. The floor controls source scans. Local staged IDs and receipts persist for replay protection.
- On the first job-name upgrade, Plow and Apparent restart their Actions backfill from the newest window down to their configured floors. Previously completed attempts use job-only replay when their current workflow receipt is present. Coverage and rate-limit handling use the normal Actions lanes. New names publish as revisions of the same job identity, with the original source clock and a fresh observation clock. Earlier Loki receipts remain readable by their original references.
- Bend2 constructs the entity identity and canonical allowlisted revision. The filesystem adapter hashes the canonical body and publishes immutable batches through a durable outbox. It syncs evidence before recording staged IDs and advancing the checkpoint. A restart can replay the same batch. Source replay contributes no new batch for previously staged revisions. Preserve staged IDs and terminal receipts when rotating spool files after downstream acknowledgement. Downstream consumers also deduplicate by event ID, since resetting Alloy positions can replay a file. Staging measures producer handoff only.

## Evidence and health contract

Immutable batches land in `/spool/github/*.jsonl`. Each JSON object has `kind`, `eventId`, `repository`, `observedMs` and `timestampMs`. Treat the ID as opaque. It combines a SHA-256 digest of the canonical revision and the entity identity. Typed identity fields identify the entity across revisions. All clocks are UTC Unix milliseconds. The source anchor `timestampMs` can be null. `observedMs` is the collection clock at staging.

Bend2's JSON encoder returns UTF-8 bytes represented as a byte string through the JavaScript interface. The staging adapter hashes the original bytes and decodes that byte string to UTF-8 at the filesystem boundary.

| Kind | Fields and meaning |
| --- | --- |
| github_pr | Decimal string `prNumber`, `status` of `merged`, nullable full `headSha` and `mergeSha`, `openedMs`, `mergedMs`, `updatedMs`. The merge clock anchors the receipt. |
| github_actions_attempt | Decimal strings `runId`, `attempt`, nullable decimal `workflowId`, full `headSha`, nullable `prNumber`, `status` and `conclusion`. PR linkage requires one explicit association with matching base repository identity. `createdMs` is measured for the first attempt only. `startedMs` is measured for the first attempt if consistent with job start. `completedMs` is null because the endpoint lacks exact completion. `updatedMs` carries GitHub's mutable update clock. `lastJobCompletedMs` is a lower bound on terminal attempt completion. `jobCount` and `jobsComplete` describe observed inventory. Anchor is validated start or creation for the first attempt and earliest measured job start for reruns. |
| github_actions_job | Decimal strings `runId`, `attempt`, `jobId`, full `headSha`, `jobName`, nullable `status`, `conclusion`, `createdMs`, `startedMs`, `completedMs`. Start and end require worker allocation and ordered source values. When a retry lists a terminal job with ordered execution clocks wholly before the retry began and a job creation clock in the retry, the record keeps the outcome with `priorAttemptExecution: true` and no retry execution clocks. Anchor uses completion, start or creation in that order. |
| github_actions_platform_verifier | Exact terminal attempt for a `tryapparent/plow` repository-policy push to `main` with a complete job inventory. Contains the full SHA, run and attempt IDs, workflow creation and available attempt clocks, plus the reviewed job inventory with job clocks and recognized verifier step clocks, and the exact Platform verifier job and step IDs when unambiguous. Anchor is workflow creation on each attempt. Raw labels, command text and logs are omitted. See the [CI verifier recipe](../../../dashboard/enablement/ci-verifier/README.md). |
| github_coverage | `lane`, `status`, `availability` (available, partial, unavailable or unknown), nullable `gapCode`, `windowStartMs`, `windowEndMs`, `remainingThroughMs` and `page`, count `pendingAttempts`, nullable `runId` and `attempt`. Lanes are pulls_live, pulls_backfill, actions_live, actions_backfill and actions_retention. Window exhaustion refers to an enumerated time window. Lane completion additionally requires drained pending attempts and no detected scan gap. Retention gaps are visible independently. |

General job receipts use GitHub's exact display name for `tryapparent/plow` and `tryapparent/apparent`. Empty names, names over 256 UTF-16 code units, control characters and recognized credential patterns fall back to Other jobs. Other repositories use the reviewed name list. Dedicated Platform verifier receipts use their reviewed inventory labels.

Records omit PR content, actors, commit messages, ref names, runner names and raw workflow output. Workflow step evidence is optional. Release evidence awaits an explicit delivery mapping. This collector leaves publication, shipping and verified external access unknown.

Health uses `/spool/health/github-<alias>-<unique>.jsonl` with `kind=collector_health`, `schemaVersion=1`, `collector=github`, configured `scope`, `lane=live|backfill` and `status=working|idle|retrying|blocked|complete`. Both lanes emit after each cycle, including rate-limit backoff and after backfill catches up. `observedMs` is the heartbeat clock. `lastSuccessMs` is the latest successful source checkpoint in that lane. `newestSourceMs` and `oldestScannedMs` preserve known source clocks and scan bounds. `scannedUnits` and `eligibleUnits` stay null because the lanes mix pages, windows and attempts.

The existing `ingestedRecords` field carries the cumulative number of PR and Actions evidence records staged in the local spool per repository and lane. It starts at zero when counting is enabled on an existing checkpoint. Actions attempts and their jobs and steps count toward the first associated discovery lane, including on retries. Coverage records are excluded, as they are for Codex and T3. The outbox publishes absolute totals alongside the batch, so recovery preserves the counts even when a batch is replayed. Keep the `counts` directory with the other durable state.

## Standalone Compose

Use the [GitHub profile in the standalone stack](../../../platform/self-host/README.md#connect-github) to share its spool and keep checkpoints in a named volume. The collector image packages the verified compiler for runtime use.

The collector allows up to 120 seconds per Bend2 policy compile. The job and archive policies share dependencies, and compiler subprocesses can compete for CPU during integration verification. A compile deadline reports the policy name and duration without printing the collector's configuration.

## Compose deployment

The [Compose overlay](../../../extract/readers/github/enablement/legacy.compose.yaml) runs one worker with a writer lock in the private persistent state directory. For the existing Clanker stack, apply from the same pinned release directory and with the same private runtime as the Grafana project. Set the authorized repository list and intended floor before the first run.

```sh
export PLOW_LGTM_WORKDIR=/private/plow/runtime
export PLOW_GITHUB_CREDENTIAL_DIR=/private/plow/github-credentials
export PLOW_GITHUB_COLLECTOR_USER=0:0
export PLOW_GITHUB_REPOSITORIES=plow=tryapparent/plow,apparent=tryapparent/apparent
export PLOW_GITHUB_CREDENTIAL_LAYOUT=per-alias
export PLOW_GITHUB_ACTIONS_SINCE=2026-01-01T00:00:00Z
bash platform/enablement/deploy/legacy.sh --github-only
```

Provision `github-read-plow` and `github-read-apparent` separately in `PLOW_GITHUB_CREDENTIAL_DIR`, each scoped to its corresponding repository under the `tryapparent` resource owner. Grant read access to Pull requests and Actions, with the automatic Metadata read permission. Keep the directory private.

Existing single-repository deployments can keep `github-read` and omit the layout setting. To expand an existing deployment, keep the runtime directory, existing alias and Actions floor. Add the per-alias files and switch the layout and repository list in the deployment inputs. The worker retains the version 1 checkpoint, cursors, retry queues, receipts and staged IDs. When upgrading a checkpoint from the original collector, the old shared cooldown carries over in legacy mode. Per-alias mode establishes a cooldown independently for each repository. Each newly configured repository starts its own live and backfill cursors.

Use the service UID and GID as seen inside the container. On Clanker's rootless Docker, `0:0` maps to the host account that owns the private runtime. The deploy script prepares `github-state` and uses the existing shared `spool`. Keep the private state, spool and compiler paths stable across reapplications. Keep the aliases, floor and job-name allowlist stable with the checkpoints. Ensure that the worker and Alloy can access the spool under their configured identities.

The script targets the existing `plow-grafana` project by default. Set `COMPOSE_PROJECT_NAME` to a unique name for an isolated candidate. The GitHub-only mode starts or reapplies only `github-collector` with the production restart policy. For a full stack deployment, export `PLOW_GITHUB_ENABLED=true` with the same inputs and use the deployment mode for the current ingress. Keep the configured T3 and Codex capture profiles and inputs on full deployments.

After startup, verify a fresh GitHub `live` and `backfill` heartbeat for each configured alias in Plow health. Confirm both lanes record successful source reads and check any gap code. A running container or a staged spool file alone does not prove delivery to Grafana.

To roll back the worker, unset the enable flag for subsequent full deployments and stop just the service from the release directory with the same inputs.

```sh
docker compose -p plow-grafana -f platform/legacy/compose.yaml -f extract/readers/github/enablement/legacy.compose.yaml stop github-collector
```

Retain `github-state`, the shared spool and Alloy storage for resume. Use the same overlay and `docker compose -f platform/legacy/compose.yaml -f extract/readers/github/enablement/legacy.compose.yaml run --rm --no-deps github-collector --once` for a bounded run against an isolated state and spool.

The [common Alloy configuration](../../alloy/config.txt) reads the GitHub spool and indexes records by source time when present, partitioned by UTC hour for late-arriving history. Records without a source anchor use Alloy’s observation time. Both producer clocks remain in each record. A separate receiver sends health reports to the [Plow health dashboard](../../../dashboard/README.md#plow-health). [Alloy filelog settings](https://grafana.com/docs/alloy/latest/reference/components/otelcol/otelcol.receiver.filelog/) · [Loki ordering limits](https://grafana.com/docs/loki/latest/configure/)

## Verification

```sh
npm ci --ignore-scripts
npm run hooks:install
node --test extract/readers/github/history.test.ts
npm run verify -- collect
```

The CLI test restarts independent Node processes over the same private spool and checkpoint and reads a synthetic loopback API. It expands a legacy checkpoint to two aliases, verifies that an over-permissive file is rejected and confirms that the other alias still reports successful live and backfill reads. Set PLOW_GITHUB_KEEP_PROOF=1 with the direct test command to retain the generated synthetic proof in a private temporary directory.


## Workflow steps and runner logs

Step evidence is collected by default for terminal attempts with complete job inventories. Set `PLOW_GITHUB_WORKFLOW_LOGS=0` to disable workflow-step collection. Each eligible attempt needs at most one GitHub API request for its archive and one download from the returned URL. The API token stays on the GitHub API request and the archive shares the request deadline and byte cap. Existing terminal receipts stay intact. The command-log revision reopens the existing Actions backfill once per configured repository. The collector revisits attempts to the configured history floor under the normal request budget and records a durable receipt once the attempt is complete. Expired and unavailable archives retain their coverage status.

The Node adapter handles HTTPS, UTF-8, ZIP decompression and Bash syntax decoding. The [Extract Bend2 projection](logs/step.bend) decides which shell facts to retain. The collector reads step start and end clocks from GitHub and uses the archive to recover shell facts. It accepts individual step files and combined job logs. For combined logs, the normalized job filename must identify a unique job. A shell header must match a unique GitHub step at its recorded opening second. A unique matching step name resolves overlapping candidates. Ambiguous names, missing logs, and unsupported archive entries leave command facts unknown. The spool carries step identity, a bounded step label, nullable clocks, status, log coverage and a safe command preview. The preview retains allowlisted executable names and verbs, along with supported sequence and pipeline structure. GitHub-generated shell labels use the same safe preview. Raw runner lines, arbitrary argument values and environment output stay out of the spool. The compressed body is capped at 8 MiB, each parsed entry at 1 MiB and parsed data at 32 MiB. Step clocks include shell step overhead, and compound or wrapped commands retain a whole-step clock.

The Plow repository-policy workflow can retain two reviewed Bash invocations. The exact Grafana integration or Platform job and expected GitHub step name must agree with the matched runner command. The Platform workflow entry point accepts its reviewed `--etl` invocation. Extra arguments, additional lines and missing or ambiguous runner evidence leave the verifier identity unknown. The collector writes the reviewed identity in the existing step name, program, action and preview fields.

For Plow repository-policy attempts, including pull requests, a prepared-image verifier requires its exact numbered archive entry. The normalized archive job and step names must agree with the job inventory. The opening runner action group must report the reviewed image action and suite, and one later Bash dispatch must match the reviewed script and agree with that suite and prepared-image mode. The action and dispatch must occur inside the outer step clock. The resulting label ends in `(action)`. The published clocks and link still identify the entire GitHub step, including image preparation.

Native compilation evidence decodes the single BuildKit stage used by older builds and both stages used by split builds. In a split build, the C generation and Clang stages must have terminal receipts in the same build. The native duration sums their measured work, and two cache hits yield a cached outcome. The overlapping thread-trace compile has its own stage and does not contribute to this native duration.

The numbered archive lookup accepts GitHub’s slash-normalized filenames when the normalized job name is unique. The reader checks the first runner group after setup for prepared-image steps. A reviewed direct Plow Bash script such as `platform/enablement/verification/telemetry.sh` keeps its path when the matched runner command is literal. Unreviewed commands keep their redacted previews.

On upgrade, the Plow live scan revisits attempts created in the preceding 48 hours through the existing archive budget and terminal checkpoint. The new receipt revision makes the refresh repeatable across restarts. A historical `Run bash` preview remains generic until the matching archive supplies a newer observation.

Thread Details shows named steps and links to the original runner log, subject to GitHub access and retention. The shared command classifier supplies labels and the shared estimator divides supported compound scripts by stage. Estimates describe the script structure. The step clocks come from GitHub. Transform v1 also carries each source step as a `ci_step` execution. CI step time stays outside the agent invocation ranking.

Run `node --test extract/readers/github/logs/workflow.test.ts transform/cli/transform.test.ts` for the synthetic collector, replay, coverage and measured step timing checks.

### Repository-relative script paths

For Bash step logs with a literal script invocation, the collector can read the workflow at the observed push SHA through the GitHub Contents API. A same-repository reusable workflow is read at the same SHA. Each file is read at most once per attempt. The GitHub token needs Contents read access as well as Actions read access. The YAML decoder runs in the host because Bend2 has no YAML reader. Bend2 matches unique workflow jobs and steps, checks the preceding default checkout, and applies step, job, then workflow working-directory precedence.

The receipt carries the repository and normalized root-relative command, including the reviewed `--etl` mode. It omits arbitrary arguments. Ambiguous steps, dynamic or absolute directories, parent traversal, and events without a verified workflow revision keep their earlier timing and preview evidence. The existing reviewed Plow verifier action dispatch also retains its explicit script path. Recent attempts are revisited once through the existing two-day collection window. A denied or missing workflow file leaves the new path attribution unavailable.


The prepared Platform and Grafana verification actions emit versioned command
timing records from their tracked Bash entry points. The archive decoder keeps
only literal command identifiers and clocks from a uniquely matched numbered
step. Bend2 admits the known identifiers for that wrapper and clips them to the
outer step clock. Invalid, duplicate or unreviewed records supply no child
timing. Raw runner text and command argument values stay outside the receipt.


For the prepared worker-policy job, the same numbered-step evidence decodes
the runner's cache setup and artifact upload clocks and BuildKit's paired
vertex completion clocks for cache transfers and reviewed compiler phases.
Cached compiler vertices supply no elapsed command interval. Parallel vertices
keep their measured intervals, and the critical-path ranking allocates overlap
once. Uncovered build time stays on the enclosing step.

A repository-policy push with no PR in its attempt metadata can acquire the
association from GitHub's commit-to-PR source. The policy requires a unique
same-repository PR with the exact landed SHA and a merge clock no later than
the attempt start. The collector revisits the preceding 48 hours for the new
receipts using its normal bounded archive budget and stable attempt identities.
