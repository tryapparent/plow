# Transform

Keep shared models, pairing, attribution, coverage, and ranking harness-independent. Map harness-specific receipts into shared models in Bend2 modules under `runtime/harness/` for runtime evidence.

Transform equivalent facts from every supported harness into the same shared fields whenever the evidence supports them. When adding a mapping for one harness, review the other harnesses in the same change and map their corresponding evidence where available. Preserve source references, identity scope, clock semantics, and the distinction between per-event and cumulative usage. Leave unsupported fields unknown. Apply the same policy to equivalent evidence from different harnesses and document material differences in source coverage.

Verify parity through the compiled stage entry point with representative synthetic receipts, including a missing-clock case and replay. Follow the repository rule for integration verification.
