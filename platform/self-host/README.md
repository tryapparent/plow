# Self-host Plow

On Linux with Docker and Docker Compose 2.24.4 or newer, run `docker compose up -d --wait` from the repository root. The first build needs access to the upstream image registries and build dependencies. The project is named `plow-self-host`. Grafana is the only service published on the host and binds to IPv4 loopback. If port 3000 is in use, set `PLOW_GRAFANA_PORT` when running Compose and open Grafana on that port.

Open <http://localhost:3000> and sign in as `admin`. Retrieve the generated initial password with `docker compose exec grafana cat /credentials/grafana-admin/password`. If you change the password in Grafana, this file still holds the initial password.

## Connect Codex

After Codex has created its sessions directory, reapply with the Codex profile:

```sh
docker compose --profile codex up -d --wait
```

The collector reads `$HOME/.codex/sessions` through a read-only mount. Set `PLOW_CODEX_SESSIONS` to an absolute path if your sessions are elsewhere. Use the same profile and source path on subsequent reapplications. Start a new Codex session that runs a tool, then check **Source coverage → Measured** in **Runtime ranking** after the next publication. Codex calls linked to a T3 thread show their tool names and available redacted input previews in **Thread Details**. The waterfall uses a command category when the input supports one. Timing-only history keeps the generic **Codex tool call** label. The live collector follows new or updated session files. Overview's T3 and GitHub panels need their respective data sources.

## Connect T3 Code

Get the T3 orchestration origin and a read-scoped bearer token from the T3 operator. Put the token by itself in a private file readable by the collector. Set these values in the checkout’s `.env` or your Compose environment:

```dotenv
PLOW_T3_ORIGIN=https://t3.example.invalid
PLOW_T3_SCOPE=t3-local
PLOW_T3_READ_TOKEN_FILE=/absolute/private/path/t3-read-token
```

Use an HTTPS origin reachable from the container. For a T3 server on the same Linux host, set `PLOW_T3_NETWORK_MODE=host` and use its `http://127.0.0.1:PORT` origin if your Docker configuration supports host networking. Use a stable scope alias for each T3 installation. Keep the token value in its file and use mode `0600` or `0400`. The file must be readable by container UID 0, which maps to the daemon user with rootless Docker and normally to root with rootful Docker.

```sh
docker compose --profile t3 up -d --wait
```

The live collector supplies current thread observations and new activity. Add `--profile t3-backfill` to the same command to collect retained history. The two collectors preserve their checkpoints in one named volume. In Grafana, check the T3 live lane under **Plow health** for a successful read and **Active threads** in Overview for current activity.

After replacing the bearer file, recreate the services that mount it. Run `docker compose --profile t3 up -d --force-recreate t3-live`. If you enabled backfill, add `--profile t3-backfill` and `t3-backfill` to that command.

## Connect GitHub

Create a fine-grained token for each repository with **Actions: read** and **Pull requests: read**. Choose an expiration and store each token by itself in a private file named `github-read-<alias>`. Use file mode `0600` or `0400` and directory mode `0700`. The collector runs as UID 0 inside its container. With rootless Docker, the Docker daemon user owns the directory and files. With standard rootful Docker, root owns them.

Set these values in the checkout’s `.env` file or in the environment you use to run Compose. For `demo=your-org/your-repo`, the file is `github-read-demo` inside the credentials directory.

```dotenv
PLOW_GITHUB_REPOSITORIES=demo=your-org/your-repo
PLOW_GITHUB_CREDENTIAL_DIR=/absolute/private/path/plow-github
PLOW_GITHUB_ACTIONS_SINCE=2026-11-01T00:00:00Z
```

The Actions history floor must be a past UTC timestamp. Use comma-separated alias mappings for additional repositories. Keep the aliases and existing history floors stable. The credentials directory is mounted read-only. To rotate a token, atomically replace its file with the same ownership and mode. The collector reads it again on the next cycle. You can supply an externally refreshed GitHub App installation token through the same file.

```sh
docker compose --profile github up -d --wait
```

Enable both sources with `docker compose --profile codex --profile github up -d --wait` if needed. Open **Plow health** in Grafana and look for GitHub’s live and backfill lanes with a successful read. The collector also stages projected workflow step evidence when workflow logs are available. Set `PLOW_GITHUB_WORKFLOW_LOGS=0` to skip fetching workflow log archives. See the [collector guide](../../extract/readers/github/README.md) for coverage and rotation details.

## Stop, resume and upgrade

Use `docker compose stop` to stop the stack, then `docker compose up -d --wait` to resume. Include each enabled profile in both commands. To upgrade, check out the target release and reapply `up` with the same project and configuration. Back up the project's named volumes together, including the four credentials volumes. Removing the volumes deletes the credentials, capture checkpoints and stored data.

The startup jobs use shell for filesystem and process I/O. A credential job creates four independent random passwords, with one named volume per credential. The database owns its schema initialization through the tracked SQL migrations. Compose waits for migration before starting the worker, and waits for Restate registration before starting Grafana. Ranking and Overview publish every five minutes. Thread Details publishes every 15 minutes. PR cycle time publishes every hour. The [hosted Access deployment](../../dashboard/access/README.md) has its own configuration.

Run `bash platform/enablement/self-host/verify.sh` to check a fresh isolated Compose project, Grafana sign-in, scheduled publication, Codex collection and reapplication. The check follows a synthetic Codex rollout through Alloy and Loki to a classified thread interval in PostgreSQL alongside timing-only evidence.

Run `bash platform/enablement/self-host/verify-github.sh` to check GitHub profile startup and evidence delivery to Loki using a synthetic API.

Run `bash platform/enablement/self-host/verify-t3.sh` to check both T3 collectors and live observation delivery to Loki using a synthetic T3 endpoint.

### Standalone fixture network

The standalone verifier uses shell to allocate a unique, labelled Docker bridge before either image build. A temporary Compose override attaches the fixture to that bridge as its default network. On exit, the verifier tears down its Compose project and volumes before removing the bridge by Docker ID. The lookup requires both the exact project network name and the fixture label, including when allocation returns an error. The `--push` check validates the Compose configuration without allocating a network.

To replay an allocation refusal, prepend a disposable `docker` shim to `PATH` and run the standalone verifier. Have the shim forward Compose `config` and Docker `network ls` to the real CLI and return a distinct nonzero status from `network create`. Record the CLI calls. Expect the same exit status, an allocation error, no build or startup calls, and no removal call. This exercises the verifier without consuming a Docker subnet.

On a Docker daemon with room for an isolated project, forward `network create` and intercept the first build. Return a failure, or send SIGINT or SIGTERM to the verifier shell before exiting the shim. Expect the build failure status, 130, or 143 respectively. Check the logged project name and label and verify Docker no longer lists that network. In a successful run, use the same lookup after the verifier reports a pass.
