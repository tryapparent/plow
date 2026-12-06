# Historical fixture collection

The [Extract interface](../README.md) documents the Alloy-owned routing and the Loki-to-Restate handoff. The commands below are the established source readers.

The fixture projector reads the two files in [fixtures](../enablement/fixtures/) and writes normalized, newline-delimited JSON to a private candidate spool. The TypeScript host decodes JSON and ISO timestamps, calls the compiled policy, and writes files. The [Codex Bend2 projection](../harness/codex/rollout.bend) checks identifiers and clocks, binds Codex events to the observed session, and constructs a fresh allowlisted JSON body. Filename, working directory, prompt, tool name, arguments, and output stay out of the spool.

Codex event IDs are the session plus the original one-based line number. Replaying the same retained input preserves each ID. A valid session metadata record binds the following segment to its native session. The fixture omits malformed or unbound events and rejects invalid session metadata. Rewriting previously read records can change their identities. The T3 fixture declares the native session binding directly.

Alloy reads the spool with file positions and an OTLP sending queue on its named data volume. Its [River configuration](../alloy/config.txt) maps normalized clocks onto OTLP timestamps and adds observation time and identifiers as metadata. The T3 record is indexed at run completion. The low-cardinality resource attribute `plow_source` becomes a Loki stream label. High-cardinality identifiers stay in the JSON and in structured metadata. The tracked file uses a text extension for repository syntax checking and is mounted as `config.alloy`.

Run the focused projector test and the Compose fixture proof from the repository root.

```sh
node --experimental-transform-types --test extract/enablement/fixtures/fixture.test.ts
bash platform/enablement/legacy.sh
```

The projector uses Node 22 and [the pinned compiler bootstrap](../../platform/enablement/bend/compiler.ts), including its Bend Base, JSON and Bytes package pins. The fixture path requires no SQLite, legacy collector, React dashboard, or custom MCP server. The fixture exercises the shape consumed by Alloy and Loki.


## Historical GitHub repository names

The PR-cycle reader searches retained T3 links for PRs 1 through 95 under
`tryapparent/barnacles` when GitHub supplies those merge records under
`tryapparent/plow`. Both names resolve to GitHub repository 1473191494. The
reader decodes the alias before matching PRs and retains the original Loki
locator. The thread creation clock or retained link clock must be on or before
the corresponding merge. This is a bounded compatibility mapping for a verified external
rename. The reader needs both names to construct the Loki query, while PR
ownership remains a Transform decision.

## One T3 run

Use an existing read-scoped bearer file. The adapter reads the latest bounded projection and resolves the requested run's provider-thread pointer to exactly one strong local Codex session binding. It requires start and completion clocks and prints one allowlisted JSON record. To stage it for Alloy, redirect stdout into a new spool using the T3 filename `t3.jsonl`. The reader supports a single run per request. Older runs that fall outside the snapshot require a paginated source adapter.

```sh
PLOW_T3_ORIGIN=https://t3.example.invalid PLOW_T3_READ_TOKEN_FILE=/private/t3-read-token \
  node extract/readers/t3/read.ts THREAD_ID RUN_ID
```

`node --test extract/readers/t3/run.test.ts` exercises the CLI and authentication against a synthetic HTTP origin.

## Continuous capture and retained history

The optional Compose profiles `capture-t3` and `capture-codex` each run a live
worker and an independent backfill worker. Both write immutable, allowlisted
JSONL chunks. A worker syncs each chunk and its directory before advancing
its private checkpoint. Alloy also persists its file positions and sending
queue. These are separate receipts. A producer handoff does not establish
Loki delivery.

New T3 and Codex history chunks put the normalized chunk's SHA-256 in the
first record as `chunkId`. Alloy identifies files by their initial bytes.
Successive T3 heads and overlapping Codex reads can share a leading record
while carrying different later evidence. The digest appears inside both
receivers' fingerprint windows. Padding a small chunk to its receiver's
fingerprint size preserves the configured fingerprint sizes and file
positions. Alloy removes the transport marker before sending to Loki. Exact
replays retain their content identity, and event IDs and clocks stay
independent of chunk identity.

