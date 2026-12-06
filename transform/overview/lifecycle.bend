import Base
import ../activity-spans.bend as S
import ../runtime/json.bend as W
import ./activity-input.bend as I
import ./stock-lifecycle.bend as T

type Phase is Data:
  Phase{phase: String, startMs: Maybe<&2,Nat>, endMs: Maybe<&2,Nat>}

type ActiveThread is Data:
  ActiveThread{threadKey: String, title: Maybe<&2,String>, status: String, observedAtMs: Nat, phases: List<&2,Phase>}

type Receipt is Data:
  Missing{}
  Observed{key: String, at: Nat, digest: String, record: W.Value, poll: Bool}
  Conflict{key: String, at: Nat, poll: Bool}

type Lifecycle is Data:
  Lifecycle{threads: List<&2,ActiveThread>, fresh: Nat, stale: Nat, conflicts: Nat, observed: Bool, pollPartial: Bool}

def choose(old: Receipt, +next: Receipt, +key: String, +at: Nat, digest: String, +poll: Bool) -> Receipt:
  match old:
    case Missing{}: next
    case Conflict{prior_key,+prior,prior_poll}:
      Bool.pick(Receipt,Nat.is_lt(prior,at),next,Conflict{prior_key,prior,prior_poll})
    case Observed{prior_key,+prior,+hash,record,prior_poll}:
      +unchanged = Bool.or(Nat.is_lt(at,prior),String.eq(hash,digest))
      Bool.pick(Receipt,Nat.is_lt(prior,at),next,
        Bool.pick(Receipt,unchanged,Observed{prior_key,prior,hash,record,prior_poll},Conflict{key,at,poll}))

def insert(found: Map<&2,Receipt> & Receipt, index: String, +key: String, +at: Nat, +digest: String, row: W.Value, +poll: Bool) -> Map<&2,Receipt>:
  match found:
    case (table,prior): Map.set(&2,Receipt,table,index,choose(prior,Observed{key,at,digest,row,poll},key,at,digest,poll))

def remember(+table: Map<&2,Receipt>, +index: String, key: String, at: Nat, digest: String, row: W.Value, poll: Bool, valid: Bool) -> Map<&2,Receipt>:
  match valid:
    case False{}: table
    case True{}: insert(Map.get(Receipt,Missing{},table,index),index,key,at,digest,row,poll)

def is_boolean(value: W.Value) -> Bool:
  match value:
    case W.BoolValue{_}: True{}
    case _: False{}

def native_source(source: String) -> Bool:
  String.eq(source,"codex_thread_observation")

def scoped(+row: W.Value, thread: String, native: Bool) -> Bool:
  match native:
    case False{}: True{}
    case True{}:
      +scope = W.field(row,"scope")
      +session = W.field(row,"sessionId")
      +key = String.concat(["codex:",scope,":",session])
      Bool.and(W.named(scope),Bool.and(W.named(session),String.eq(key,thread)))

def collect(table: Map<&2,Receipt>, +row: W.Value, +digest: String, +from: Nat, cutoff: Nat, +source: String) -> Map<&2,Receipt>:
  +kind = W.field(row,"kind")
  +poll = String.eq(kind,String.append(source,"_coverage"))
  +thread = W.field(row,"threadKey")
  +key = Bool.pick(String,poll,W.field(row,"scope"),thread)
  +index = W.key(Bool.pick(String,poll,source,"thread"),key)
  +at = I.clock(row,"observedMs")
  +version = Nat.is_eq(I.clock(row,"schemaVersion"),2n)
  +marker = Bool.and(poll,is_boolean(W.at(row,"partial")))
  +known = Bool.or(marker,Bool.and(String.eq(kind,source),scoped(row,thread,native_source(source))))
  +within = Bool.and(Nat.is_lt(from,at),Nat.is_le(at,cutoff))
  +same_clock = Nat.is_eq(at,I.clock(row,"timestampMs"))
  +identity = Bool.and(W.named(key),Bool.and(W.named(W.field(row,"eventId")),W.named(digest)))
  +ok = Bool.and(Bool.and(version,known),Bool.and(identity,Bool.and(within,same_clock)))
  remember(table,index,key,at,digest,row,poll,ok)

