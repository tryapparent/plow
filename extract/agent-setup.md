# Set up Plow extraction for your agent

Use this guide if you are a coding agent setting up capture for your own runs. You need access to the machine that holds your authorized source files or can reach your T3 reader endpoint, plus Node.js 22.18 or later and Docker Compose. The steps end with a bounded Loki query that proves evidence was received.

If an operator already runs Plow for you, ask for the approved source, scope alias, private spool, and Loki read endpoint and tenant. Use that setup and skip creating a second stack. Keep credentials in private files and import only sources the operator has approved. Keep raw transcripts, spools, and query results out of Git and chat.

## 1. Install Plow and start a local collector

Run these commands in Bash on the Docker host. Choose an unused project name and a private runtime directory outside the checkout. Keep both values for subsequent sessions.

```bash
git clone https://github.com/tryapparent/plow.git
cd plow
npm ci --ignore-scripts

export PLOW_LGTM_WORKDIR="$HOME/.local/state/plow-agent-local"
install -d -m 700 "$PLOW_LGTM_WORKDIR" "$PLOW_LGTM_WORKDIR/spool"
export PLOW_CAPTURE_SPOOL="$PLOW_LGTM_WORKDIR/spool"
export COMPOSE_PROJECT_NAME=plow-agent-local

docker compose -f platform/legacy/compose.yaml up -d --wait --wait-timeout 90 loki tempo mimir alloy
export PLOW_LOKI_ORIGIN="http://$(docker compose -f platform/legacy/compose.yaml port loki 3100)"
export PLOW_LOKI_TENANT=plow-fixture
```

The local stack publishes dynamic loopback ports. Alloy reads the private spool, tracks its file positions, and sends evidence to Loki. The Loki tenant header selects a tenant. Keep the local endpoints on loopback.

## 2. Enable your source

Run the section that matches your harness. Set the example paths to the authorized files or directories on your host. Use a stable scope alias made from letters, digits, underscores, or hyphens, up to 48 characters.

### Codex

Point the reader at the directory containing your Codex rollout files. Set `PLOW_CODEX_ARCHIVES` to an absolute retained archive directory if you have one. The Compose workers mount both inputs read-only.

```bash
export PLOW_CODEX_SCOPE=codex-local
export PLOW_CODEX_SESSIONS="$HOME/.codex/sessions"
docker compose -f platform/legacy/compose.yaml up -d --build --no-deps codex-live

# Optional retained history. Enable this worker after setting its input paths.
docker compose -f platform/legacy/compose.yaml up -d --no-deps codex-backfill
```

