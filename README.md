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

[Website](https://plow.tryapparent.com/) · [Try the local demo](#try-the-local-demo)

## What you can see

- **Overview.** See provider run share, where measured time went, and observed phases for active threads.
- **Runtime ranking.** Open a ranked category and inspect its invocations and source receipts.
- **Plow health.** Check collector reports and the freshness and coverage of published snapshots.

[Dashboard guide](dashboard/README.md) · [Set up extraction for your own runs](extract/agent-setup.md)

## Try the local demo

From the repository root with Node 22.18+, Docker Compose, curl, jq, and OpenSSL, run the synthetic Grafana check. It starts an isolated stack, verifies prepared results through Grafana and Grafana MCP, and cleans up the stack.

```sh
bash dashboard/enablement/verify.sh
```

## Contribute

See [repository checks](.githooks/README.md) for local verification and [project instructions](AGENTS.md) for ownership, scope, and evidence privacy.
