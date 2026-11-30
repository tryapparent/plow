# Transform CLI

The Node host decodes the versioned evidence envelope, invokes compiled Bend2 and serializes its report. See [Transform](../README.md) for the ranking and overview request formats and compiler commands.

Run `bash transform/enablement/verify.sh` to build and exercise both packaged policies with synthetic evidence.

Compile the thread waterfall with `node transform/cli/main.ts --compile-thread-trace DIRECTORY`. Platform sends `mode: "transform-thread-traces"`, the bounded `windowStartMs`, `cutoffMs` and `observedMs` clocks, coverage flags and Extract evidence envelopes. Bend2 emits a versioned publication of spans and coverage grouped by scoped thread key. Codex tool calls use the runtime pairing rules and a unique recorded T3 session owner. A uniquely enclosing T3 run becomes the parent when available. An inter-run interval can be attributed to human input or a T3 notification only when local trigger evidence shares the next run’s request clock. Unknown or overlapping agent timing prevents classifying a gap as idle.

A repeat read of an otherwise identical GitHub attempt can omit its PR association. Keep the known association when both observations carry the same source revision. Disputed GitHub records leave CI coverage partial. Jobs and steps can still link if the attempt records agree on the repository, run, attempt, head SHA and pull request. Incomplete CI scans or disputed thread ownership withhold CI attribution.
