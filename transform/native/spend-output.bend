import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ./output.bend as O
import ./ranking-output.bend as Evidence
import ../runtime/event.bend as E
import ../spend/pricing.bend as P
import ../spend/reconcile.bend as R
import ../spend/report.bend as S
import ../spend/report/claims.bend as Claims
import ../spend/report/provider-usage.bend as Provider
import ../runtime/json.bend as W
import ../spend/attribution.bend as A
import ../spend/summary.bend as B
import ../spend/ci-retries.bend as CI
import ../spend/retries/retry-investigation.bend as Investigation
import ../spend/retries/retry-summary.bend as RetrySummary
import ../overview/anomalies.bend as Anomaly
import ./spend/investigation-receipts.bend as InvestigationReceipts
import ../spend/retries/opportunities.bend as Opportunities

type InvestigationReport is Data:
  InvestigationReport{ciSourcePartial: Bool, targetPartial: Bool, summary: RetrySummary.Summary,
    matches: List<&2,Investigation.Receipt>, opportunities: Opportunities.Ranking}

def estimate(value: P.Estimate) -> List<&1,String & V.Json>:
  match value:
    case P.Estimated{amount}: [("status",J.str("estimated")),("estimatedUsdNano",O.number(amount))]
    case P.Unpriced{reason}: [("status",J.str(reason)),("estimatedUsdNano",V.JNull{})]

def decision(value: R.Decision) -> List<&1,String & V.Json>:
  match value:
    case R.Count{priced,gap}: ("usageGap",J.bool(gap)) <> estimate(priced)
    case R.Repeated{}: [("status",J.str("repeated")),("estimatedUsdNano",V.JNull{})]
    case R.Uncertain{reason}: [("status",J.str(reason)),("estimatedUsdNano",V.JNull{})]

def category(activity: A.Activity) -> V.Json:
  match activity:
    case A.Observed{label,_}: J.str(label)
    case _: V.JNull{}

def activity_reference(activity: A.Activity, ref: Maybe<&2,E.Reference>) -> V.Json:
  match activity:
    case A.Observed{_,_}: O.optional(E.Reference,Evidence.reference,ref)
    case _: V.JNull{}

def activity_status(activity: A.Activity) -> V.Json:
  match activity:
    case A.Observed{_,_}: J.str("classified")
    case A.Mixed{}: J.str("mixed_actions")
    case A.Unclassified{}: J.str("unclassified_action")
    case A.NoAction{}: J.str("no_attributable_action")
    case A.ModelResponse{_}: J.str("model_response")
    case A.ProviderRequest{}: J.str("provider_request")
    case A.ContextCompaction{}: J.str("context_compaction")
    case A.TurnMismatch{}: J.str("turn_mismatch")
    case A.AmbiguousTurn{}: J.str("ambiguous_turn")

def action_evidence(invocation: Maybe<&2,String>, locator: Maybe<&2,E.Reference>,
    tail: List<&1,String & V.Json>) -> List<&1,String & V.Json>:
  match invocation locator:
    case Some{id} Some{ref}: ("sourceAction",J.obj([("invocationId",J.str(id)),("reference",Evidence.reference(ref))])) <> tail
    case _ _: tail

def response_evidence(activity: A.Activity, locator: Maybe<&2,E.Reference>, tail: List<&1,String & V.Json>) -> List<&1,String & V.Json>:
  match activity locator:
    case A.ModelResponse{_} Some{ref}: ("sourceResponse",Evidence.reference(ref)) <> tail
    case A.ProviderRequest{} Some{ref}:
      ("sourceResponse",J.obj(("kind",J.str("provider_usage")) <> Evidence.reference_fields(ref))) <> tail
    case A.ContextCompaction{} Some{ref}:
      ("sourceResponse",J.obj(("kind",J.str("context_compaction")) <> Evidence.reference_fields(ref))) <> tail
    case _ _: tail

