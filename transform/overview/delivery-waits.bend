import Base
import ./activity-input.bend as Input
import ../thread-trace/execution.bend as Execution
import ./delivery-cycle/run-wire.bend as RunWire
import ./delivery-cycle/native-runs.bend as Native
import ../activity.bend as A
import ../activity-spans.bend as S
import ../thread-lifecycle.bend as Life
import ../runtime/json.bend as W

type Interval is Data:
  Interval{start: Nat, end: Nat}

type Lifecycle is Data:
  Lifecycle{runs: List<&2,S.Evidence>, waits: Map<&2,List<&2,Interval>>, partial: Bool}

def trigger(+row: W.Value, kind: String) -> S.Evidence:
  S.Evidence{"t3_history",kind,W.field(row,"eventId"),W.field(row,"threadKey"),W.field(row,"t3RunId"),"","","",
    Input.clock(row,"timestampMs"),Input.clock(row,"observedMs"),Input.clock(row,"revisionMs"),
    0n,0n,0n,"","","","","",S.no_tool_evidence()}

def append(kind: String, row: W.Value, observations: List<&2,W.Value>, cutoff: Nat, +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match kind:
    case "t3_activity_run":
      RunWire.append(observations,Input.activity_run(row),cutoff,out)
    case +kind: Bool.pick(List<&2,S.Evidence>,Life.trigger_kind(kind),trigger(row,kind) <> out,out)

def source_rows(rows: List<&2,W.InputRow>, +cutoff: Nat, +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match rows:
    case []: out
    case W.InputRow{_,+envelope} <> rest:
      +row = W.at(envelope,"record")
      +source = W.field(W.at(W.at(envelope,"reference"),"labels"),"plow_source")
      source_rows(rest,cutoff,Bool.pick(List<&2,S.Evidence>,String.eq(source,"t3_history"),
        append(W.field(row,"kind"),row,W.rows(W.at(envelope,"runObservations")),cutoff,out),out))

def put(found: Map<&2,List<&2,Interval>> & List<&2,Interval>, key: String, interval: Interval) -> Map<&2,List<&2,Interval>>:
  match found:
    case (table,prior): Map.set(&2,List<&2,Interval>,table,key,interval <> prior)

def wait_kind(source: String, +activity: String) -> String:
  +unknown = Bool.and(String.eq(source,"codex_history"),String.is_empty(activity))
  Bool.pick(String,unknown,"unknown",Bool.pick(String,String.eq(activity,"human_wait"),"human",""))

def add(+table: Map<&2,List<&2,Interval>>, +kind: String, thread: String, a: Nat, b: Nat) -> Map<&2,List<&2,Interval>>:
  +key = W.key(kind,thread)
  Bool.pick(Map<&2,List<&2,Interval>>,String.is_empty(kind),table,
    put(Map.get(List<&2,Interval>,[],table,key),key,Interval{a,b}))

def index(rows: List<&2,S.Evidence>, table: Map<&2,List<&2,Interval>>) -> Map<&2,List<&2,Interval>>:
  match rows:
    case []: table
    case S.Evidence{source,_,_,thread,_,activity,_,_,_,_,_,_,a,b,_,_,_,_,_,_} <> rest:
      index(rest,add(table,wait_kind(source,activity),thread,a,b))

def selected(result: A.Indexed, observations: List<&2,S.Evidence>, +cutoff: Nat, +partial: Bool) -> Lifecycle:
  match result:
    case A.Indexed{+rows,_,disputed,_,_}:
      +runs = A.classifiers(rows,"run")
      +has_gap = Bool.or(partial,disputed)
      +waits = index(Life.intervals(runs,Life.trigger_rows(rows,[]),has_gap),Map.new(&2,List<&2,Interval>))
      Lifecycle{Execution.runs_with_possible_execution(runs,Execution.history(observations,cutoff,Execution.start()),cutoff),
        waits,has_gap}

def assemble(native: Native.Projection, rows: List<&2,W.InputRow>, +cutoff: Nat, partial: Bool) -> Lifecycle:
  match native:
    case Native.Projection{runs,gap}:
      +observations = source_rows(rows,cutoff,runs)
      +receipts = A.index(observations,cutoff,cutoff,Map.new(&2,A.Receipt))
      selected(A.selected(Map.values(&2,A.Receipt,receipts),[],0n,False{},False{},False{}),observations,cutoff,Bool.or(partial,gap))

def read(+rows: List<&2,W.InputRow>, +cutoff: Nat, partial: Bool) -> Lifecycle:
  assemble(Native.read(rows,cutoff),rows,cutoff,partial)

def earlier(a: Interval, b: Interval) -> Bool:
  match a b:
    case Interval{start,_} Interval{other,_}: Nat.is_lt(start,other)

def union(rows: List<&2,Interval>, +lo: Nat, +hi: Nat, +covered: Nat, +total: Nat) -> Nat:
  match rows:
    case []: total
    case Interval{a,b} <> rest:
      +end = Nat.min(hi,b)
      +start = Nat.max(Nat.max(a,lo),covered)
      union(rest,lo,hi,Nat.max(covered,end),Nat.add(total,Nat.sub(end,start)))

def lookup(found: Map<&2,List<&2,Interval>> & List<&2,Interval>, +lo: Nat, hi: Nat) -> Nat:
  match found:
    case (_,rows): union(List.sort(~Interval,~earlier,rows),lo,hi,lo,0n)

def elapsed(table: Map<&2,List<&2,Interval>>, thread: String, lo: Nat, hi: Nat) -> Nat:
  lookup(Map.get(List<&2,Interval>,[],table,W.key("human",thread)),lo,hi)

def overlaps(found: List<&2,Interval>, +lo: Nat, +hi: Nat) -> Bool:
  match found:
    case []: False{}
    case Interval{a,b} <> rest:
      Bool.or(Bool.and(Nat.is_lt(a,hi),Nat.is_lt(lo,b)),overlaps(rest,lo,hi))

def found_gap(found: Map<&2,List<&2,Interval>> & List<&2,Interval>, lo: Nat, hi: Nat) -> Bool:
  match found:
    case (_,rows): overlaps(rows,lo,hi)

def unknown_gap(table: Map<&2,List<&2,Interval>>, thread: String, lo: Nat, hi: Nat) -> Bool:
  found_gap(Map.get(List<&2,Interval>,[],table,W.key("unknown",thread)),lo,hi)
