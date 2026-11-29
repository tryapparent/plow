import Base
import ../activity-spans.bend as S
import ../runtime/json.bend as W
import ./activity-input.bend as I

type Phase is Data:
  Phase{phase: String, startMs: Maybe<&2,Nat>, endMs: Maybe<&2,Nat>}

type ActiveThread is Data:
  ActiveThread{threadKey: String, title: Maybe<&2,String>, status: String, observedAtMs: Nat, phases: List<&2,Phase>}

type Receipt is Data:
  Missing{}
  Observed{thread: String, at: Nat, digest: String, record: W.Value}
  Conflict{thread: String, at: Nat}

type Lifecycle is Data:
  Lifecycle{threads: List<&2,ActiveThread>, fresh: Nat, stale: Nat, conflicts: Nat}

def choose(old: Receipt, +next: Receipt, +key: String, +at: Nat, digest: String) -> Receipt:
  match old:
    case Missing{}: next
    case Conflict{thread,+prior}:
      Bool.pick(Receipt,Nat.is_lt(prior,at),next,Conflict{thread,prior})
    case Observed{thread,+prior,+hash,record}:
      +unchanged = Bool.or(Nat.is_lt(at,prior),String.eq(hash,digest))
      Bool.pick(Receipt,Nat.is_lt(prior,at),next,
        Bool.pick(Receipt,unchanged,Observed{thread,prior,hash,record},Conflict{key,at}))

def insert(found: Map<&2,Receipt> & Receipt, +key: String, +at: Nat, +digest: String, row: W.Value) -> Map<&2,Receipt>:
  match found:
    case (table,prior): Map.set(&2,Receipt,table,key,choose(prior,Observed{key,at,digest,row},key,at,digest))

def remember(+table: Map<&2,Receipt>, +key: String, at: Nat, digest: String, row: W.Value, valid: Bool) -> Map<&2,Receipt>:
  match valid:
    case False{}: table
    case True{}: insert(Map.get(Receipt,Missing{},table,key),key,at,digest,row)

def collect(table: Map<&2,Receipt>, +row: W.Value, +digest: String, +from: Nat, cutoff: Nat) -> Map<&2,Receipt>:
  +key = W.field(row,"threadKey")
  +at = I.clock(row,"observedMs")
  +version = Nat.is_eq(I.clock(row,"schemaVersion"),1n)
  +kind = String.eq(W.field(row,"kind"),"t3_thread_observation")
  +within = Bool.and(Nat.is_lt(from,at),Nat.is_le(at,cutoff))
  +same_clock = Nat.is_eq(at,I.clock(row,"timestampMs"))
  +identity = Bool.and(W.named(key),Bool.and(W.named(W.field(row,"eventId")),W.named(digest)))
  +ok = Bool.and(Bool.and(version,kind),Bool.and(identity,Bool.and(within,same_clock)))
  remember(table,key,at,digest,row,ok)

def include(+table: Map<&2,Receipt>, +envelope: W.Value, from: Nat, to: Nat, kind: String, version: Nat) -> Map<&2,Receipt>:
  match kind version:
    case "t3_thread_observation" 1n:
      collect(table,W.at(envelope,"record"),W.field(W.at(envelope,"reference"),"lineSha256"),from,to)
    case _ _: table

def index(rows: List<&2,W.InputRow>, +from: Nat, +to: Nat, +table: Map<&2,Receipt>) -> Map<&2,Receipt>:
  match rows:
    case []: table
    case W.InputRow{_,+envelope} <> rest:
      index(rest,from,to,include(table,envelope,from,to,I.source(envelope),I.version(envelope)))

def past(+clock: Nat, observed: Nat) -> Nat:
  Bool.pick(Nat,Nat.is_le(clock,observed),clock,0n)

def matches(items: List<&2,String>, +status: String) -> Bool:
  match items:
    case []: False{}
    case head <> rest: Bool.or(String.eq(head,status),matches(rest,status))

def shell_state(+shell: String, +turn: String, +background: String) -> String:
  +inactive = Bool.or(matches(["idle","ready","stopped","interrupted","error"],shell),
    matches(["completed","interrupted","error"],turn))
  +default = Bool.pick(String,inactive,"","unknown")
  +monitor = Bool.pick(String,String.eq(background,"monitoring"),"background_monitoring",default)
  +working = Bool.pick(String,String.eq(background,"working"),"background_working",monitor)
  +running = Bool.pick(String,Bool.or(String.eq(shell,"running"),String.eq(turn,"running")),"running",working)
  Bool.pick(String,String.eq(shell,"starting"),"starting",running)

