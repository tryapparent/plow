import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../../native/output.bend as O
import ../../native/ranking-output.bend as Evidence
import ../../runtime/event.bend as E
import ../../runtime/json.bend as W
import ../../thread-trace/spend/run-bindings.bend as Runs

type ResponseKind is Data:
  Conversation{}
  ProviderUsage{}
  Compaction{}

type Response is Data:
  Response{at: Nat, ref: E.Reference, kind: ResponseKind}

type Receipt is Data:
  Receipt{session: String, event: String, at: Nat, amount: Nat, response: Maybe<&2,Response>}

type Allocation is Data:
  Allocation{thread: String, run: String, session: String, event: String, at: Nat, amount: Nat, response: Response}

def operation(kind: ResponseKind) -> String:
  match kind:
    case Conversation{}: "Model response"
    case ProviderUsage{}: "Model request"
    case Compaction{}: "Context compaction"

def in_request(kind: ResponseKind, response: Nat, usage: Nat) -> Bool:
  match kind:
    case Conversation{}: Nat.is_lt(response,usage)
    case ProviderUsage{}: Nat.is_le(response,usage)
    case Compaction{}: Nat.is_eq(response,usage)

def value(found: Maybe<&2,Nat>) -> Nat:
  match found:
    case Some{n}: n
    case None{}: 0n

def clock(row: W.Value, key: String) -> Nat:
  value(W.clock(row,key))

def append_run(found: Map<&2,List<&2,Runs.Binding>> & List<&2,Runs.Binding>, session: String,
    binding: Runs.Binding) -> Map<&2,List<&2,Runs.Binding>>:
  match found:
    case (table,prior): Map.set(&2,List<&2,Runs.Binding>,table,session,binding <> prior)

def index_runs(rows: List<&2,W.Value>, +table: Map<&2,List<&2,Runs.Binding>>) -> Map<&2,List<&2,Runs.Binding>>:
  match rows:
    case []: table
    case +row <> tail:
      +session = W.field(row,"sessionId")
      +end = clock(row,"endMs")
      +complete = W.flag(row,"complete")
      +through = Bool.pick(Nat,complete,end,Nat.min(end,clock(row,"observedThroughMs")))
      +binding : Runs.Binding = Runs.Binding{W.field(row,"threadKey"),W.field(row,"runKey"),session,clock(row,"startMs"),
        end,through,complete}
      index_runs(tail,append_run(Map.get(List<&2,Runs.Binding>,[],table,session),session,binding))

def overlapping(rows: List<&2,Runs.Binding>, +lo: Nat, +hi: Nat) -> List<&2,Runs.Binding>:
  match rows:
    case []: []
    case Runs.Binding{thread,run,session,+start,+end,through,complete} <> rest:
      +tail = overlapping(rest,lo,hi)
      Bool.pick(List<&2,Runs.Binding>,Bool.and(Nat.is_le(start,hi),Nat.is_lt(lo,end)),
        Runs.Binding{thread,run,session,start,end,through,complete} <> tail,tail)

def allocate(candidates: List<&2,Runs.Binding>, receipt: Receipt, +tail: List<&2,Allocation>) -> List<&2,Allocation>:
  match candidates receipt:
    case [Runs.Binding{+thread,+run,_,start,_,through,_}] Receipt{session,event,+at,amount,Some{Response{+response_at,ref,kind}}}:
      +named = Bool.and(W.named(thread),W.named(run))
      +contains = Bool.and(Nat.is_le(start,response_at),Nat.is_lt(at,through))
      Bool.pick(List<&2,Allocation>,Bool.and(named,contains),
        Allocation{thread,run,session,event,at,amount,Response{response_at,ref,kind}} <> tail,tail)
    case _ _: tail

def append(found: Map<&2,List<&2,Runs.Binding>> & List<&2,Runs.Binding>, +receipt: Receipt,
    +from: Nat, +to: Nat, +tail: List<&2,Allocation>) -> List<&2,Allocation>:
  match found receipt:
    case (_,runs) Receipt{+session,+event,+at,+amount,Some{Response{+response_at,ref,+kind}}}:
      +named = Bool.and(W.named(session),W.named(event))
      +covered = Bool.and(Nat.is_ge(response_at,from),Bool.and(in_request(kind,response_at,at),Nat.is_lt(at,to)))
      Bool.pick(List<&2,Allocation>,Bool.and(named,Bool.and(covered,Nat.is_gt(amount,0n))),
        allocate(overlapping(runs,response_at,at),Receipt{session,event,at,amount,Some{Response{response_at,ref,kind}}},tail),tail)
    case _ _: tail

def typed_response(tag: String, event: String, +at: Nat, +ref: E.Reference) -> Maybe<&2,Response>:
  match tag:
    case "": Some{Response{at,ref,Conversation{}}}
    case "provider_usage": Some{Response{at,ref,ProviderUsage{}}}
    case "context_compaction":
      Bool.pick(Maybe<&2,Response>,String.starts_with(event,"codex-compaction:"),Some{Response{at,ref,Compaction{}}},None{})
    case _: None{}

