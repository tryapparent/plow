# Transform CLI

The Node host decodes the versioned evidence envelope, invokes compiled Bend2 and serializes its report. See [Transform](../README.md) for the ranking and overview request formats and compiler commands.

Run `bash transform/enablement/verify.sh` to build and exercise both packaged policies with synthetic evidence.

Compile the thread waterfall with `node transform/cli/main.ts --compile-thread-trace DIRECTORY`. The Grafana adapter sends a `threadTrace` request with the scoped thread key, bounded clock window and Loki records. Bend2 returns selected spans and coverage. The datasource encodes the spans for Tempo.