def include(+table: Map<&2,Receipt>, +envelope: W.Value, from: Nat, to: Nat, +source: String, version: Nat) -> Map<&2,Receipt>:
  +known = Bool.or(String.eq(source,"t3_thread_observation"),native_source(source))
  Bool.pick(Map<&2,Receipt>,Bool.and(known,Nat.is_eq(version,1n)),
    collect(table,W.at(envelope,"record"),W.field(W.at(envelope,"reference"),"lineSha256"),from,to,source),table)

def index(rows: List<&2,W.InputRow>, +from: Nat, +to: Nat, +table: Map<&2,Receipt>) -> Map<&2,Receipt>:
  match rows:
    case []: table
    case W.InputRow{_,+envelope} <> rest:
      index(rest,from,to,include(table,envelope,from,to,I.source(envelope),I.version(envelope)))

def open_phase(label: String, +clock: Nat, from: Nat) -> List<&2,Phase>:
  [Phase{label,Bool.pick(Maybe<&2,Nat>,Nat.is_gt(clock,0n),Some{Nat.max(clock,from)},None{}),None{}}]

def closed_phase(label: String, +a: Nat, +b: Nat, +from: Nat, +tail: List<&2,Phase>) -> List<&2,Phase>:
  +start = Nat.max(a,from)
  +known = Bool.and(S.valid(a,b),Nat.is_lt(start,b))
  Bool.pick(List<&2,Phase>,known,Phase{label,Some{start},Some{b}} <> tail,tail)

def state_phases(+status: String, +request: Nat, +start: Nat, +end: Nat, wait: Nat, +from: Nat) -> List<&2,Phase>:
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
      closed_phase("admission",request,start,from,closed_phase("provider",start,end,from,open_phase(status,wait,from)))

def publish(key: String, row: W.Value, +at: Nat, state: T.State, +recent: Bool, from: Nat,
    +tail: List<&2,ActiveThread>) -> List<&2,ActiveThread>:
  match state:
    case T.State{+status,request,start,end,wait}:
      +name = W.field(row,"title")
      +title = Bool.pick(Maybe<&2,String>,W.named(name),Some{name},None{})
      +current = Bool.pick(String,recent,status,"unknown")
      +intervals = Bool.pick(List<&2,Phase>,recent,state_phases(current,request,start,end,wait,from),[])
      +seen = Bool.and(W.named(status),Bool.not(String.eq(status,"unknown")))
      Bool.pick(List<&2,ActiveThread>,seen,ActiveThread{key,title,current,at,intervals} <> tail,tail)

def native_row(row: W.Value) -> Bool:
  native_source(W.field(row,"kind"))

def native_state(status: String) -> T.State:
  match status:
    case "running": T.State{"running",0n,0n,0n,0n}
    case "waiting_for_approval": T.State{"waiting_for_approval",0n,0n,0n,0n}
    case "waiting_for_input": T.State{"waiting_for_input",0n,0n,0n,0n}
    case "waiting": T.State{"waiting",0n,0n,0n,0n}
    case _: T.State{"",0n,0n,0n,0n}

def observation(+row: W.Value, at: Nat) -> T.State:
  Bool.pick(T.State,native_row(row),native_state(W.field(row,"status")),T.observation(row,at))

def record(+key: String, +at: Nat, +row: W.Value, poll: Bool, +recent: Bool, from: Nat, out: Lifecycle) -> Lifecycle:
  match poll out:
    case True{} Lifecycle{threads,fresh,stale,conflicts,observed,partial}:
      Lifecycle{threads,fresh,stale,conflicts,Bool.or(observed,recent),
        Bool.or(partial,Bool.and(recent,W.flag(row,"partial")))}
    case False{} Lifecycle{threads,fresh,stale,conflicts,observed,partial}:
      +state = observation(row,at)
      Lifecycle{publish(key,row,at,state,recent,from,threads),
        Nat.add(fresh,Bool.pick(Nat,recent,1n,0n)),Nat.add(stale,Bool.pick(Nat,recent,0n,1n)),conflicts,
        observed,partial}

