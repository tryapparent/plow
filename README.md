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

[![Plow in Grafana showing one tool call that took two seconds and a second call with an unknown end time and duration](public/readme/run-breakdown.png)](public/readme/run-breakdown.png)

*Grafana with synthetic Codex and T3 data. Plow shows a measured two-second tool call and marks the incomplete call’s duration as unknown.*

## What you can see

- **Run evidence.** See when individual tool calls started and ended, how long they took, and where a timestamp is missing.
- **Agent activity.** Inspect tool and provider timing, then open the run behind an interval.
- **CI timing.** Follow linked GitHub Actions attempts and see queue time and job execution separately where the source records both.

[Activity, historical runs, and traces](dashboard/legacy/README.md) · [Runtime ranking candidate](dashboard/README.md)

For coding agents, [set up extraction for your own runs](extract/agent-setup.md).

## Try the local demo

[Open the synthetic run in your browser](platform/legacy/README.md)

For an automated check, run this from the repository root with Node 22.18+, Docker Compose, curl, jq, and OpenSSL. It starts an isolated Grafana stack, checks the same fixture through Grafana and Grafana MCP, and cleans up the stack.

```sh
bash platform/enablement/legacy.sh
```

## Contribute

See [repository checks](.githooks/README.md) for local verification and [project instructions](AGENTS.md) for ownership, scope, and evidence privacy.
