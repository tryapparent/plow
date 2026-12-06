import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../../runtime/json.bend as W
import ../../native/input.bend as I
import ../../native/output.bend as O
import ../anomalies.bend as Anomaly
import ./model-response.bend as Model

type Span is Data:
  Span{operation: String, start: Nat, amount: Nat, key: String}

type Cohorts is Data:
  Cohorts{operation: String, recent_count: Nat, recent_total: Nat, prior_count: Nat, prior_total: Nat}

type Comparison is Data:
  Comparison{operation: String, recent_total: Nat, prior_total: Nat, increase_bps: Nat}

type Assessment is Data:
  Assessment{eligible: Nat, outliers: List<&2,Comparison>}

def add_amount(found: Map<&2,Span> & Span, amount: Nat) -> Map<&2,Span>:
  match found:
    case (table,Span{operation,start,old,+id}):
      Map.set(&2,Span,table,id,Span{operation,start,Nat.add(old,amount),id})

def value(found: Maybe<&2,Nat>) -> Nat:
  match found:
    case Some{n}: n
    case None{}: 0n

def clock(doc: W.Value, key: String) -> Nat:
  value(W.clock(doc,key))

def add(+receipt: W.Value, spans: Map<&2,Span>) -> Map<&2,Span>:
  +key = W.key(W.field(receipt,"thread"),W.field(receipt,"span"))
  add_amount(Map.get(Span,Span{W.field(receipt,"operation"),clock(receipt,"start"),0n,key},spans,key),
    clock(receipt,"amount"))

def group(rows: V.Json, spans: Map<&2,Span>) -> Map<&2,Span>:
  match rows:
    case V.JCons{row,rest}: group(rest,add(I.wire(3n,row),spans))
    case _: spans

def model_spans(rows: List<&2,Model.Allocation>, +from: Nat, +spans: Map<&2,Span>) -> Map<&2,Span>:
  match rows:
    case []: spans
    case Model.Allocation{_,_,session,event,at,amount,Model.Response{response_at,_,kind}} <> rest:
      +key = W.key("model-response",W.key(session,event))
      model_spans(rest,from,Bool.pick(Map<&2,Span>,Nat.is_ge(at,from),
        Map.set(&2,Span,spans,key,Span{Model.operation(kind),response_at,amount,key}),spans))

def newer(a: Span, b: Span) -> Bool:
  match a b:
    case Span{_,+x,_,key} Span{_,+y,_,other}:
      Bool.pick(Bool,Nat.is_eq(x,y),String.is_lt(key,other),Nat.is_gt(x,y))

def accumulate(recent: Bool, prior: Bool, count: Cohorts, +amount: Nat) -> Cohorts:
  match recent prior count:
    case True{} _ Cohorts{name,n,total,p,old}: Cohorts{name,Nat.add(n,1n),Nat.add(total,amount),p,old}
    case _ True{} Cohorts{name,n,total,p,old}: Cohorts{name,n,total,Nat.add(p,1n),Nat.add(old,amount)}
    case _ _ count: count

def add_sample(+operation: String, amount: Nat, found: Map<&2,Cohorts> & Cohorts) -> Map<&2,Cohorts>:
  match found:
    case (table,Cohorts{name,+n,total,+p,old}):
      Map.set(&2,Cohorts,table,operation,accumulate(Nat.is_lt(n,10n),Nat.is_lt(p,50n),
        Cohorts{name,n,total,p,old},amount))

def sample(spans: List<&2,Span>, cohorts: Map<&2,Cohorts>) -> Map<&2,Cohorts>:
  match spans:
    case []: cohorts
    case Span{+operation,_,amount,_} <> rest:
      sample(rest,add_sample(operation,amount,Map.get(Cohorts,Cohorts{operation,0n,0n,0n,0n},cohorts,operation)))

