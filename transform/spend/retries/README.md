# CI spend opportunities

The shortlist groups same-commit failure-to-success episodes by repository and workflow. An eligible workflow has verified recoveries on at least two distinct runs in the publication window. Multiple episodes on one run count once toward recurrence. The example is the latest verified recovery, with ties broken by run ID. The scheduled input supplies attempt inventory and last observed job completion bounds. Exact failed job or step attribution requires uniquely identified job and step receipts for the failed attempt. The current reader supplies attempt records, so the first ranking stays at attempt scope.

A candidate's estimate sums the reconciled requests with an exact GitHub run lookup action inside a verified recovery interval for that run. It is the estimated Standard-equivalent API spend associated with those actions. The sum is unknown when no associated request is priced. Price coverage is incomplete when any matched request is unpriced or any recovered run has no priced match. Publication coverage also retains incomplete source reads, incomplete target extraction, unverified CI runs, and ambiguous scoped request identities. Multiple surviving samples with the same `(sessionId, eventId)` leave that identity ambiguous for the ranking and receipt links. Exact replays already deduplicated by spend reconciliation do not create an ambiguity.

The ordering uses observed associated spend as the investigation priority because the evidence supports recurrence but lacks a counterfactual for avoidable spend. Priced candidates sort first by descending observed estimate, then recovered run count, then scoped workflow. Candidates with unknown prices sort by run count and scoped workflow. The panel shows up to three candidates, a shortfall when there are fewer, and an independent coverage status. No realized or projected savings are published.

The prepared shortlist joins no raw records at read time. Its evidence path pins repository, workflow and cutoff. The `plow_read.spend_opportunity_receipts` view resolves the scoped request to its stable usage and action locators and exact attempt pair. The UTC action clock lies strictly between the observed fail and recovery bounds. Coverage, price status, attribution revision and pricing revision are read at that cutoff. An older publication without the new ranking field stays readable and shows that the ranking is pending.

## Receipt coverage

The investigation summary counts observed usage and its priced subset from
the same scoped, deduplicated reconciliation used for the match decisions.
Only counted usage receipts enter the observed denominator. A usage gap can
leave a counted, priced receipt without an eligible exact action. Repeated
and uncertain samples stay outside the receipt counts. Distinct ambiguous
scoped IDs are reported separately and are excluded before the receipt
decision.

Each counted receipt that did not match contributes its existing decision
reason once. The exclusions distinguish an ineligible usage gap, a missing
exact action, an unknown literal target, unavailable CI run or completion
evidence, conflicting CI attempts, identity or clocks, an action outside
the recovery window, and an unverified explicit attempt. These counts describe
the evidence inspected in the publication. Source and target coverage flags
describe where that evidence may be incomplete.

## Draft overlap policy for future evidence families

Each family proposes a claim with scoped request identity, optional exact action/source receipt, exact run and episode identity, UTC bounds, cutoff and attribution revisions, nullable estimate and explicit coverage. Merge within one publication before computing any candidate totals. Take the price once from the reconciled usage receipt. Keep all compatible locators. Assign the price to one episode only when the evidence uniquely supports an owner. Otherwise expose the overlap as unresolved evidence and exclude it from ranked spend totals.

| Synthetic claims | Expected merged outcome |
| --- | --- |
| The same `(session-a, event-1)` appears twice for one CI episode at the same cutoff | One associated request and one estimate |
| CI and polling claim `(session-a, event-1)` with the same action locator and compatible bounds | One request and one estimate. Keep both receipts and require a unique episode owner before assigning dollars |
| CI and transport claim `(session-a, event-1)` for incompatible episodes or disagree on its action locator | One unresolved identity with both source receipts. No ranked dollars for it |
| CI claims `(session-a, event-1)`, and polling claims `(session-b, event-1)` | Two distinct identities. Each survives its family's evidence checks |
| Two compatible claims have no price in the reconciled usage receipt | One request with an unknown estimate |
| Claims carry different attribution revisions or cutoffs | Resolve each publication independently |

Enable cross-family ranking after the polling and transport adapters provide verified exact evidence.