def charge_field(witness: Maybe<&2,E.Reference>, tail: List<&1,String & V.Json>) -> List<&1,String & V.Json>:
  match witness:
    case Some{ref}: ("sourceCharge",Evidence.reference(ref)) <> tail
    case None{}: tail

def sample(value: S.Sample, providers: Map<&2,Claims.Slot>) -> V.Json:
  match value:
    case S.Sample{+session,+at,event,+ref,+result,+activity,+action_ref,_,single,_}:
      +clock = Provider.priced_clock(result,providers,session,at,ref)
      J.obj(("sessionId",J.str(session)) <> ("timestampMs",O.number(at)) <> ("eventId",J.str(event)) <>
        ("reference",Evidence.reference(ref)) <> ("activity",category(activity)) <>
        ("activityStatus",activity_status(activity)) <> ("activityReference",activity_reference(activity,action_ref)) <>
        charge_field(clock,response_evidence(activity,action_ref,action_evidence(single,action_ref,decision(result)))))

def sample_cells(rows: List<&2,S.Sample>, +providers: Map<&2,Claims.Slot>) -> V.Json:
  match rows:
    case []: V.JNil{}
    case row <> rest: V.JCons{sample(row,providers),sample_cells(rest,providers)}

def totals(value: B.Totals) -> V.Json:
  match value:
    case B.Totals{cost,implementation,priced,unknown,unattributed,requests,tokens}:
      J.obj([("estimatedUsdNano",O.number(cost)),("implementationUsdNano",O.number(implementation)),
        ("pricedRequests",O.number(priced)),("unpricedReceipts",O.number(unknown)),("unattributedRequests",O.number(unattributed)),
        ("usageRequests",O.number(requests)),("reportedTokens",O.number(tokens))])

def bucket(value: B.Category) -> V.Json:
  match value:
    case B.Category{name,counts}: J.obj([("activity",J.str(name)),("totals",totals(counts))])

def provider(value: B.Category) -> V.Json:
  match value:
    case B.Category{name,B.Totals{_,_,_,_,_,requests,_}}:
      J.obj([("provider",J.str(name)),("requestCount",O.number(requests))])

def day(value: B.Point) -> V.Json:
  match value:
    case B.Point{start,point,daily,cumulative}:
      J.obj([("dayMs",O.number(start)),("pointMs",O.number(point)),("daily",totals(daily)),("cumulative",totals(cumulative))])

def hour(value: B.Point) -> V.Json:
  match value:
    case B.Point{start,point,hourly,cumulative}:
      J.obj([("hourMs",O.number(start)),("pointMs",O.number(point)),("hourly",totals(hourly)),("cumulative",totals(cumulative))])

def anomaly(value: Anomaly.Anomaly) -> V.Json:
  match value:
    case Anomaly.Anomaly{metric,category,activity,at,observed,baseline,n,bps,ref,_,
        Anomaly.Comparison{recent,prior_mean,recent_mean},_}:
      J.obj([("metric",J.str(metric)),("category",J.str(category)),("activity",J.str(activity)),
        ("timestampMs",O.number(at)),("observed",O.number(observed)),("baseline",O.number(baseline)),
        ("sampleSize",O.number(n)),("deviationBasisPoints",O.number(bps)),("reference",Evidence.reference(ref)),
        ("comparison",J.obj([("recentSampleSize",O.number(recent)),("priorPerObservation",O.number(prior_mean)),
          ("recentPerObservation",O.number(recent_mean))]))])

def ci_group(value: CI.Group) -> V.Json:
  match value:
    case CI.Group{repo,workflow,count,example,failed,at}:
      J.obj([("repository",J.str(repo)),("workflowId",J.str(workflow)),("recoveredRuns",O.number(count)),
        ("exampleRunId",J.str(example)),("failedAttempt",O.number(failed)),("recoveredAtMs",O.number(at))])