Two old T3 chunks can share their first 128 bytes. Alloy can reuse the
shorter file's saved offset in a longer file, even when both files contain
valid JSONL. A resumed record can then begin inside a JSON line. The
transport drops rows that fail JSON object decoding or lack a usable event
clock and record kind. Valid GitHub evidence without a source clock uses the
file observation time for Loki indexing and keeps its source clock null.
The transport filters invalid rows before the durable Loki queue
and keeps downstream delivery retries enabled. In Alloy metrics,
`otelcol_processor_filter_logs_filtered_total` for
`otelcol.processor.filter.transport` counts dropped records. It includes
neither file names nor input bodies. The spool remains a private input
for records already allowlisted by Bend2.

The managed deployment checks the immutable T3 spool before selecting
versioned-only reads. Every legacy JSONL file must have a same-lane v2
counterpart with the exact bytes produced by the current chunk framing.
The audit checks at most 100,000 JSONL files and reads at
most 1 GiB of paired chunk contents. Missing counterparts, unrecognized
filenames, mismatched bytes or an unavailable audit retain the full legacy
glob. Direct Compose runs also use the full glob by default. The selection
only affects the `spool/t3/` history directory. Alloy keeps the same T3
receiver identity, fingerprint size and storage, so known v2 offsets
survive a reapply. The singleton `spool/t3.jsonl` reader remains available.
Run `bash platform/enablement/deploy/legacy.sh --verify-t3-v2 /path/to/spool/t3` for the
read-only audit. It exits with status 1 when exact coverage cannot be proven.

Continuous T3 capture adds `run.codexTurnId` when the bounded projection
proves that a terminal run has one active attempt and one strong Codex root
turn. The attempt’s original native session must agree with the strong
provider-thread binding. The collector emits an empty value when this chain
is missing, disagrees or exceeds its bounds. Existing run clocks and session
bindings remain available in source evidence.

### Replay previously staged history

To fill missing v2 counterparts, run the following from the pinned release
directory against the private capture spool. Each invocation restages at most
100 retained chunks per source. Repeat until both counts are zero. Existing
checkpoints and original chunks stay in place. Reapply the managed deployment
to reevaluate exact T3 coverage. The digest check accepts only
unchanged chunks emitted by the earlier capture workers. Records that were
never staged still require the original retained sources.

```sh
PLOW_CAPTURE_SPOOL=/private/plow/runtime/spool node --input-type=module <<'JS'
import { createHash } from "node:crypto";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { isAbsolute, join } from "node:path";
import { publish } from "./extract/readers/spool.ts";

const root = process.env.PLOW_CAPTURE_SPOOL ?? "";
if (!isAbsolute(root)) throw Error("Set an absolute private capture spool");
for (const [source, fingerprint] of [["t3", 128], ["codex", 1024]]) {
  const directory = join(root, source);
  let staged = 0;
  for (const entry of readdirSync(directory, { withFileTypes: true })) {
    const match = /^([A-Za-z0-9_-]{1,48}-(?:live|backfill))-([a-f0-9]{64})\.jsonl$/.exec(entry.name);
    if (!entry.isFile() || !match) continue;
    const [, prefix, digest] = match;
    if (existsSync(join(directory, prefix + "-v2-" + digest + ".jsonl"))) continue;
    const body = readFileSync(join(directory, entry.name), "utf8");
    if (!body.startsWith("{") || !body.endsWith("\n") || createHash("sha256").update(body).digest("hex") !== digest) {
      throw Error("Invalid staged history chunk");
    }
    publish(directory, prefix, body.slice(0, -1).split("\n"), fingerprint);
    if (++staged === 100) break;
  }
  console.log(source, staged);
}
JS
```

| Input | Purpose |
| --- | --- |
| `PLOW_T3_ORIGIN`, `PLOW_T3_READ_TOKEN_FILE` | Stock T3 orchestration origin and private read-scoped bearer file |
| `PLOW_T3_NETWORK_MODE` | Docker network mode for T3 capture, default `bridge`. Set `host` when the authorized T3 service listens only on the same Linux host's IPv4 loopback. |
| `PLOW_T3_SCOPE`, `PLOW_CODEX_SCOPE` | Stable safe aliases for the configured sources |
| `PLOW_CODEX_SESSIONS`, `PLOW_CODEX_ARCHIVES` | Read-only host roots containing authorized retained Codex rollouts |

The existing Compose project stores the worker checkpoints on
`capture-state` and the normalized output under the configured private spool.
Enable only the profiles whose inputs are configured. Run one worker per
scope and lane against a given checkpoint. The production entry points also
accept `--capture live` or `--capture backfill` and a final `--once` for a single
cycle. Set `PLOW_CAPTURE_STATE`, `PLOW_CAPTURE_SPOOL` and `PLOW_CAPTURE_SCOPE`
for direct invocation, as well as `PLOW_CODEX_ROOTS` (colon-delimited) or the
T3 origin and token file inputs.

