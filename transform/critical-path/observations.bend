import Base
import ../runtime/event.bend as E
import ../runtime/json.bend as W
import ../overview/anomalies.bend as A
import ../thread-command-links.bend as L
import ../thread-trace.bend as T
import ../runtime/pair.bend as P
import ../runtime/classify.bend as C

type Origin is Data:
  NoOrigin{}
  Conflict{}
  Origin{reference: E.Reference, activity: String}

def keep(prior: Origin, +next: E.Reference, activity: String) -> Origin:
  match prior next:
    case NoOrigin{} _: Origin{next,activity}
    case Origin{E.Reference{_,_,_,_,a},_} E.Reference{_,_,_,_,b}:
      Bool.pick(Origin,String.eq(a,b),Origin{next,activity},Conflict{})
    case _ _: Conflict{}

def insert(found: Map<&2,Origin> & Origin, key: String, reference: E.Reference, activity: String) -> Map<&2,Origin>:
  match found:
    case (table,prior): Map.set(&2,Origin,table,key,keep(prior,reference,activity))

def receipt_id(source: String, +record: W.Value) -> String:
  match source:
    case "codex_history":
      +session = W.field(record,"sessionId")
      +call = W.field(record,"callId")
      +valid = Bool.and(String.eq(W.field(record,"kind"),"function_call"),Bool.and(W.named(session),W.named(call)))
      Bool.pick(String,valid,String.append("codex:",W.key(session,call)),"")
    case "t3_history":
      Bool.pick(String,String.eq(W.field(record,"kind"),"operation"),"",W.prefer(W.field(record,"eventId"),W.field(W.at(record,"run"),"id")))
    case _: W.prefer(W.field(record,"eventId"),W.field(W.at(record,"run"),"id"))

def admit(+id: String, +source: String, +ref: W.Value, activity: String, +table: Map<&2,Origin>) -> Map<&2,Origin>:
  +digest = W.field(ref,"lineSha256")
  +clock = W.field(ref,"timestampNs")
  +hour = W.field(W.at(ref,"labels"),"plow_hour")
  +valid = Bool.and(W.named(id),Bool.and(W.named(source),Bool.and(W.named(digest),W.named(clock))))
  +key = W.key(source,id)
  Bool.pick(Map<&2,Origin>,valid,
    insert(Map.get(Origin,NoOrigin{},table,key),key,E.Reference{1n,source,hour,clock,digest},activity),table)

def index(rows: List<&2,W.InputRow>, table: Map<&2,Origin>) -> Map<&2,Origin>:
  match rows:
    case []: table
    case W.InputRow{_,+envelope} <> rest:
      +ref = W.at(envelope,"reference")
      +source = W.field(W.at(ref,"labels"),"plow_source")
      +record = W.at(envelope,"record")
      +activity = W.prefer(W.field(record,"jobName"),W.field(record,"stepName"))
      index(rest,admit(receipt_id(source,record),source,ref,activity,table))

def metric(activity: String, source: String) -> String:
  match activity source:
    case "ci_execution" "github_history": "runtime_ms"
    case "ci_queue" _: "wait_ms"
    case "ci_wait" _: "wait_ms"
    case "process_wait" _: "wait_ms"
    case "human_wait" _: "wait_ms"
    case "agent_handoff_wait" _: "wait_ms"
    case _ _: ""

def append(found: Map<&2,Origin> & Origin, +measure: String, +category: String, +activity: String,
    +at: Nat, +amount: Nat, +out: List<&2,A.Observation>) -> Map<&2,Origin> & List<&2,A.Observation>:
  match found:
    case (table,Origin{reference,detail}):
      +name = Bool.pick(String,String.eq(category,"ci_wait"),"PR checks",W.prefer(detail,activity))
      +eligible = Bool.and(W.named(measure),Bool.and(W.named(name),Nat.is_gt(amount,0n)))
      (table,Bool.pick(List<&2,A.Observation>,eligible,A.Observation{measure,category,name,at,amount,reference} <> out,out))
    case (table,_): (table,out)

def spans(rows: List<&2,L.Span>, state: Map<&2,Origin> & List<&2,A.Observation>) -> Map<&2,Origin> & List<&2,A.Observation>:
  match rows state:
    case [] state: state
    case L.Span{_,_,_,_,_,_,_,_,_,_,_,"post-merge-ci-context",_,_} <> rest state: spans(rest,state)
    case L.Span{+id,_,name,+source,evidence,_,start,+end,_,_,_,_,classification,+activity} <> rest Tuple{table,out}:
      +key = W.key(source,Bool.pick(String,String.eq(source,"codex_history"),id,evidence))
      spans(rest,append(Map.get(Origin,NoOrigin{},table,key),metric(activity,source),activity,
        W.prefer(classification,name),end,Nat.sub(end,start),out))

def threads(rows: List<&2,T.PublishedThread>, state: Map<&2,Origin> & List<&2,A.Observation>) -> List<&2,A.Observation>:
  match rows state:
    case [] Tuple{_,out}: out
    case T.PublishedThread{_,items,_,_,_} <> rest state: threads(rest,spans(items,state))

def codex_commands(rows: List<&2,P.Call>, state: Map<&2,Origin> & List<&2,A.Observation>) -> Map<&2,Origin> & List<&2,A.Observation>:
  match rows state:
    case [] state: state
    case P.Call{P.Identity{"codex_history",session,invocation},_,_,_,P.Plan{C.Syntax{"single",[C.Command{label,_}]},_},
        P.Known{start},P.Known{+end},_,False{},_,_,_,_,_,_,_,_} <> rest Tuple{table,out}:
      +key = W.key("codex_history",String.append("codex:",W.key(session,invocation)))
      codex_commands(rest,append(Map.get(Origin,NoOrigin{},table,key),"tool_call_elapsed_ms","command_execution",label,
        end,Nat.sub(end,start),out))
    case _ <> rest state: codex_commands(rest,state)