def observed_response(status: String, gap: W.Value, has_action: Bool, +ref: W.Value, +at: Nat, event: String,
    tag: String) -> Maybe<&2,Response>:
  match status gap has_action:
    case "estimated" W.BoolValue{False{}} False{}:
      +source = W.field(ref,"plowSource")
      +digest = W.field(ref,"lineSha256")
      +valid = Bool.and(Nat.is_gt(at,0n),Bool.and(String.eq(source,"codex_history"),W.named(digest)))
      Bool.pick(Maybe<&2,Response>,valid,typed_response(tag,event,at,E.Reference{clock(ref,"version"),source,
        W.field(ref,"plowHour"),W.field(ref,"timestampNs"),digest}),None{})
    case _ _ _: None{}

def put_receipt(found: Map<&2,List<&2,Receipt>> & List<&2,Receipt>, key: String, receipt: Receipt) -> Map<&2,List<&2,Receipt>>:
  match found:
    case (table,prior): Map.set(&2,List<&2,Receipt>,table,key,receipt <> prior)

def model_evidence(+row: W.Value, event: String) -> Maybe<&2,Response>:
  +ref = W.at(row,"sourceResponse")
  observed_response(W.field(row,"status"),W.at(row,"usageGap"),W.flag(row,"hasAction"),ref,
    clock(row,"responseMs"),event,W.field(ref,"kind"))

def charge_evidence(+row: W.Value, event: String) -> Maybe<&2,Response>:
  observed_response(W.field(row,"status"),W.at(row,"usageGap"),False{},W.at(row,"sourceCharge"),
    clock(row,"chargeMs"),event,"provider_usage")

def add_receipt(+row: W.Value, +table: Map<&2,List<&2,Receipt>>, charges: Bool) -> Map<&2,List<&2,Receipt>>:
  +session = W.field(row,"sessionId")
  +event = W.field(row,"eventId")
  +response = Bool.pick(Maybe<&2,Response>,charges,charge_evidence(row,event),model_evidence(row,event))
  +receipt : Receipt = Receipt{session,event,clock(row,"timestampMs"),clock(row,"estimatedUsdNano"),response}
  +key = W.key(session,event)
  put_receipt(Map.get(List<&2,Receipt>,[],table,key),key,receipt)

def index_receipts(rows: List<&2,W.Value>, table: Map<&2,List<&2,Receipt>>, +charges: Bool) -> Map<&2,List<&2,Receipt>>:
  match rows:
    case []: table
    case row <> tail: index_receipts(tail,add_receipt(row,table,charges),charges)

def collect(rows: List<&2,List<&2,Receipt>>, +runs: Map<&2,List<&2,Runs.Binding>>,
    +from: Nat, +to: Nat, tail: List<&2,Allocation>) -> List<&2,Allocation>:
  match rows:
    case []: tail
    case [Receipt{+session,event,at,amount,response_at}] <> rest:
      collect(rest,runs,from,to,append(Map.get(List<&2,Runs.Binding>,[],runs,session),
        Receipt{session,event,at,amount,response_at},from,to,tail))
    case _ <> rest: collect(rest,runs,from,to,tail)

def resolve(+doc: W.Value, charges: Bool) -> List<&2,Allocation>:
  +runs = index_runs(W.rows(W.at(doc,"runBindings")),Map.new(&2,List<&2,Runs.Binding>))
  receipts = index_receipts(W.rows(W.at(doc,"modelReceipts")),Map.new(&2,List<&2,Receipt>),charges)
  collect(Map.values(&2,List<&2,Receipt>,receipts),runs,clock(doc,"modelWindowStartMs"),clock(doc,"modelCutoffMs"),[])

def encode(value: Allocation) -> V.Json:
  match value:
    case Allocation{thread,run,session,event,at,amount,Response{response_at,ref,kind}}:
      J.obj([("threadKey",J.str(thread)),("runKey",J.str(run)),("sessionId",J.str(session)),("eventId",J.str(event)),
        ("timestampMs",O.number(at)),("estimatedUsdNano",O.number(amount)),("responseMs",O.number(response_at)),
        ("operation",J.str(operation(kind))),("sourceResponse",Evidence.reference(ref))])


def encode_clock(value: Allocation) -> V.Json:
  match value:
    case Allocation{thread,run,session,event,at,_,Response{charge,ref,_}}:
      J.obj([("threadKey",J.str(thread)),("runKey",J.str(run)),("sessionId",J.str(session)),("eventId",J.str(event)),
        ("timestampMs",O.number(at)),("chargeMs",O.number(charge)),("sourceCharge",Evidence.reference(ref))])
