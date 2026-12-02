# Plow spend dogfooding

## Goal to start in this worktree

```text
/goal Reach 30 verified spend-waste dogfooding iterations for tryapparent/plow. Carry forward the verified count in SPEND-DOGFOODING.md. Start every analytics investigation in Grafana with Viewer access. A fresh Viewer must be able to find the candidate, understand the comparison windows and coverage, and verify the original finding through Grafana alone, down to its source receipts. Record each fact that requires another source, close that evidence gap in Plow, and replay the original task in Grafana before counting the iteration. For recurring questions, confirm that a person can find, understand, and act on the same finding through native Grafana and that an agent can reach equivalent evidence through MCP. Rank likely recurring savings from priced requests and traces, keep at least three supported opportunities visible when coverage allows, and report any shortfall. Fix one Plow-owned cause, ship through normal CI/CD, and record the evidence, delivery, and follow-up before moving on.
```

## Guardrails

- **Repository scope.** Select, delegate, implement, and count improvements to `tryapparent/plow` only. Scope repository-specific investigations to Plow. Shared telemetry can supply a bounded read-only cross-check when it is needed to prove Plow behavior.
- **Dashboard ownership.** This loop owns the right-hand spend side of Time & Tokens and its supporting evidence. The time loop owns the left-hand side. Coordinate shared changes. Use savings evidence independently of the existing spend categories and their attribution coverage.
- **Evidence and privacy.** Start every analytics investigation in Grafana with Viewer access. Record the effective UTC range, cutoff, publication, and missing coverage. Use bounded outside source reads to diagnose a specific gap and record which fact could only be established there. Keep raw inputs, real thread identifiers, private links, and private spend evidence in the originating thread. Commit synthetic fixtures only.
- **Prioritization.** Rank likely recurring savings by the strength of the evidence, frequency, and spend per comparable run. Leave fix effort and projected implementation spend out of the ranking. Retain the actual spend incurred by each fix in later analyses. Separate observed estimated spend from any projected or realized savings.
- **Delivery.** Give each change one implementation owner. Independent investigations and local proofs can run while CI is in flight. The coordinator owns integration, the exact-head PR watch, merge, and verification of landed CI and applicable automatic rollout. Manual rollouts, new spending, paid model evaluations, and production changes outside normal CI/CD require separate authorization.
- **Iteration credit.** For every remaining iteration, require the Grafana acceptance checks below, a shipped change that addresses a verified source of waste, and targeted proof on the delivered revision. Evidence and dashboard improvements are checkpoints unless they directly address the waste. Move to the next opportunity after both delivery and the Viewer replay pass. Measure realized savings when comparable runs become available. Stop after 30 verified iterations, an explicit pause, or a genuine blocker.

## Grafana acceptance for remaining iterations

1. Use a fresh Viewer session to find the candidate from Time & Tokens or a provisioned Grafana datasource. Retrieve the baseline and comparison windows, cutoff, coverage gaps, and amount or unknown status.
2. Verify the original finding using Grafana alone. Follow the candidate to its relevant traces or source receipts. The Viewer must have access to the receipt identities and facts needed to substantiate the claim.
3. If an analytics fact requires GitHub, a shell, direct database access, or another outside source, record the missing fact and the failed or missing Viewer path. Use the outside source to diagnose the gap. Expose the necessary evidence with Viewer permissions and replay the original investigation there before taking credit. Developers can still use their usual tools for diagnosis, implementation, testing, and delivery.
4. For recurring questions, verify that a person can find, understand, and act on the finding in native Grafana and that a fresh Viewer can reach equivalent evidence through MCP. Record both entry points, the result, and any remaining gap.

## Iteration

1. **Ask Plow first.** Freeze a seven-day UTC range. Open the deployed spend view and record its cutoff, effective coverage, unresolved receipts, and useful ranking or drill-down fields.
2. **Trace the spend.** Follow an exact priced receipt to its action, detailed trace, and relevant build or attempt. Check whether the work repeated without a meaningful input change. Keep costs with missing or ambiguous links unknown.
3. **Refresh the shortlist.** Keep at least three distinct evidence-backed opportunities visible when coverage supports them. Show the real shortfall and investigate the missing evidence. Record the expected recurring savings and its basis, including any unresolved causal link.
4. **Fix one driver.** Ship the strongest Plow-owned improvement through existing CI and rollout. If an evidence gap blocks selection or verification, improve the supporting Plow data or interface and rerun the same investigation.
5. **Verify and record.** Confirm CI on the exact landed revision and the applicable rollout. Rerun the target workflow or use the documented targeted engineering proof. Replay the original analytics task as a fresh Grafana Viewer and record the evidence path, observed behavior, limits, and next opportunity. Keep the fix's actual spend available for the next iteration.

## Feedback checklist

Add distinct evidence gaps and recurring waste cases here, with a precise acceptance check. Add repeated sightings to the existing item. Keep working hypotheses separate from the ranked opportunities.