def conflict(key: String, at: Nat, poll: Bool, recent: Bool, out: Lifecycle) -> Lifecycle:
  match poll out:
    case True{} Lifecycle{threads,fresh,stale,conflicts,observed,partial}:
      Lifecycle{threads,fresh,stale,conflicts,observed,Bool.or(partial,recent)}
    case False{} Lifecycle{threads,fresh,stale,conflicts,observed,partial}:
      Lifecycle{threads,fresh,stale,1n+conflicts,observed,partial}

def count(rows: List<&2,Receipt>, +from: Nat, +cutoff: Nat, +out: Lifecycle) -> Lifecycle:
  match rows:
    case []: out
    case Missing{} <> rest: count(rest,from,cutoff,out)
    case Conflict{key,+at,poll} <> rest:
      count(rest,from,cutoff,conflict(key,at,poll,Nat.is_le(Nat.sub(cutoff,at),60000n),out))
    case Observed{key,+at,_,row,poll} <> rest:
      count(rest,from,cutoff,record(key,at,row,poll,Nat.is_le(Nat.sub(cutoff,at),60000n),from,out))

def before(a: ActiveThread,b: ActiveThread) -> Bool:
  match a b:
    case ActiveThread{key,_,_,_,_} ActiveThread{other,_,_,_,_}: String.is_lt(key,other)

def summarize(result: Lifecycle) -> Lifecycle:
  match result:
    case Lifecycle{threads,fresh,stale,conflicts,observed,partial}:
      Lifecycle{S.sort(~ActiveThread,~before,threads),fresh,stale,conflicts,observed,partial}

def active(rows: List<&2,W.InputRow>, +from: Nat, +cutoff: Nat) -> Lifecycle:
  summarize(count(Map.values(&2,Receipt,index(rows,from,cutoff,Map.new(&2,Receipt))),
    from,cutoff,Lifecycle{[],0n,0n,0n,False{},False{}}))

type Metadata is Data:
  Metadata{threadKey: String, title: Maybe<&2,String>, observedAtMs: Nat}

type MetadataPublication is Data:
  MetadataPublication{cutoffMs: Nat, threads: List<&2,Metadata>}

def named_title(+row: W.Value) -> Maybe<&2,String>:
  +title = W.field(row,"title")
  Bool.pick(Maybe<&2,String>,W.named(title),Some{title},None{})

def retained(state: T.State, native: Bool) -> Bool:
  match state:
    case T.State{+status,_,_,_,_}: Bool.or(native,Bool.and(W.named(status),Bool.not(String.eq(status,"unknown"))))

def metadata_rows(rows: List<&2,Receipt>) -> List<&2,Metadata>:
  match rows:
    case []: []
    case Observed{key,+at,_,+row,False{}} <> rest:
      +remaining = metadata_rows(rest)
      Bool.pick(List<&2,Metadata>,retained(observation(row,at),native_row(row)),Metadata{key,named_title(row),at} <> remaining,remaining)
    case _ <> rest: metadata_rows(rest)

def metadata_before(a: Metadata,b: Metadata) -> Bool:
  match a b:
    case Metadata{key,_,_} Metadata{other,_,_}: String.is_lt(key,other)

def metadata(+cutoff: Nat, rows: List<&2,W.InputRow>) -> MetadataPublication:
  +evidence = index(rows,Nat.sub(cutoff,300000n),cutoff,Map.new(&2,Receipt))
  MetadataPublication{cutoff,S.sort(~Metadata,~metadata_before,metadata_rows(Map.values(&2,Receipt,evidence)))}
