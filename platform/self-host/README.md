# Self-host Plow

On Linux with Docker and Docker Compose 2.24.4 or newer, run `docker compose up -d --wait` from the repository root. The first build needs access to the upstream image registries and build dependencies. The project is named `plow-self-host`. Grafana is the only service published on the host and binds to IPv4 loopback. If port 3000 is in use, set `PLOW_GRAFANA_PORT` when running Compose and open Grafana on that port.

Open <http://localhost:3000> and sign in as `admin`. Retrieve the generated initial password with `docker compose exec grafana cat /credentials/grafana-admin/password`. If you change the password in Grafana, this file still holds the initial password.

## Connect Codex

After Codex has created its sessions directory, reapply with the Codex profile:

```sh
docker compose --profile codex up -d --wait
```

The collector reads `$HOME/.codex/sessions` through a read-only mount. Set `PLOW_CODEX_SESSIONS` to an absolute path if your sessions are elsewhere. Use the same profile and source path on subsequent reapplications. Start a new Codex session that runs a tool, then check **Source coverage → Measured** in **Runtime ranking** after the next publication. Codex session files supply tool-call timing. Command categories require additional command evidence. The live collector follows new or updated session files. Overview's T3 and GitHub panels need their respective data sources.

## Stop, resume and upgrade

Use `docker compose stop` to stop the stack, then `docker compose up -d --wait` to resume. Include `--profile codex` in both commands if you enabled capture. To upgrade, check out the target release and reapply `up` with the same project and configuration. Back up the project's named volumes together, including the four credentials volumes. Removing the volumes deletes the credentials, capture checkpoints and stored data.

The startup jobs use shell for filesystem and process I/O. A credential job creates four independent random passwords, with one named volume per credential. The database owns its schema initialization through the tracked SQL migrations. Compose waits for migration before starting the worker, and waits for Restate registration before starting Grafana. The scheduled publications run every five minutes. The [hosted Access deployment](../../dashboard/access/README.md) has its own configuration.

Run `bash platform/self-host/verify.sh` to check a fresh isolated Compose project, Grafana sign-in, scheduled publication, Codex collection and reapplication.
