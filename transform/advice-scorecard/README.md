# CI verifier advice scorecard

Replay one prediction about the elapsed Platform verifier step on Plow's
repository-policy pushes to `main`. The scorecard compares medians of prepared
first-attempt measurements in two half-open UTC windows. It checks whether the
outcome median is at most `maxRatioBps / 10000` times the baseline median.
Each scored window must have at least `minSamples` exact measurements and the
baseline median must be positive. The output retains the run, attempt, commit,
job, step and pinned source receipt for each selected observation, including
nonmeasured attempts and observations above the target.

The verdict `met` or `missed` applies to the threshold. Windows with too few
measurements, an open outcome or an evidence gap retain their rows and status.
Missing or disputed publication evidence, truncation that may affect the
window, and a measured observation without its source locator withhold a
verdict. A retained window has the documented limits of the CI verifier
publication, including unknown total source coverage. A successful observed
first attempt contributes when its Platform job and verifier step succeeded and
the step clocks were measured. Read the other attempt dispositions alongside
the comparison.

The compiler and stdin adapter are shared with Transform. A standalone native
entry point gives replay the same policy for private captures and synthetic
verification. This comparison uses published measurements and receipt
locators, so it needs no new data collector or service. Adjacent cohorts can
vary in cache state, job mix and concurrent repository changes. A median change
describes the observed cohort. Attributing it to a particular intervention needs
comparable job inventories or a controlled trial.

## Capture and replay

Use the existing [CI verifier Viewer query contract](../../dashboard/enablement/ci-verifier/README.md#investigate-a-ci-slowdown-through-grafana-mcp)
and substitute [evidence.sql](evidence.sql) for the example query. Save the JSON
text in the returned frame's first cell as a private file. The query returns the
latest 80 receipts. The evidence is usable for a window beyond the earliest
returned timestamp even if the query hit the cap. The policy treats a window
that includes or precedes that timestamp as potentially truncated.

Record a private trial JSON object with a stable `id`, a `mode` of
`historical` or `prospective`, the full `intervention` commit SHA,
`registeredMs`, `baselineFromMs`, `baselineToMs`, `outcomeFromMs`,
`outcomeToMs`, `minSamples`, and `maxRatioBps`. For historical replay
set `registeredMs` to zero and keep the result labeled historical. You can
use a single snapshot for both historical windows.

For a prospective trial, freeze the trial file and baseline evidence before
the outcome window begins. Record both SHA-256 digests with the registration
timestamp where they can be independently checked. The baseline cutoff must
be at or before registration. Capture new outcome evidence after the fixed
window and keep the original baseline. Replays use the same files and
scorecard version.

```sh
# Use the existing guarded runner on Clanker, with a private job directory.
t3-build -- node transform/advice-scorecard/build.ts "$job"
jq -n --slurpfile trial "$job/trial.json" --slurpfile baseline "$job/baseline.json" \
  --slurpfile outcome "$job/outcome.json" \
  '{trial: $trial[0], baseline: $baseline[0], outcome: $outcome[0]}' |
  "$job/advice-scorecard"
```

Run `t3-build -- bash transform/enablement/verify.sh --advice-scorecard` to
build the same executable and replay a synthetic miss, an exact threshold
match, a pending trial and evidence gaps. Only synthetic measurements belong
in the repository.
