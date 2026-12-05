import Base
import ../../project.bend as P

def hex_digit(ch: Char) -> Bool:
  +code = Char.to_u32(ch)
  Bool.or(Bool.and(U32.is_ge(code,48),U32.is_le(code,57)),
    Bool.or(Bool.and(U32.is_ge(code,65),U32.is_le(code,70)),Bool.and(U32.is_ge(code,97),U32.is_le(code,102))))

def stock_chars(input: String) -> Bool:
  match input:
    case SNil{}: True{}
    case SCon{'%',SCon{a,SCon{b,tail}}}: Bool.and(Bool.and(hex_digit(a),hex_digit(b)),stock_chars(tail))
    case SCon{ch,tail}: Bool.and(P.token_chars(SCon{ch,SNil{}}),stock_chars(tail))

def stock_id(+id: String) -> Bool:
  Bool.and(Bool.and(Nat.is_gt(String.length(id),0n),Nat.is_le(String.length(id),512n)),stock_chars(id))

def reference(+thread: String,owner: String,inner: String,visibility: String,+id: String) -> String:
  +local = Bool.and(String.eq(thread,owner),Bool.and(String.eq(thread,inner),String.eq(visibility,"local")))
  Bool.pick(String,Bool.and(local,stock_id(id)),id,"")

def remember(ids: List<&2,String>, +table: Map<&2,String>) -> Map<&2,String>:
  match ids:
    case []: table
    case +id <> rest: remember(rest,Bool.pick(Map<&2,String>,stock_id(id),Map.set(&2,String,table,id,id),table))

def absent(entry: Map<&2,String> & String) -> Bool:
  match entry:
    case (_,known): String.is_empty(known)

def unseen(ids: List<&2,String>, +head: Map<&2,String>, +table: Map<&2,String>) -> List<&2,String>:
  match ids:
    case []: Map.values(&2,String,table)
    case +id <> rest:
      +missing = absent(Map.get(String,"",head,id))
      unseen(rest,head,Bool.pick(Map<&2,String>,Bool.and(missing,stock_id(id)),Map.set(&2,String,table,id,id),table))

def missing(head: List<&2,String>, saved: List<&2,String>, current: List<&2,String>) -> List<&2,String>:
  unseen(current,remember(head,Map.new(&2,String)),remember(saved,Map.new(&2,String)))

type HistoricalRun is Data:
  HistoricalRun{id: String, owner: String, status: String, requested: String, started: String,
    completed: String, updated: String, provider: String, active: String}

type Match is Data:
  Missing{}
  Exact{run: HistoricalRun}
  Ambiguous{}

def admit(entry: Map<&2,Match> & Match, +id: String, row: HistoricalRun) -> Map<&2,Match>:
  match entry:
    case (table,Missing{}): Map.set(&2,Match,table,id,Exact{row})
    case (table,_): Map.set(&2,Match,table,id,Ambiguous{})

def index(runs: List<&2,HistoricalRun>, +table: Map<&2,Match>) -> Map<&2,Match>:
  match runs:
    case []: table
    case +row <> rest:
      match row:
        case HistoricalRun{+id,_,_,_,_,_,_,_,_}:
          index(rest,Bool.pick(Map<&2,Match>,stock_id(id),admit(Map.get(Match,Missing{},table,id),id,row),table))

def selected_run(entry: Map<&2,Match> & Match, thread: String, +selected: List<&2,HistoricalRun>) -> List<&2,HistoricalRun>:
  match entry:
    case (_,Exact{+run}):
      match run:
        case HistoricalRun{_,owner,_,_,_,_,_,_,_}:
          Bool.pick(List<&2,HistoricalRun>,String.eq(owner,thread),run <> selected,selected)
    case _: selected

def pick(ids: List<&2,String>, +thread: String, +table: Map<&2,Match>, selected: List<&2,HistoricalRun>) -> List<&2,HistoricalRun>:
  match ids:
    case []: List.reverse(&2,HistoricalRun,selected)
    case id <> rest:
      pick(rest,thread,table,selected_run(Map.get(Match,Missing{},table,id),thread,selected))

def owned(valid: Bool, thread: String, wanted: List<&2,String>, runs: List<&2,HistoricalRun>) -> List<&2,HistoricalRun>:
  match valid:
    case True{}: pick(wanted,thread,index(runs,Map.new(&2,Match)),[])
    case False{}: []

def exact(+thread: String, owner: String, wanted: List<&2,String>, runs: List<&2,HistoricalRun>) -> List<&2,HistoricalRun>:
  owned(String.eq(thread,owner),thread,wanted,runs)

def run_status(status: String) -> String:
  match status:
    case "idle": "idle"
    case "preparing": "preparing"
    case "queued": "queued"
    case "starting": "starting"
    case "waiting": "waiting"
    case "rolled_back": "rolled_back"
    case "pending": "pending"
    case "running": "running"
    case "completed": "completed"
    case "failed": "failed"
    case "cancelled": "cancelled"
    case "interrupted": "interrupted"
    case _: "unknown"

def terminal_trace(status: String) -> Bool:
  match status:
    case "completed": True{}
    case "failed": True{}
    case "cancelled": True{}
    case "interrupted": True{}
    case _: False{}

def run_open(status: String) -> Bool:
  List.contains(~String,~String.eq,["preparing","queued","starting","waiting","pending","running"],status)

def run_terminal(+status: String) -> Bool:
  Bool.or(terminal_trace(status),String.eq(status,"rolled_back"))

def completed_recently(clock: Maybe<&2,Nat>, floor: Nat) -> Bool:
  match clock:
    case Some{at}: Nat.is_ge(at,floor)
    case None{}: False{}

def recent_terminal_ids(runs: List<&2,HistoricalRun>, +floor: Nat, +out: List<&2,String>) -> List<&2,String>:
  match runs:
    case []: out
    case HistoricalRun{id,_,status,_,_,completed,_,_,_} <> rest:
      +recent = completed_recently(P.clock(completed),floor)
      recent_terminal_ids(rest,floor,Bool.pick(List<&2,String>,Bool.and(run_terminal(status),recent),id <> out,out))

def revision_targets(head: List<&2,String>, pending: List<&2,String>, runs: List<&2,HistoricalRun>, floor: Nat) -> List<&2,String>:
  missing(head,pending,recent_terminal_ids(runs,floor,[]))