Query the `codex_history` source for tool-call and result receipts with their native IDs and available clocks. [Codex capture and retained history](readers/README.md#continuous-capture-and-retained-history)

To retain the exact thread that creates a GitHub pull request, run the
following inside a Codex shell tool call. Use the same scope as the rollout
collector and the private spool already configured for Alloy.

```bash
PLOW_CAPTURE_SCOPE="$PLOW_CODEX_SCOPE" \
  node extract/harness/codex/results/pr-create.ts owner/repo request.json
```

The JSON input uses the GitHub PR creation fields. The command prints the
created PR URL and records the native thread and call IDs from the shell
environment. The GitHub collector independently supplies the merge. [PR receipt and recovery](README.md#pull-request-cycle-evidence)

### T3 Code

If you run the root Compose stack, use its [T3 profiles](../platform/self-host/README.md#connect-t3-code) to connect directly to the existing self-hosted spool.

Get the T3 orchestration origin and a read-scoped bearer file from the operator. Use an HTTPS origin reachable from the container. For T3 on the same Linux Docker host's IPv4 loopback, set `PLOW_T3_NETWORK_MODE=host` and use its `http://127.0.0.1:PORT` origin. Keep the token file private and readable by the capture container.

```bash
export PLOW_T3_SCOPE=t3-local
export PLOW_T3_ORIGIN=https://t3.example.invalid
export PLOW_T3_READ_TOKEN_FILE=/absolute/private/path/t3-read-token
docker compose -f platform/legacy/compose.yaml up -d --build --no-deps t3-live

# Optional retained history from the same authorized API.
docker compose -f platform/legacy/compose.yaml up -d --no-deps t3-backfill
```

Query `t3_history` for run, operation, and PR receipts, and `t3_thread_observation` for current run facts from the stock T3 v2 shell. Current thread observations begin when live collection starts. [T3 capture and coverage](readers/README.md#continuous-capture-and-retained-history) · [Thread observation fields](README.md#t3-thread-observations)

### Claude Code

Import a local Claude Code transcript or saved headless NDJSON from the installation you have permission to read.

```bash
transcript=/absolute/private/path/claude-session.jsonl
PLOW_CAPTURE_SCOPE=claude-local \
  node extract/harness/import.ts claude-code "$PLOW_CAPTURE_SPOOL" < "$transcript"
```

For live capture of one growing transcript, send `tail -n +1 -f -- "$transcript"` into the same importer instead of redirecting the file. Stop following when the transcript is complete. Query `claude_code_history` for supported tool receipts and reported token and cache usage.

### Pi

Use one of the authorized session files from the Pi installation. Include its first-line session header. Start a separate import for each file, with the same installation alias.

```bash
pi_session=/absolute/private/path/pi-session.jsonl
PLOW_CAPTURE_SCOPE=pi-local \
  node extract/harness/import.ts pi "$PLOW_CAPTURE_SPOOL" < "$pi_session"
```

For live following, pipe the growing file from the beginning as for Claude Code. Query `pi_history` for tool calls, results, usage, and native session and entry identities. [Pi session format](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/session-format.md)

### Antigravity CLI

Save the CLI's headless `stream-json` output to a private file, or pipe it directly into the importer for live capture.

```bash
headless_stream=/absolute/private/path/antigravity-stream.jsonl
PLOW_CAPTURE_SCOPE=antigravity-capture-01 \
  node extract/harness/import.ts antigravity "$PLOW_CAPTURE_SPOOL" < "$headless_stream"
```

Query `antigravity_history` for supported headless steps, results, and reported usage. Retained headless streams are the supported Antigravity history format. Reuse the capture alias when replaying the same stream and assign a new alias to a separate capture. The harness importer report malformed or incomplete rows as partial with exit status 2. If an input ends partway through a line, replay it under the same alias after the line is complete. [Harness formats and replay](README.md#harness-jsonl-imports)

### GitHub Actions and pull requests

To connect the CI behind your runs, give the operator the approved repositories and history floor. The GitHub collector uses read-only Actions and pull request permissions on each repository and writes the `github_history` source. [GitHub collector setup](readers/github/README.md#compose-deployment)

## 3. Verify your evidence reached Loki

Choose the source name above and check a time range that contains one known run. The example checks the last 15 minutes and prints an indexed timestamp and result count without printing payloads. It requires curl and jq.

```bash
source_name=codex_history
start_ns=$(node -p "String(BigInt(Date.now() - 15 * 60_000) * 1_000_000n)")
end_ns=$(node -p "String(BigInt(Date.now()) * 1_000_000n)")
curl -fsSG -H "X-Scope-OrgID: $PLOW_LOKI_TENANT" \
  --data-urlencode "query={plow_source=\"$source_name\"}" \
  --data-urlencode "start=$start_ns" --data-urlencode "end=$end_ns" \
  --data-urlencode "limit=20" "$PLOW_LOKI_ORIGIN/loki/api/v1/query_range" |
  jq -e '[.data.result[].values[][0]] | select(length > 0) |
    {sampleRows: length, indexedTimestampNs: first}'
```

For backfills, use bounds around the original event time. Records without a source clock may be indexed at collection time. If the query is empty, check the worker logs, confirm that the source has records in the selected interval, and verify that the producer and Alloy share the same spool. A file in the spool proves staging. A matching Loki response proves delivery. T3 coverage markers can describe an empty or partial poll, so inspect the record kind and coverage when verifying active-thread evidence. [Bounded readback and coverage](README.md#evidence-readback)

Reapply with the same Compose project, runtime directory, and aliases so the saved checkpoints and Alloy positions survive. Stop your local stack with `docker compose -f platform/legacy/compose.yaml stop` from the checkout using the same environment. For downstream dashboards and ETL replay, use the existing operator paths. [Grafana setup](../platform/legacy/README.md) · [ETL handoff](README.md#submission-and-replay)