def ci_receipt(value: CI.Receipt) -> V.Json:
  match value:
    case CI.Receipt{attempt,at,+event}:
      J.obj([("attempt",O.number(attempt)),("lastJobCompletedMs",O.number(at)),
        ("receipt",Bool.pick(V.Json,String.is_empty(event),V.JNull{},J.str(event)))])

def ci_recovery(value: CI.Run) -> V.Json:
  match value:
    case CI.Run{repo,workflow,id,head,failed,recovered}:
      J.obj([("repository",J.str(repo)),("workflowId",J.str(workflow)),("runId",J.str(id)),
        ("headSha",J.str(head)),("failed",ci_receipt(failed)),("recovered",ci_receipt(recovered))])

def ci_recovery_field(enabled: Bool, recoveries: List<&2,CI.Run>) -> List<&1,String & V.Json>:
  match enabled:
    case True{}: [("ciRecoveryEvidence",O.array(~CI.Run,~ci_recovery,recoveries))]
    case False{}: []

def ci_field(value: Maybe<&2,CI.Report>, with_evidence: Bool) -> List<&1,String & V.Json>:
  match value:
    case Some{CI.Report{partial,conflicts,missing,groups,recovered}}:
      ("ciRetries",J.obj([("partial",J.bool(partial)),("conflictingAttempts",O.number(conflicts)),
        ("attemptsWithoutCompletionClock",O.number(missing)),
        ("groups",O.array(~CI.Group,~ci_group,groups))])) <> ci_recovery_field(with_evidence,recovered)
    case None{}: []

def priced_estimate(priced: Nat, amount: Nat) -> V.Json:
  match priced:
    case 0n: V.JNull{}
    case _: O.number(amount)

def investigation_totals(value: RetrySummary.Totals) -> List<&1,String & V.Json>:
  match value:
    case RetrySummary.Totals{matched,+priced,amount,runs}:
      [("matchedRequests",O.number(matched)),("pricedRequests",O.number(priced)),
        ("matchedRuns",O.number(Map.size(&2,Bool,runs))),("estimatedUsdNano",priced_estimate(priced,amount))]

def investigation_workflow(value: RetrySummary.Workflow) -> V.Json:
  match value:
    case RetrySummary.Workflow{repo,workflow,totals}: J.obj(("repository",J.str(repo)) <> ("workflowId",J.str(workflow)) <>
      investigation_totals(totals))

def opportunity(value: Opportunities.Candidate) -> V.Json:
  match value:
    case Opportunities.Candidate{CI.Group{repo,workflow,runs,example,failed,at},matched,priced,priced_runs,amount}:
      J.obj([("repository",J.str(repo)),("workflowId",J.str(workflow)),("recoveredRuns",O.number(runs)),
        ("exampleRunId",J.str(example)),("failedAttempt",O.number(failed)),("recoveredAtMs",O.number(at)),
        ("matchedRequests",O.number(matched)),("pricedRequests",O.number(priced)),("pricedRuns",O.number(priced_runs)),
        ("associatedUsdNano",O.optional(Nat,O.number,amount))])

def opportunities(value: Opportunities.Ranking) -> V.Json:
  match value:
    case Opportunities.Ranking{unknown,ambiguous,rows}:
      J.obj([("revision",J.str("ci-recovery-opportunities-v1")),("unverifiedRuns",O.number(unknown)),
        ("ambiguousRequests",O.number(ambiguous)),("candidates",O.array(~Opportunities.Candidate,~opportunity,rows))])

def exclusion_fields(rows: List<&2,RetrySummary.Exclusion>) -> List<&1,String & V.Json>:
  match rows:
    case []: []
    case RetrySummary.Exclusion{reason,count} <> rest: (reason,O.number(count)) <> exclusion_fields(rest)