The Codex capture reader emits a separate `codex_push_result` receipt when
a supported result contains a guarded-push marker. It retains the rollout
session and call ID, zero-based decompressed `rolloutByteOffset`, and an
`observations` array. Each observation has a zero-based output `block` and
one-based `line` within that block. Direct text occupies block zero. Array
positions include the wrapper header. Combine the session and event ID
to deduplicate receipts and add block and line to identify an observation.
A bounded Loki read can select this kind and keep the returned exact line
reference alongside the rollout locator. Loki indexes clockless receipts by
ingestion time while the receipt clock remains absent.

The same bounded result reader emits `codex_fixture_result` for two Dashboard
fixture diagnostics. `docker_address_pool_exhausted` identifies the observed
default-bridge allocation failure. `dashboard_fixture_cleanup_failed`
identifies the verifier's terminal teardown diagnostic. The retained
observation includes only the kind, disposable Compose project and source
position. For a tool wrapper with a structured command result, the line
number is relative to that result's output. No cleanup path or raw output
is retained. Silence leaves the outcome unobserved.

Use a bounded UTC range around the run when querying the
`plow-source-evidence` Loki datasource as a Grafana Viewer or through Grafana
MCP. Start with the receipt kind and check the matching project, call, and
rollout coordinates before linking the observation to a task.

```logql
{plow_source="codex_history"} | json receipt_kind="kind" | receipt_kind="codex_fixture_result"
```

`verification_scope_start` gives the allowlisted scope and full Git head.
`ssh_closed_by_remote_host` records the literal GitHub host diagnostic.
The optional `timestampMs` comes from the rollout response envelope. It
measures when the response was recorded. Each observed marker has an unknown
clock and ownership. Retrieving the same log twice can yield observations
from two distinct tool responses. `outcome` reports the process exit code
for a recognized direct result envelope and is null for wrapped results.
A process exit belongs to the reported result and can describe a log reader.
Repository, destination ref, push mode and lease require separately bound
invocation evidence. An absent lease is unknown. A scope start establishes
only that a start marker appeared in the output.

The TypeScript reader decodes the JSONL, output block structure and wire
framing with bounded text and marker counts. Bend2 projects the allowlisted
facts and constructs replay-stable identities. The spool omits the output
text, command, local path and unsupported fields. Existing result receipts
keep their original shape. New records and isolated replay from fresh state
use the projection. Existing checkpoints do not trigger a replay on upgrade.

T3 live and backfill share a per-scope SQLite receipt database on the capture
state volume. It compares projected history bodies without the collector's
`observedMs` clock. A new source revision or a conflicting body at the same
revision retains its own receipt. The database saves a pending batch before
writing the immutable spool file and commits the digest receipts before the
worker advances its cursor. After an interruption, either lane can finish
staging the same batch with its original observation clock. Keep the database
with the spool and checkpoints. Coverage and current thread polls remain
periodic. Existing history in Loki remains available.

T3 uses the active shell, the archived shell RPC, bounded thread heads, and
opaque `history?view=activity` cursors. Head records preserve T3 request,
provider-start and completion clocks independently and retain status for
threads without Codex binding. A run can carry a Codex session only when
the run's provider-thread pointer resolves to one strong local native
Codex binding. The cursor covers turn items, including strongly referenced
command executions. The stock history response has no separate run ledger.

Local T3 requests expose the native scheduled task ID or the sender thread ID.
The capture policy records the corresponding trigger kind and clock without
retaining either ID or the message body. Backfill revisits threads updated
within the last eight days once after this trigger projection changes.

Backfill checkpoints the bounded head run identities and up to 4,096 distinct
run references from local history items that the head did not cover. When a
cursor reaches its final page with unresolved references, it attempts one
full-thread GET under the existing bearer scope, five-second deadline and
8 MiB response cap. Older in-progress checkpoints compare with one fresh
bounded head before attempting the full read. The fallback accepts a
referenced run only when the projection and unique run identity belong to
the requested thread. Recovered rows use the existing scoped T3 event
identity, the run's own clocks and revision, and the same strong Codex
binding rules as the bounded head. Only normalized evidence is spooled.
The full projection stays in memory.