- [x] **Give the native compiler enough heap in the Platform image.** Two observed image builds ran out of heap. The landed change gives the native build its own heap allowance. Exact main CI and the automatic rollout passed. [PR #327](https://github.com/tryapparent/plow/pull/327) · [Main CI](https://github.com/tryapparent/plow/actions/runs/46861069608)
- [x] **Retain exact tool-action evidence on a spend receipt.** Keep one action locator when a request has a single observed action in an explicit turn. Compatible retained action replays preserve that turn and locator. Verified through the delivered collector, worker, and Grafana. [PR #329](https://github.com/tryapparent/plow/pull/329) · [PR #339](https://github.com/tryapparent/plow/pull/339) · [Main CI for #339](https://github.com/tryapparent/plow/actions/runs/46914239079)
- [ ] **Expose recurring CI recoveries and shortlist coverage.** Show verified same-commit failure-to-success retries, a representative failed attempt, and the shortfall when the evidence supports fewer than three candidates. Verify the saved target through the deployed Viewer. [PR #343](https://github.com/tryapparent/plow/pull/343)
- [ ] **Measure observed investigation spend between failure and recovery.** Link a request only when its exact action names the GitHub target and falls inside the verified same-commit recovery interval. Verify through the scheduled publication, including null cost when no priced request matches and identical existing receipt and spend totals for the same input.
- [ ] **Prevent guarded Plow pushes from repeating checks after a transport interruption.** Two Plow push attempts dropped their SSH connection late in verification. Verify a repeatable guarded path with the full hook suite and exact remote head. Record the repeat-check cost when it can be linked to priced receipts. [Time-loop PR #342](https://github.com/tryapparent/plow/pull/342) · [Spend-loop PR #343](https://github.com/tryapparent/plow/pull/343)
- [ ] **Acquire the fixture network before expensive image builds.** A Platform verification run built images before its network allocation failed. Confirm whether another run hits the same limit. Verify early failure before builds and checked cleanup of the fixture's own network on success, failure, and interruption.
- [ ] **Retry exact-project Dashboard fixture teardown.** A verified Docker outage blocked cleanup, and the same unattached bridge remained allocated. Exercise recovery and persistent outage against a disposable Docker fixture. Check that the owned bridge disappears after recovery, unrelated bridges stay untouched, and scratch secrets are removed in both cases.

## Current goal

**1 of 30 verified.** The prior verified iteration carries forward. The Grafana acceptance checks apply to all remaining iterations. Dashboard and data checkpoints are recorded separately.

| Iteration | Driver and baseline | Delivered fix and verification | Follow-up |
| --- | --- | --- | --- |
| 1 | Two observed native compiler heap failures repeated Platform image build work. | Increased the native compiler heap allowance. [PR #327](https://github.com/tryapparent/plow/pull/327) merged as `5aa6d1537f1ad`. [Exact main CI](https://github.com/tryapparent/plow/actions/runs/46861069608), automatic rollout, and runtime verification passed. | Measure recurrence and realized spend on comparable Platform builds. Preserve the fix's actual spend in the analysis. |

### Current opportunities and coverage

- **Guarded push transport.** Two interrupted Plow pushes restarted at least nine verification scopes. Plow linked the launch and retry requests for one episode. The full episode cost and realized savings remain unknown. Clanker's default SSH configuration had keepalives disabled. A local Git proof confirmed that adding keepalives preserves hook rejection, exact leases, and explicit transport overrides.
- **Investigation after CI failures.** The cadence and identity of recoveries provide a lead. The live spend view has yet to confirm comparable Plow-only investigation costs or identify a specific waste driver from those costs. PR #343 and the exact receipt join address that evidence gap.
- **Shortfall.** One Plow-only opportunity has both observed recurrence and a direct improvement candidate. The fixture network failure has one recorded occurrence. Reassess after the recovery panel is live and keep unsupported cases outside the ranking.

### Open Grafana evidence gaps

- **Guarded push transport.** The existing Viewer route did not establish the SSH interruption, which verification scopes restarted, or how the retry reused the same head and lease. Local logs and bounded retained source records supplied those facts. The Viewer replay needs the transport outcome, the repeated verification, and the original and retry request receipts on one evidence path.
- **CI recovery investigation.** A link to an external GitHub attempt cannot substantiate the analytics finding from Viewer access alone. The Grafana path needs both attempt outcomes and clocks, the common commit, and the source receipts for any linked priced requests.
- **Fixture network allocation and cleanup.** Local verifier logs and Docker metadata established the address-pool failure and a separate failed teardown. Grafana does not yet expose the fixture phase, allocation failure, or exact cleanup result needed to verify either finding.

### Delivery checkpoints

| Change | Evidence | Remaining verification |
| --- | --- | --- |
| Recurring recovery panel | The rebased `ebc1ac9f46b9` head passed the local guard and reached GitHub. An unchanged Extract inspection compile exited with SIGSEGV in the hosted Platform check, which was rerun on the same head. | Wait on the existing PR watch, verify exact landed CI and automatic rollout, then replay the deployed Viewer query. [PR #343](https://github.com/tryapparent/plow/pull/343) |
| Exact retry investigation cost | The real Extract reader, compact input, and native Transform passed the synthetic join proof with existing receipt output preserved. The isolated scheduled publication passed through Loki, Restate, PostgreSQL, and Grafana. | Publish through normal CI/CD, then replay the original Plow-only investigation and its source receipts in a fresh Viewer session. Verify the recurring finding in native Grafana and MCP before using it to rank savings. |
| Guarded push transport | The new entry point applies SSH keepalives before Git opens the transport. Local Git verified the arguments, hook rejection, and exact leases. | Run the owner hook suite and a guarded push through the new entry point, then verify the exact landed revision. |
