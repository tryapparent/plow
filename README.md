![The Long Field, Plow’s landing page photograph](public/assets/field.jpg)

<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="public/assets/plow-cream.png">
    <img src="public/assets/plow-ink.png" width="140" alt="Plow">
  </picture>
</h1>

<p align="center"><strong>Know your ground.</strong></p>

<p align="center">
  <a href="ARCHITECTURE.md"><img src="https://img.shields.io/badge/Documentation-392820?style=flat-square" alt="Documentation"></a>
  <a href="https://discord.gg/ZRGZwV32M"><img src="https://img.shields.io/badge/Discord-392820?style=flat-square&amp;logo=discord&amp;logoColor=white" alt="Discord"></a>
  <a href="https://github.com/tryapparent/plow/issues"><img src="https://img.shields.io/badge/GitHub-Issues-392820?style=flat-square&amp;labelColor=1a130d&amp;logo=github" alt="GitHub Issues"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-392820?style=flat-square&amp;labelColor=1a130d" alt="License: MIT"></a>
  <a href="https://github.com/tryapparent"><img src="https://img.shields.io/badge/Project-Apparent-392820?style=flat-square&amp;labelColor=1a130d" alt="An Apparent project"></a>
</p>

**See where your coding agents spend time waiting.** Plow brings run, tool, and CI timing into Grafana so you can follow a slowdown back to the evidence.

[Website](https://plow.tryapparent.com/) · [Self-host Plow](#self-host-plow) · [Try the local demo](#try-the-local-demo)

## What you can see

- **Time and Tokens.** See where measured time went, browse activity by thread, and inspect its waterfall.
- **Plow health.** Check collector reports and the freshness and coverage of published snapshots.

If you already have a Plow Grafana Viewer connection, [get a first decision from observed agent sessions](dashboard/access/repository-readout/README.md#get-a-first-decision). Use GitHub `owner/repo` to look up linked delivery evidence.

[Dashboard guide](dashboard/README.md) · [Set up extraction for your own runs](extract/agent-setup.md)

## Self-host Plow

Clone the repository on a Linux host with Docker and Docker Compose 2.24.4 or newer. From the checkout root, run:

```sh
docker compose up -d --wait
```

Open <http://localhost:3000> and sign in as `admin`. Read the generated initial password with:

```sh
docker compose exec grafana cat /credentials/grafana-admin/password
```

The first start builds the Plow images, initializes PostgreSQL, and starts the time, spend, thread trace, and PR cycle time schedules. Connect a source to populate the dashboards. See the [self-hosting guide](platform/self-host/README.md) for Codex setup and persistence.

## Try the local demo

Use the [synthetic delivery demo](dashboard/enablement/demo/README.md) to follow an agent change from its first thread to verified customer access. Compare the effect of a shorter CI queue and open the underlying delivery evidence in a local Grafana instance.

From the repository root with Docker Compose, run:

```sh
docker compose -f dashboard/enablement/demo/compose.yaml up -d --build --wait
docker compose -f dashboard/enablement/demo/compose.yaml port grafana 3000
```

Open `http://127.0.0.1:<port>/d/plow-vision-demo/delivery-demo` with the reported port.

For the broader Dashboard integration check, run the following with Node 22.18+, Docker Compose, curl, jq, and OpenSSL. It verifies prepared results through Grafana and Grafana MCP and cleans up the isolated stack.

```sh
bash dashboard/enablement/verify.sh
```

## Contribute

See [repository checks](platform/enablement/git/README.md) for local verification and [project instructions](AGENTS.md) for ownership, scope, and evidence privacy.