def investigation_coverage(value: RetrySummary.Coverage) -> V.Json:
  match value:
    case RetrySummary.Coverage{observed,priced,ambiguous,exclusions}:
      J.obj([("observedReceipts",O.number(observed)),("pricedReceipts",O.number(priced)),
        ("ambiguousReceiptIds",O.number(ambiguous)),
        ("exclusions",J.obj(exclusion_fields(Map.values(&2,RetrySummary.Exclusion,exclusions))))])

def investigation_field(value: Maybe<&2,InvestigationReport>, spend_partial: Bool) -> List<&1,String & V.Json>:
  match value:
    case Some{InvestigationReport{ci_partial,target_partial,RetrySummary.Summary{exact,targets,totals,workflows,coverage},matches,ranking}}:
      [("ciInvestigationEvidence",InvestigationReceipts.evidence(matches)),("spendOpportunities",opportunities(ranking)),
        ("ciInvestigation",J.obj(("ciSourcePartial",J.bool(ci_partial)) <> ("spendSourcePartial",J.bool(spend_partial)) <>
        ("targetPartial",J.bool(target_partial)) <> ("exactActionRequests",O.number(exact)) <> ("knownRunTargetRequests",O.number(targets)) <>
        ("coverage",investigation_coverage(coverage)) <> ("workflows",O.array(~RetrySummary.Workflow,~investigation_workflow,workflows)) <> investigation_totals(totals)))]
    case None{}: []

def with_evidence(investigation: Maybe<&2,InvestigationReport>) -> Bool:
  match investigation:
    case Some{_}: True{}
    case None{}: False{}

def summary(value: B.Summary, evaluation: Anomaly.Evaluation, +source_partial: Bool, ci: Maybe<&2,CI.Report>,
    +investigation: Maybe<&2,InvestigationReport>) -> V.Json:
  match value evaluation:
    case B.Summary{counts,categories,providers,days,hours} Anomaly.Evaluation{Anomaly.Coverage{status,recent,eligible},anomalies}:
      J.obj(List.append(&1,String & V.Json,[("totals",totals(counts)),("categories",O.array(~B.Category,~bucket,categories)),
        ("providers",O.array(~B.Category,~provider,providers)),
        ("days",O.array(~B.Point,~day,days)),("hours",O.array(~B.Point,~hour,hours)),("anomalyRevision",J.str(Anomaly.revision())),
        ("anomalyCoverage",J.obj([("status",J.str(status)),("recentGroups",O.number(recent)),
          ("eligibleGroups",O.number(eligible)),("sourcePartial",J.bool(source_partial))])),
        ("anomalies",O.array(~Anomaly.Anomaly,~anomaly,anomalies))],
        List.append(&1,String & V.Json,ci_field(ci,with_evidence(investigation)),investigation_field(investigation,source_partial))))

def encode_report(value: S.Report, +providers: Map<&2,Claims.Slot>, ci: Maybe<&2,CI.Report>,
    investigation: Maybe<&2,InvestigationReport>) -> V.Json:
  match value:
    case S.Report{+from,+cutoff,+partial,source_partial,unknown,+samples}:
      J.obj([("windowStartMs",O.number(from)),("cutoffMs",O.number(cutoff)),("pricingRevision",J.str(P.revision())),
        ("attributionRevision",J.str(A.revision())),("partial",J.bool(partial)),("unresolvedReceipts",O.number(unknown)),
        ("summary",summary(B.summary(samples,from,cutoff),Anomaly.evaluate(partial,B.observations(samples),from,cutoff),
          source_partial,ci,investigation)),
        ("samples",V.JArr{sample_cells(samples,providers)})])


def report(+value: S.Report, rows: List<&2,W.InputRow>, ci: Maybe<&2,CI.Report>, investigation: Maybe<&2,InvestigationReport>) -> V.Json:
  match value:
    case S.Report{_,_,True{},_,_,_}: encode_report(value,Map.new(&2,Claims.Slot),ci,investigation)
    case _:
      +providers = Provider.index(rows,Map.new(&2,Claims.Slot))
      encode_report(S.provider_evidence(value,providers),providers,ci,investigation)
