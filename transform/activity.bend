import Base
import ./activity-spans.bend as S
import ./activity-ci.bend as CI
import ./thread-trace.bend as Trace
import ./thread-lifecycle.bend as Life
import ./critical-path/ci-waits.bend as Waits
import ./runtime/json.bend as W
import ./runtime/pair.bend as P
import ./runtime/transform-v1.bend as V

type Receipt is Data:
  Missing{}
  Current{record: S.Evidence, input: P.TextClaim, fingerprint: P.TextClaim}
  Conflict{revision: Nat, kind: String, ownership: Maybe<&2,S.Evidence>}

type Batch is Data:
  Batch{id: String, runs: List<&2, S.Evidence>, ops: List<&2, S.Evidence>}

def key(+left: String,right: String) -> String:
  String.concat([Nat.show(String.length(left)),":",left,right])

def receipt_kind(+kind: String) -> String:
  Bool.pick(String,String.eq(kind,"t3_scheduled_trigger"),"t3_human_input",kind)

def signature(item: S.Evidence) -> String:
  match item:
    case S.Evidence{source,kind,id,thread,run,session,group,status,stamp,_,revision,a,b,c,repo,attempt,sha,job,_,_}:
      String.concat([key(source,receipt_kind(kind)),key(id,thread),key(run,session),key(group,status),key(Nat.show(stamp),Nat.show(revision)),
        key(Nat.show(a),Nat.show(b)),key(Nat.show(c),repo),key(attempt,sha),job])

def ownership_key(row: S.Evidence) -> String:
  match row:
    case S.Evidence{_,_,_,_,run,_,pr,_,_,_,_,_,_,_,repo,attempt,sha,_,_,_}:
      key(CI.key(repo,run,attempt,sha),pr)

def agree(prior: Maybe<&2,S.Evidence>, next: S.Evidence) -> Maybe<&2,S.Evidence>:
  match prior:
    case None{}: None{}
    case Some{+row}: Bool.pick(Maybe<&2,S.Evidence>,String.eq(ownership_key(row),ownership_key(next)),Some{row},None{})

def tool_input(row: S.Evidence) -> String:
  match row:
    case S.Evidence{"t3_history","operation",_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,input,_}: input
    case S.Evidence{"github_history","github_actions_step",_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,input,_}: input
    case _: ""

def fingerprint(row: S.Evidence) -> String:
  match row:
    case S.Evidence{"t3_history","operation",_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,S.ToolEvidence{value,_}}: value
    case _: ""

def has_syntax(row: S.Evidence) -> Bool:
  match row:
    case S.Evidence{_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,S.ToolEvidence{_,syntax}}:
      String.eq(W.field(syntax,"language"),"bash")

def current(+row: S.Evidence) -> Receipt:
  Current{row,P.text_claim(P.Absent{},tool_input(row)),P.text_claim(P.Absent{},fingerprint(row))}

def with_input(row: S.Evidence, input: P.TextClaim, match_claim: P.TextClaim) -> S.Evidence:
  match row:
    case S.Evidence{source,kind,id,thread,run,session,group,status,stamp,seen,revision,a,b,c,repo,attempt,sha,job,_,S.ToolEvidence{_,syntax}}:
      S.Evidence{source,kind,id,thread,run,session,group,status,stamp,seen,revision,a,b,c,repo,attempt,sha,job,
        P.text_value(input),S.ToolEvidence{P.fingerprint_value(match_claim),syntax}}

