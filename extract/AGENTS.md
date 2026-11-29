# Extract

Keep common collection, spooling, delivery, and readback harness-independent. Put harness-specific readers, foreign-format decoders, and collector adapters under `harness/<name>/`. Keep source registration in the shared wiring and preserve existing receiver positions and evidence identities when moving it.

Extract equivalent evidence from every supported harness whenever its available source exposes it. Apply the same completeness standard to session and event identities, tool calls and results, model and usage counters, timestamps, durations, and provenance. When adding a fact for one harness, review the other harnesses in the same change and capture their equivalent facts where available. Record source-specific gaps and show them with representative synthetic input through the collection entry point.

Preserve source-native meaning, clock precision, and replay identity. Leave unavailable facts unknown and keep observation clocks separate. Keep the established privacy projection. Transform owns semantic normalization, identity reconciliation, pairing, attribution, and comparisons.
