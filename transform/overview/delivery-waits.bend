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

type Waits is Data:
  Waits{human: Map<&2,List<&2,Interval>>, unknown: Map<&2,List<&2,Interval>>}

type Lifecycle is Data:
  Lifecycle{runs: List<&2,S.Evidence>, waits: Waits, partial: Bool}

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

def index(rows: List<&2,S.Evidence>, +waits: Waits) -> Waits:
  match rows waits:
    case [] waits: waits
    case S.Evidence{"codex_history",_,_,+thread,_,"",_,_,_,_,_,_,a,b,_,_,_,_,_,_} <> rest Waits{human,unknown}:
      index(rest,Waits{human,put(Map.get(List<&2,Interval>,[],unknown,thread),thread,Interval{a,b})})
    case S.Evidence{_,_,_,+thread,_,"human_wait",_,_,_,_,_,_,a,b,_,_,_,_,_,_} <> rest Waits{human,unknown}:
      index(rest,Waits{put(Map.get(List<&2,Interval>,[],human,thread),thread,Interval{a,b}),unknown})
    case _ <> rest waits: index(rest,waits)

def native_runs(rows: List<&2,S.Evidence>, out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match rows:
    case []: out
    case +row <> rest:
      match row:
        case S.Evidence{"codex_history",_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_}: native_runs(rest,row <> out)
        case _: native_runs(rest,out)

def selected(result: A.Indexed, observations: List<&2,S.Evidence>, +cutoff: Nat, +partial: Bool) -> Lifecycle:
  match result:
    case A.Indexed{+rows,_,disputed,_,_}:
      +runs = A.classifiers(rows,"run")
      +has_gap = Bool.or(partial,disputed)
      empty : Waits = Waits{Map.new(&2,List<&2,Interval>),Map.new(&2,List<&2,Interval>)}
      +observed = index(Life.intervals(runs,Life.trigger_rows(rows,[]),True{}),empty)
      +waits = index(Life.intervals(native_runs(runs,[]),[],False{}),observed)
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
  lookup(Map.get(List<&2,Interval>,[],table,thread),lo,hi)