The bounded head can drop an earlier run before capture sees its terminal
revision. A pre-start cancellation may have no activity item to reference.
Live capture checkpoints each observed open run ID and checks the retained
projection when it disappears from the head. It stages the exact terminal
revision with the original identity and source clocks. Backfill also checks
recently updated heads once to repair retained terminal revisions from the
last 48 hours, including runs with no activity item. A failed reconciliation
stages the bounded head and retries without advancing the checkpoint. The
full read uses the same byte and record caps as historical repair.

A failed or capped full read leaves the history cursor progress intact,
including evidence from its final page. There is no second full read for
the same completed traversal. Missing clocks stay null. Health continues
to report `incomplete_projection` after a historical traversal because
turn items cannot establish coverage for unreferenced runs. The recent terminal-revision repair is independent of historical cursor exhaustion. Failed history
pages retain the cursor and retry behind unread work. An HTTP 400 for a
saved cursor triggers a fresh head read. No collection predicate uses the
Grafana range.

Codex reads newline-complete records from active, rotated and archived
`rollout-*.jsonl` files, including gzip and Zstandard archives. Plain files resume by
identity, byte offset and a boundary fingerprint. Archive resume decodes from
the beginning and skips to the saved uncompressed offset. Replacements and
forked copies replay stable call event identities. A truncated tail stays
pending. Unsupported compressed formats are a coverage gap. Historical JSONL
preserves function and custom tool call envelope clocks. Request rows include
`toolName` when the tool identity passes validation and `toolInput` when a safe
input projection is available. For direct shell requests, the projection
preserves a recognized program and, where recognized, its literal action
such as `cargo test`. For reviewed literal command forms, the projection also
keeps recognized switches, such as `npm ci --ignore-scripts`, including the
standard `t3-build -- npm ci` wrapper. It appends `[arguments omitted]` when
additional shell arguments are excluded. For overlength commands, the Bash
decoder also projects an independent sequence of reviewed executable names
and subcommands. It keeps pipeline members together and omits the plan when
an executable is unknown or control flow makes the stages ambiguous. This field carries no argument values,
paths, assignment values, or redirection targets. A static single-call
`text(await tools.…({…}))` wrapper accepts quoted strings and literal template
strings without interpolation or escapes. It can also report whether
`write_stdin` received empty input. The reader never evaluates the wrapper.
Unreviewed argument values and paths, arbitrary custom code, stdin content and
tool results stay in the private source. Tools with unsupported input shapes keep
their validated name. Live OTLP continues independently through the existing
sanitized Tempo route.

Codex token-count events retain the reported last and cumulative counters as
separate objects, with optional provider, model, turn, fork lineage and
reasoning inclusion facts. Missing fields are unknown. Session and turn
context stays with the file checkpoint and is cleared across session
boundaries. `readCodexUsage` reads these receipts from a bounded Loki range
without consuming the thread trace's scan budget.

For Codex compaction, the collector matches the native usage record to the
checkpoint's response ID and checks the neighboring native and legacy
counters before projecting the paid request. The bounded checkpoint state
keeps that evidence across file chunks and restarts. The published record
carries the charge clock, priced token inputs and the exact legacy reset
reference. Replacement history, response content and prompt text stay out.

When a native provider receipt immediately precedes a legacy usage record,
the collector can retain a separate witness for that charge. Both ledgers
must have identical request counters. Their previous paired receipts
establish that each ledger advanced by the reported request, even when
their historical totals differ. An intervening legacy snapshot can repeat
every projected usage field except its clock and receipt ID. Use the
original paired receipt as the baseline after an exact repeat. After a
verified paid compaction, use the native compaction total and the exact
legacy reset as the two baselines for the next ordinary request. The
checkpoint proof accounts for the native-only increment and preserves both
independently priced requests at their original clocks. Conflicting
snapshots leave the provider witness unresolved. The first request can
account for the entire recorded total. The witness stores the native clock and scoped
response identity alongside the legacy clock and source digest. It contains
no price or duplicate token counters. The scheduled spend read requests
these witnesses alongside the regular usage evidence.

For an explicitly forked rollout, the header supplies the child session,
provider and parent ID. Extraction starts child receipts after the first
`thread_settings_applied` event naming that child. Codex writes this
checkpoint after a copied prefix and before local activity. Clocks, parent
settings and copied metadata cannot establish this boundary. Inherited
receipts stay with the original rollout. Forks without a matching checkpoint
leave ownership unknown, and a conflicting header after the checkpoint
ends attribution. Repeated child metadata does not replace the header or
clear the observed turn. The checkpoint persists ownership with the read
offset. When an old checkpointed file advances, the reader reconstructs
ownership from its prefix and leaves previously staged fork receipts alone.