def observed_state(+row: W.Value, +at: Nat) -> String:
  +state = shell_state(W.field(row,"status"),W.field(row,"turnState"),W.field(row,"backgroundLiveness"))
  +input = Bool.pick(String,W.flag(row,"hasPendingUserInput"),"waiting_for_input",state)
  +status = Bool.pick(String,W.flag(row,"hasPendingApprovals"),"waiting_for_approval",input)
  +override = W.field(row,"settledOverride")
  +settled = past(I.clock(row,"settledAtMs"),at)
  +archived = past(I.clock(row,"archivedAtMs"),at)
  +requested = past(I.clock(row,"turnRequestedMs"),at)
  +started = past(I.clock(row,"turnStartedMs"),at)
  +newer = Nat.is_lt(settled,Nat.max(requested,started))
  +active = String.eq(override,"active")
  +explicit = String.eq(override,"settled")
  +previous = Nat.is_gt(settled,0n)
  +closed = Bool.and(Bool.or(explicit,previous),Bool.not(Bool.or(active,Bool.and(previous,newer))))
  Bool.pick(String,Bool.or(Nat.is_gt(archived,0n),closed),"",status)

def open_phase(label: String, +clock: Nat, from: Nat) -> List<&2,Phase>:
  [Phase{label,Bool.pick(Maybe<&2,Nat>,Nat.is_gt(clock,0n),Some{Nat.max(clock,from)},None{}),None{}}]

def closed_phase(label: String, +a: Nat, +b: Nat, +from: Nat, +tail: List<&2,Phase>) -> List<&2,Phase>:
  +start = Nat.max(a,from)
  +known = Bool.and(S.valid(a,b),Nat.is_lt(start,b))
  Bool.pick(List<&2,Phase>,known,Phase{label,Some{start},Some{b}} <> tail,tail)

def state_phases(+status: String, +request: Nat, +start: Nat, +end: Nat, +from: Nat) -> List<&2,Phase>:
  match status:
    case "unknown": []
    case "starting":
      Bool.pick(List<&2,Phase>,Nat.is_gt(start,0n),closed_phase("admission",request,start,from,[]),
        open_phase("admission",request,from))
    case "running":
      +provider = Bool.pick(List<&2,Phase>,Nat.is_gt(end,0n),closed_phase("provider",start,end,from,[]),
        open_phase("provider",start,from))
      closed_phase("admission",request,start,from,provider)
    case _:
      +waiting : List<&2,Phase> = [Phase{status,None{},None{}}]
      closed_phase("admission",request,start,from,closed_phase("provider",start,end,from,waiting))

def phases(+row: W.Value, status: String, from: Nat, +at: Nat) -> List<&2,Phase>:
  +turn = W.named(W.field(row,"turnId"))
  +request = Bool.pick(Nat,turn,past(I.clock(row,"turnRequestedMs"),at),0n)
  +start = Bool.pick(Nat,turn,past(I.clock(row,"turnStartedMs"),at),0n)
  +end = Bool.pick(Nat,turn,past(I.clock(row,"turnCompletedMs"),at),0n)
  state_phases(status,request,start,end,from)

def publish(key: String, +row: W.Value, +at: Nat, +status: String, +recent: Bool, from: Nat,
    +tail: List<&2,ActiveThread>) -> List<&2,ActiveThread>:
  +name = W.field(row,"title")
  +title = Bool.pick(Maybe<&2,String>,W.named(name),Some{name},None{})
  +state = Bool.pick(String,recent,status,"unknown")
  +intervals = Bool.pick(List<&2,Phase>,recent,phases(row,state,from,at),[])
  +seen = Bool.and(W.named(status),Bool.or(recent,Bool.not(String.eq(status,"unknown"))))
  Bool.pick(List<&2,ActiveThread>,seen,ActiveThread{key,title,state,at,intervals} <> tail,tail)

def count(rows: List<&2,Receipt>, +from: Nat, +cutoff: Nat, +out: Lifecycle) -> Lifecycle:
  match rows out:
    case [] _: out
    case Missing{} <> rest _: count(rest,from,cutoff,out)
    case Conflict{key,at} <> rest Lifecycle{threads,fresh,stale,conflicts}:
      count(rest,from,cutoff,Lifecycle{ActiveThread{key,None{},"unknown",at,[]} <> threads,
        fresh,stale,1n+conflicts})
    case Observed{key,+at,_,+row} <> rest Lifecycle{threads,fresh,stale,conflicts}:
      +recent = Nat.is_le(Nat.sub(cutoff,at),60000n)
      count(rest,from,cutoff,Lifecycle{publish(key,row,at,observed_state(row,at),recent,from,threads),
        Nat.add(fresh,Bool.pick(Nat,recent,1n,0n)),Nat.add(stale,Bool.pick(Nat,recent,0n,1n)),conflicts})

def before(a: ActiveThread,b: ActiveThread) -> Bool:
  match a b:
    case ActiveThread{key,_,_,_,_} ActiveThread{other,_,_,_,_}: String.is_lt(key,other)

def summarize(result: Lifecycle) -> Lifecycle:
  match result:
    case Lifecycle{threads,fresh,stale,conflicts}:
      Lifecycle{S.sort(~ActiveThread,~before,threads),fresh,stale,conflicts}

def active(rows: List<&2,W.InputRow>, +from: Nat, +cutoff: Nat) -> Lifecycle:
  summarize(count(Map.values(&2,Receipt,index(rows,from,cutoff,Map.new(&2,Receipt))),
    from,cutoff,Lifecycle{[],0n,0n,0n}))