def resolve(prior: Receipt, +record: S.Evidence, +revision: Nat, +kind: String) -> Receipt:
  match prior:
    case Missing{}: current(record)
    case Conflict{+at,prior_kind,+ownership}:
      +witness = Bool.pick(Maybe<&2,S.Evidence>,Nat.is_eq(at,revision),agree(ownership,record),ownership)
      Bool.pick(Receipt,Nat.is_lt(at,revision),current(record),Conflict{at,prior_kind,witness})
    case Current{+previous,+input,+match_claim}:
      match previous:
        case S.Evidence{_,_,_,_,_,_,_,_,_,_,+at,_,_,_,_,_,_,_,_,_}:
          +ownership = Bool.pick(Maybe<&2,S.Evidence>,String.eq(kind,"github_actions_attempt"),
            agree(Some{previous},record),None{})
          Bool.pick(Receipt,Nat.is_lt(at,revision),current(record),
            Bool.pick(Receipt,Nat.is_lt(revision,at),Current{previous,input,match_claim},
              Bool.pick(Receipt,String.eq(signature(previous),signature(record)),
                Current{Bool.pick(S.Evidence,Bool.or(has_syntax(record),String.eq(kind,"t3_scheduled_trigger")),record,previous),
                  P.text_claim(input,tool_input(record)),P.text_claim(match_claim,fingerprint(record))},
                Conflict{revision,kind,ownership})))

def update(entry: Map<&2, Receipt> & Receipt, id: String, record: S.Evidence, revision: Nat, kind: String) -> Map<&2, Receipt>:
  match entry:
    case (table, prior): Map.set(&2,Receipt,table,id,resolve(prior,record,revision,kind))

def entity(item: S.Evidence) -> String:
  match item:
    case S.Evidence{source,+kind,id,_,run,_,_,_,_,_,_,first,_,_,repo,attempt,_,job,_,_}:
      +action = Bool.or(String.eq(kind,"github_actions_job"),String.eq(kind,"github_actions_attempt"))
      +step = String.eq(kind,"github_actions_step")
      +job_key = key(repo,key(run,key(attempt,job)))
      key(source,key(receipt_kind(kind),Bool.pick(String,step,key(job_key,Nat.show(first)),Bool.pick(String,action,job_key,id))))

def index(items: List<&2, S.Evidence>, +limit: Nat, +observed: Nat, +table: Map<&2, Receipt>) -> Map<&2, Receipt>:
  match items:
    case []: table
    case +item <> rest:
      match item:
        case S.Evidence{source,+kind,+id,_,_,_,_,_,stamp,seen,revision,_,_,_,_,_,_,_,_,_}:
          +identity = entity(item)
          +valid = Bool.and(Bool.not(Bool.or(String.is_empty(id),String.is_empty(kind))),
            Bool.and(Nat.is_le(stamp,limit),Nat.is_le(seen,observed)))
          index(rest,limit,observed,Bool.pick(Map<&2,Receipt>,valid,
            update(Map.get(Receipt,Missing{},table,identity),identity,item,revision,kind),table))

type Indexed is Data:
  Indexed{rows: List<&2, S.Evidence>, conflicts: Nat, lifecycleDisputed: Bool, ciDisputed: Bool, ownershipDisputed: Bool}

def lifecycle_kind(+kind: String) -> Bool:
  Bool.or(String.eq(kind,"run"),Bool.or(Life.trigger_kind(kind),String.eq(kind,"t3_pr_watch_result")))

def ci_kind(kind: String) -> Bool:
  match kind:
    case "t3_ci_link": True{}
    case "t3_pr_link": True{}
    case "github_actions_attempt": True{}
    case "github_actions_job": True{}
    case "github_actions_step": True{}
    case _: False{}

def ownership_kind(+kind: String) -> Bool:
  Bool.or(String.eq(kind,"t3_ci_link"),String.eq(kind,"t3_pr_link"))

def selected(items: List<&2, Receipt>, +rows: List<&2, S.Evidence>,
    +conflicts: Nat, +lifecycle_disputed: Bool, +ci_disputed: Bool, +ownership_disputed: Bool) -> Indexed:
  match items:
    case []: Indexed{rows,conflicts,lifecycle_disputed,ci_disputed,ownership_disputed}
    case Current{row,input,match_claim} <> rest:
      selected(rest,with_input(row,input,match_claim) <> rows,conflicts,lifecycle_disputed,ci_disputed,ownership_disputed)
    case Conflict{_,+kind,_} <> rest: selected(rest,rows,Nat.add(conflicts,1n),
      Bool.or(lifecycle_disputed,lifecycle_kind(kind)),Bool.or(ci_disputed,ci_kind(kind)),Bool.or(ownership_disputed,ownership_kind(kind)))
    case Missing{} <> rest: selected(rest,rows,conflicts,lifecycle_disputed,ci_disputed,ownership_disputed)