On the first upgrade, the collector revisits eligible files whose checkpoints
predate usage capture. Existing tool event identities and clocks survive the
replay. Subsequent checkpoints resume where they left off. For a targeted retained
replay, set `PLOW_CODEX_ROOTS` to one absolute `rollout-*.jsonl` file or its
supported compressed equivalent. Set `PLOW_CAPTURE_STATE` to a separate private
directory, retain the authorized source alias in `PLOW_CAPTURE_SCOPE`, and
set `PLOW_CAPTURE_SPOOL` to an isolated candidate spool. Run
`node extract/harness/codex/read.ts backfill --once`. Each invocation
normally processes up to 8 MiB of that file and resumes from its dedicated checkpoint. When the next record crosses that window, it can process one record up to 64 MiB before checkpointing and continuing with the following records. A record beyond that bound reports `record_limit`.
Use the same replay checkpoint for any remaining chunks. A direct literal Promise.all or Promise.allSettled launched through Codex functions.exec can preserve ordered process handles if its result is a corresponding array of command receipts. Rejected or completed entries retain their position. Wait correlation requires equal request and result widths. Replay preserves
the existing event and call identities and clocks while adding the optional
request metadata. The production collector checkpoint is independent.

The Activity streams use `plow_source=t3_history|codex_history|github_history`.
Alloy preserves event time in Loki when it exists. It assigns the UTC event
hour on each log and then groups resources by hour for indexing. That keeps
replays within Loki's per-stream late-arrival window even after a newer
calendar-hour partition has arrived. The configured indexes use source and hour.
GitHub rows with a null source anchor use Alloy's observation time for
indexing and retain the null timestamp in the body. Health rows are emitted
separately to `/spool/health/*.jsonl` with the common collector schema. Health
heartbeats report staged records and authorized file or thread inventory, as
available. They carry no raw errors, source URLs, file paths or credentials.

Run `node --test extract/enablement/fixtures/fixture.test.ts extract/readers/t3/read.test.ts` for source
restart, active arrivals, cursor exhaustion, failure and archive replay.
Run `bash platform/enablement/legacy.sh` for a recent-first insert followed by an event
from three days earlier, then verify that both exact event times are readable.

## Local T3 file actions

Set `PLOW_T3_PROVIDER_LOGS` to an absolute path to the T3 provider log directory
on the Docker host. Use a separate [loopback Compose project](../../platform/legacy/README.md)
with its own volumes. Leave the variable unset on shared deployments. The
directory mounts read-only and Alloy uses its persistent file positions to
read `events.*.log` and numbered rotations. The default mount exposes no logs.

Alloy decodes Codex command start and completion frames in the native provider
stream. Loki indexes them under `plow_source=t3_file_actions` by command time
when the item supplies it and by the provider log's observation time otherwise.
Each record retains both clocks, native thread, turn and item IDs, status, exit
code, working directory and the structured command actions. Bend2 determines
which paths represent counted reads and handles replayed evidence. Coverage
depends on retained provider logs and the command parser's recognized actions.

## Replay retained T3 run clocks

On the T3 host, use its local V2 SQLite projection when the bounded history
exposes an activity item but the full thread snapshot cannot supply its run.
This keeps the replay independent of transcript size. Use the same capture
alias, state and spool directories as the active T3 collector.

```sh
node extract/readers/t3/replay-runs.ts /path/to/statev2.sqlite \
  2026-01-01T00:00:00.000Z 2026-01-02T00:00:00.000Z THREAD_ID
```

The command reads up to 16 explicitly named threads and at most 512 runs per
thread in the half-open request-time window. It opens a read-only transaction
and uses the standard T3 projector for terminal runs, provider identities and
turn links. It writes through the existing backfill receipt journal. Replays
deduplicate against that journal, and Alloy imports the receipts on its normal
path. Original native clocks determine the run interval. The replay clock
records when Plow recovered the evidence. An absent thread, unsupported
projection or exceeded read limit stops the batch before staging.

## Guarded Dashboard verification waits

The Codex reader retains a fixed command identity for the literal guarded
Dashboard thread-trace proof wrapper. This lets Plow follow its process and
cell handles when the shell body and private log path are omitted. Only the
reviewed invocation shape qualifies. A script printed by a here-document
does not identify a launched process.
