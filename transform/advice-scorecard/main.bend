import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../runtime/json.bend as W
import ../native/input.bend as In
import ../native/output.bend as Out
import ./score.bend as S

def read_stdin() -> IO(Result<&1,&1,U32 & String,String>):
  import "../native/stdin.c"

def zero(value: Maybe<&2,Nat>) -> Nat:
  match value:
    case Some{n}: n
    case None{}: 0n

def nat(doc: W.Value, key: String) -> Nat:
  zero(W.clock(doc,key))

def trial(+doc: W.Value) -> S.Trial:
  S.Trial{W.field(doc,"id"),W.field(doc,"mode"),W.field(doc,"intervention"),nat(doc,"registeredMs"),
    S.TrialWindow{nat(doc,"baselineFromMs"),nat(doc,"baselineToMs")},
    S.TrialWindow{nat(doc,"outcomeFromMs"),nat(doc,"outcomeToMs")},
    nat(doc,"minSamples"),nat(doc,"maxRatioBps")}

def receipt(+doc: W.Value) -> S.Receipt:
  S.Receipt{nat(doc,"runCreatedMs"),W.field(doc,"runId"),nat(doc,"attempt"),W.field(doc,"headSha"),
    W.field(doc,"jobId"),nat(doc,"stepNumber"),W.field(doc,"sourceDigest"),W.field(doc,"sourceClock"),
    W.field(doc,"sourceHour"),W.clock(doc,"sampleMs")}

def receipt_rows(rows: List<&2,W.Value>) -> List<&2,S.Receipt>:
  match rows:
    case []: []
    case doc <> rest: receipt(doc) <> receipt_rows(rest)

def publication_complete(partial: W.Value, conflicts: Maybe<&2,Nat>, rejected: Maybe<&2,Nat>) -> Bool:
  match partial conflicts rejected:
    case W.BoolValue{False{}} Some{0n} Some{0n}: True{}
    case _ _ _: False{}

def snapshot_rows(+pub: W.Value, receipts: W.Value) -> S.Snapshot:
  match receipts:
    case W.ArrayValue{rows}:
      +start = nat(pub,"window_start_ms")
      S.Snapshot{nat(pub,"cutoff_ms"),start,
        Bool.or(Nat.is_eq(start,0n),Bool.not(publication_complete(
          W.at(pub,"read_partial"),W.clock(pub,"conflicts"),W.clock(pub,"rejected")))),
        receipt_rows(rows)}
    case _: S.Snapshot{0n,0n,True{},[]}

def snapshot(+doc: W.Value) -> S.Snapshot:
  snapshot_rows(W.at(doc,"publication"),W.at(doc,"receipts"))

def sample_report(item: S.Sample) -> V.Json:
  match item:
    case S.Sample{S.Receipt{at,run,attempt,head,job,step,digest,clock,hour,ms},disposition}:
      J.obj([("runCreatedMs",Out.number(at)),("runId",J.str(run)),("attempt",Out.number(attempt)),
        ("headSha",J.str(head)),("jobId",J.str(job)),("stepNumber",Out.number(step)),
        ("sourceDigest",J.str(digest)),("sourceClock",J.str(clock)),("sourceHour",J.str(hour)),
        ("sampleMs",Out.optional(Nat,Out.number,ms)),("disposition",J.str(disposition))])

def cohort_report(result: S.Cohort, from: Nat, until: Nat) -> V.Json:
  match result:
    case S.Cohort{coverage,cutoff,count,median,rows}:
      J.obj([("fromMs",Out.number(from)),("untilMs",Out.number(until)),("cutoffMs",Out.number(cutoff)),
        ("coverage",J.str(coverage)),("sampleCount",Out.number(count)),
        ("medianMs",Out.optional(Nat,Out.number,median)),("receipts",Out.array(~S.Sample,~sample_report,rows))])

def report(prediction: S.Trial, result: S.Score) -> V.Json:
  match prediction result:
    case S.Trial{id,mode,intervention,registered,S.TrialWindow{a,b},S.TrialWindow{c,d},minimum,ratio} S.Score{status,baseline,outcome}:
      J.obj([("schema",J.str("plow-advice-scorecard-v1")),("trialId",J.str(id)),("mode",J.str(mode)),
        ("repository",J.str("tryapparent/plow")),("metric",J.str("platform-verifier-step-runtime-ms")),
        ("interventionCommit",J.str(intervention)),("registeredMs",Out.number(registered)),
        ("maxRatioBps",Out.number(ratio)),("minSamples",Out.number(minimum)),("status",J.str(status)),
        ("baseline",cohort_report(baseline,a,b)),("outcome",cohort_report(outcome,c,d))])

def evaluate(valid: Bool, +prediction: S.Trial, +request: V.Json) -> IO(Unit):
  match valid:
    case False{}: IO.die(Unit,1,"Invalid scorecard trial")
    case True{}:
      +baseline = snapshot(In.wire(8n,J.get(request,"baseline")))
      +outcome = snapshot(In.wire(8n,J.get(request,"outcome")))
      IO.print(J.print(report(prediction,S.evaluate(prediction,baseline,outcome))))

def run(parsed: Maybe<&2,V.Json>) -> IO(Unit):
  match parsed:
    case Some{+doc}:
      +prediction = trial(In.wire(4n,J.get(doc,"trial")))
      evaluate(S.valid(prediction),prediction,doc)
    case None{}: IO.die(Unit,1,"Expected a JSON scorecard request")

def main() -> IO(Unit):
  do IO<Unit>:
    read : Result<&1,&1,U32 & String,String> <- read_stdin()
    input : String <- IO.pass(String,read)
    run(J.parse(input))