def witnesses(items: List<&2,Receipt>, +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match items:
    case []: out
    case Conflict{_,_,Some{row}} <> rest: witnesses(rest,row <> out)
    case _ <> rest: witnesses(rest,out)

def classified(rows: List<&2, S.Evidence>, +kind: String, +matches: List<&2,S.Evidence>) -> List<&2, S.Evidence>:
  match rows:
    case []: List.reverse(&2,S.Evidence,matches)
    case +row <> rest:
      match row:
        case S.Evidence{_,label,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
          classified(rest,kind,Bool.pick(List<&2,S.Evidence>,String.eq(label,kind),row <> matches,matches))

def classifiers(rows: List<&2, S.Evidence>, kind: String) -> List<&2, S.Evidence>:
  classified(rows,kind,[])

def collect(entry: Map<&2, Batch> & Batch, +id: String, kind: String, +item: S.Evidence) -> Map<&2, Batch>:
  match entry:
    case (table, Batch{_,+runs,+ops}):
      +value = Bool.pick(Batch,String.eq(kind,"run"),Batch{id,item <> runs,ops},Batch{id,runs,item <> ops})
      Map.set(&2,Batch,table,id,value)

def batches(rows: List<&2, S.Evidence>, +table: Map<&2, Batch>) -> Map<&2, Batch>:
  match rows:
    case []: table
    case +row <> rest:
      match row:
        case S.Evidence{_,+kind,_,+id,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
          +valid = Bool.and(Bool.not(String.is_empty(id)),Bool.or(String.eq(kind,"run"),String.eq(kind,"operation")))
          batches(rest,Bool.pick(Map<&2,Batch>,valid,
            collect(Map.get(Batch,Batch{id,[],[]},table,id),id,kind,row),table))

def add_thread(row: S.Thread, tail: List<&2, S.Thread>) -> List<&2, S.Thread>:
  match row:
    case S.Thread{_,[]}: tail
    case _: row <> tail

def prepare(groups: List<&2, Batch>, +lo: Nat, +hi: Nat) -> List<&2, S.Thread>:
  match groups:
    case []: []
    case Batch{id,runs,ops} <> rest:
      add_thread(S.thread(id,runs,ops,lo,hi),prepare(rest,lo,hi))

def prepare_parallel(+depth: Nat, +groups: List<&2,Batch>, +count: Nat, +lo: Nat, +hi: Nat) -> List<&2,S.Thread>:
  match depth:
    case 0n: prepare(groups,lo,hi)
    case 1n+d:
      +half = Nat.div(count,2n)
      left right = prepare_parallel(d,List.take(&2,Batch,groups,half),half,lo,hi) prepare_parallel(d,List.drop(&2,Batch,groups,half),Nat.sub(count,half),lo,hi)
      List.append(&2,S.Thread,left,right)

def thread_before(a: S.Thread,b: S.Thread) -> Bool:
  match a b:
    case S.Thread{x,_} S.Thread{y,_}: String.is_lt(x,y)

def clock_gaps(runs: List<&2, S.Evidence>, +lo: Nat, +hi: Nat) -> Nat:
  match runs:
    case []: 0n
    case S.Evidence{_,_,_,_,_,_,_,_,+stamp,_,_,r,+s,e,_,_,_,_,_,_} <> rest:
      +unknown = Bool.or(Bool.not(S.valid(r,s)),Bool.not(S.valid(s,e)))
      +in_window = Bool.and(Nat.is_ge(stamp,lo),Nat.is_lt(stamp,hi))
      Nat.add(Bool.pick(Nat,Bool.and(unknown,in_window),1n,0n),clock_gaps(rest,lo,hi))

def prepare_trace_rows(indexed: Indexed, disputed_attempts: List<&2,S.Evidence>,
    partial: Bool, t3_partial: Bool, +ci_partial: Bool) -> Trace.PreparedRows:
  match indexed:
    case Indexed{+rows,conflicts,lifecycle_disputed,ci_disputed,ownership_disputed}:
      +incomplete = Bool.or(partial,Nat.is_gt(conflicts,0n))
      +ci_gap = Bool.or(ci_partial,ci_disputed)
      +ownership_gap = Bool.or(ci_partial,ownership_disputed)
      +t3_gap = Bool.or(t3_partial,lifecycle_disputed)
      +attempts = classifiers(rows,"github_actions_attempt")
      +links = S.concat(~S.Evidence,[classifiers(rows,"t3_ci_link"),classifiers(rows,"t3_pr_link")])
      +ci_rows = S.concat(~S.Evidence,[attempts,classifiers(rows,"github_actions_job"),classifiers(rows,"github_actions_step")])
      +witnesses = S.concat(~S.Evidence,[attempts,disputed_attempts])
      +ci = Bool.pick(List<&2,S.Evidence>,ownership_gap,[],CI.join(ci_rows,links,witnesses))
      +runs = classifiers(rows,"run")
      +triggers = Life.trigger_rows(rows,[])
      +gaps = Waits.gaps(Life.intervals(runs,triggers,t3_gap),
        Waits.index(classifiers(rows,"t3_pr_watch_result"),Map.new(&2,Waits.Receipt)),[])
      +local = S.concat(~S.Evidence,[runs,classifiers(rows,"operation"),triggers,gaps])
      Trace.PreparedRows{runs,S.concat(~S.Evidence,[local,Waits.attach(ci,gaps)]),incomplete,ci_gap}

def prepare_local(table: Map<&2,Receipt>, partial: Bool,
    t3_partial: Bool, ci_partial: Bool) -> Trace.PreparedRows:
  +receipts = Map.values(&2,Receipt,table)
  +indexed = selected(receipts,[],0n,False{},False{},False{})
  prepare_trace_rows(indexed,witnesses(receipts,[]),partial,t3_partial,ci_partial)

type TraceState is Data:
  TraceState{from: Nat, to: Nat, observed: Nat, receipts: Map<&2,Receipt>, codex: V.Input,
    partial: Bool, t3Partial: Bool, ciPartial: Bool}

def trace_start(from: Nat, to: Nat, observed: Nat) -> TraceState:
  TraceState{from,to,observed,Map.new(&2,Receipt),Trace.empty_codex(),False{},False{},False{}}

def trace_accept(state: TraceState, records: List<&2,S.Evidence>, native: List<&2,W.InputRow>,
    partial: Bool, t3_partial: Bool, ci_partial: Bool) -> TraceState:
  match state:
    case TraceState{+from,+to,+observed,receipts,codex,prior,prior_t3,prior_ci}:
      local calls = index(records,to,observed,receipts) V.index_rows(native,from,to,codex)
      TraceState{from,to,observed,local,calls,Bool.or(prior,partial),Bool.or(prior_t3,t3_partial),Bool.or(prior_ci,ci_partial)}

def trace_finish(state: TraceState) -> Trace.Publication:
  match state:
    case TraceState{+from,+to,_,receipts,codex,partial,t3_partial,ci_partial}:
      local calls = prepare_local(receipts,partial,t3_partial,ci_partial) Trace.pair_codex(codex,from,to)
      Trace.publication(local,calls,from,to)

def thread_traces(records: List<&2,S.Evidence>, native: List<&2,W.InputRow>, from: Nat, to: Nat, observed: Nat,
    partial: Bool, t3_partial: Bool, ci_partial: Bool) -> Trace.Publication:
  trace_finish(trace_accept(trace_start(from,to,observed),records,native,partial,t3_partial,ci_partial))