def qualify(qualifies: Bool, operation: String, recent: Nat, prior: Nat, bps: Nat, out: List<&2,Comparison>) -> List<&2,Comparison>:
  match qualifies:
    case True{}: Comparison{operation,recent,prior,bps} <> out
    case False{}: out

def compare(operation: String, +recent: Nat, +prior: Nat, out: List<&2,Comparison>) -> List<&2,Comparison>:
  +bps = Anomaly.deviation_basis_points(recent,5n,prior)
  qualify(Nat.is_ge(bps,5000n),operation,recent,prior,bps,out)

def assess(cohorts: List<&2,Cohorts>, eligible: Nat, out: List<&2,Comparison>) -> Assessment:
  match cohorts:
    case []: Assessment{eligible,out}
    case Cohorts{operation,10n,recent,50n,prior} <> rest:
      assess(rest,Nat.add(eligible,1n),compare(operation,recent,prior,out))
    case _ <> rest: assess(rest,eligible,out)

def higher(a: Comparison, b: Comparison) -> Bool:
  match a b:
    case Comparison{x,_,_,+one} Comparison{y,_,_,+two}:
      Bool.pick(Bool,Nat.is_eq(one,two),String.is_lt(x,y),Nat.is_gt(one,two))

def encode(row: Comparison) -> V.Json:
  match row:
    case Comparison{operation,recent,prior,increase}:
      J.obj([("operation",J.str(operation)),("recentTotal",O.number(recent)),
        ("priorTotal",O.number(prior)),("increaseBps",O.number(increase))])

def status(complete: Bool, groups: Nat, eligible: Nat, outliers: Nat) -> String:
  match complete groups eligible outliers:
    case False{} _ _ _: "incomplete_collection"
    case _ 0n _ _: "zero_activity"
    case _ _ 0n _: "insufficient_history"
    case _ _ _ 0n: "no_outliers"
    case _ _ _ _: "outliers"

def model_field(rows: List<&2,Model.Allocation>) -> List<&1,String & V.Json>:
  match rows:
    case []: []
    case rows: [("modelAllocations",O.array(~Model.Allocation,~Model.encode,rows))]

def charge_field(rows: List<&2,Model.Allocation>) -> List<&1,String & V.Json>:
  match rows:
    case []: []
    case rows: [("chargeClocks",O.array(~Model.Allocation,~Model.encode_clock,rows))]

def report(+doc: W.Value, complete: Bool, +groups: Nat, assessment: Assessment,
    models: List<&2,Model.Allocation>, charges: List<&2,Model.Allocation>) -> V.Json:
  match assessment:
    case Assessment{+eligible,+outliers}:
      J.obj(("traceCutoffMs",O.number(clock(doc,"traceCutoffMs"))) <> ("spendCutoffMs",O.number(clock(doc,"spendCutoffMs"))) <>
        ("status",J.str(status(complete,groups,eligible,List.length(&2,Comparison,outliers)))) <> ("groups",O.number(groups)) <>
        ("eligible",O.number(eligible)) <> ("outliers",O.array(~Comparison,~encode,List.sort(~Comparison,~higher,outliers))) <>
        List.append(&1,String & V.Json,model_field(models),charge_field(charges)))

def evaluate_coverage(partial: Bool, +doc: W.Value, rows: V.Json) -> V.Json:
  match partial:
    case True{}: report(doc,False{},0n,Assessment{0n,[]},[],[])
    case False{}:
      +models = Model.resolve(doc,False{})
      spans = Map.values(&2,Span,model_spans(models,clock(doc,"comparisonWindowStartMs"),group(rows,Map.new(&2,Span))))
      +cohorts = Map.values(&2,Cohorts,sample(List.sort(~Span,~newer,spans),Map.new(&2,Cohorts)))
      report(doc,True{},List.length(&2,Cohorts,cohorts),assess(cohorts,0n,[]),models,Model.resolve(doc,True{}))

def evaluate(+doc: W.Value, rows: V.Json) -> V.Json:
  evaluate_coverage(W.flag(doc,"partial"),doc,rows)
