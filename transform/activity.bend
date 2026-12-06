import Base
import ./activity-spans.bend as S
import ./activity-ci.bend as CI
import ./thread-lifecycle.bend as Life
import ./runtime/json.bend as W
import ./runtime/pair.bend as P

type Receipt is Data:
  Missing{}
  Current{record: S.Evidence, input: P.TextClaim, fingerprint: P.TextClaim}
  Conflict{revision: Nat, kind: String, ownership: Maybe<&2,S.Evidence>}
  Step{latest: Receipt, details: Map<&2,CI.StepDetail>}

type Batch is Data:
  Batch{id: String, runs: List<&2, S.Evidence>, ops: List<&2, S.Evidence>}

def key(+left: String,right: String) -> String:
  String.concat([Nat.show(String.length(left)),":",left,right])

def receipt_kind(+kind: String) -> String:
  Bool.pick(String,String.eq(kind,"t3_scheduled_trigger"),"t3_human_input",kind)

def signature(item: S.Evidence, ci_attempt: Bool, pr_sparse: Bool, watch_missing_status: Bool, +operation_completion: Bool) -> String:
  match item:
    case S.Evidence{source,kind,id,thread,run,session,group,status,stamp,_,revision,a,+b,c,repo,attempt,sha,job,_,_}:
      +evidence = Bool.pick(String,ci_attempt,"",id)
      +claim = Bool.pick(String,pr_sparse,"",group)
      +outcome = Bool.pick(String,watch_missing_status,"",status)
      +clock = Bool.pick(Nat,operation_completion,b,stamp)
      +end = Bool.pick(Nat,operation_completion,0n,c)
      String.concat([key(source,receipt_kind(kind)),key(evidence,thread),key(run,session),key(claim,outcome),key(Nat.show(clock),Nat.show(revision)),
        key(Nat.show(a),Nat.show(b)),key(Nat.show(end),repo),key(attempt,sha),job])

def completes_operation(before: S.Evidence, after: S.Evidence) -> Bool:
  match before after:
    case S.Evidence{"t3_history","operation",_,_,_,_,_,_,stamp,_,_,_,start,0n,_,_,_,_,_,_}
         S.Evidence{"t3_history","operation",_,_,_,_,_,_,finished,_,_,_,began,+end,_,_,_,_,_,_}:
      Bool.and(Nat.is_eq(stamp,start),Bool.and(Nat.is_eq(finished,end),S.valid(began,end)))
    case _ _: False{}

def pr_claim(row: S.Evidence) -> String:
  match row:
    case S.Evidence{_,_,_,_,_,_,value,_,_,_,_,_,_,_,_,_,_,_,_,_}: value

def status_claim(row: S.Evidence) -> String:
  match row:
    case S.Evidence{_,_,_,_,_,_,_,status,_,_,_,_,_,_,_,_,_,_,_,_}: status

def later_running_observation(previous: S.Evidence, next: S.Evidence) -> Bool:
  match previous next:
    case S.Evidence{_,_,_,_,_,_,_,_,_,before,_,_,_,_,_,_,_,_,_,_}
         S.Evidence{"t3_history","run",_,_,_,_,_,"running",_,after,_,_,_,_,_,_,_,_,_,_}:
      Nat.is_gt(after,before)
    case _ _: False{}

def one_missing(a: String, b: String) -> Bool:
  match a b:
    case "" +present: W.named(present)
    case +present "": W.named(present)
    case _ _: False{}

def same_revision(+previous: S.Evidence, +record: S.Evidence, +ci_attempt: Bool, ci_watch: Bool) -> Bool:
  +sparse = Bool.and(ci_attempt,one_missing(pr_claim(previous),pr_claim(record)))
  +watch_sparse = Bool.and(ci_watch,one_missing(status_claim(previous),status_claim(record)))
  String.eq(signature(previous,ci_attempt,sparse,watch_sparse,False{}),signature(record,ci_attempt,sparse,watch_sparse,False{}))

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

def merge_input(selected: S.Evidence, input: P.TextClaim, match_claim: P.TextClaim, +record: S.Evidence) -> Receipt:
  Current{selected,P.text_claim(input,tool_input(record)),P.text_claim(match_claim,fingerprint(record))}

def merge_revision(same: Bool, +previous: S.Evidence, +input: P.TextClaim, +match_claim: P.TextClaim,
    +record: S.Evidence, revision: Nat, +kind: String, +ci_attempt: Bool, ci_watch: Bool) -> Receipt:
  match same:
    case True{}:
      +richer = Bool.or(Bool.and(ci_attempt,CI.prefer_attempt_receipt(previous,record)),
        Bool.or(Bool.and(ci_watch,W.named(status_claim(record))),
          Bool.or(Bool.or(has_syntax(record),String.eq(kind,"t3_scheduled_trigger")),
            later_running_observation(previous,record))))
      merge_input(Bool.pick(S.Evidence,richer,record,previous),input,match_claim,record)
    case False{}:
      Conflict{revision,kind,Bool.pick(Maybe<&2,S.Evidence>,ci_attempt,CI.agree(Some{previous},record),None{})}

def merge_same_revision(completion: Bool, ends_here: Bool, +previous: S.Evidence, input: P.TextClaim,
    match_claim: P.TextClaim, +record: S.Evidence, revision: Nat, +kind: String) -> Receipt:
  match completion:
    case True{}:
      +same = String.eq(signature(previous,False{},False{},False{},True{}),signature(record,False{},False{},False{},True{}))
      Bool.pick(Receipt,same,merge_input(Bool.pick(S.Evidence,ends_here,record,previous),input,match_claim,record),
        Conflict{revision,kind,None{}})
    case False{}:
      +ci_attempt = String.eq(kind,"github_actions_attempt")
      +ci_watch = String.eq(kind,"t3_pr_watch_result")
      merge_revision(same_revision(previous,record,ci_attempt,ci_watch),previous,input,match_claim,record,revision,kind,ci_attempt,ci_watch)

def resolve_current(newer: Bool, older: Bool, +previous: S.Evidence, input: P.TextClaim, match_claim: P.TextClaim,
    +record: S.Evidence, revision: Nat, +kind: String) -> Receipt:
  match newer older:
    case True{} _: current(record)
    case False{} True{}: Current{previous,input,match_claim}
    case False{} False{}:
      +ends_here = completes_operation(previous,record)
      +completion = Bool.or(ends_here,completes_operation(record,previous))
      merge_same_revision(completion,ends_here,previous,input,match_claim,record,revision,kind)

def resolve(prior: Receipt, +record: S.Evidence, +revision: Nat, +kind: String) -> Receipt:
  match prior kind:
    case Missing{} "github_actions_step":
      Step{current(record),CI.step_details(CI.has_step_detail(record),Map.new(&2,CI.StepDetail),record)}
    case Missing{} _: current(record)
    case Step{latest,details} label: Step{resolve(latest,record,revision,label),CI.step_details(CI.has_step_detail(record),details,record)}
    case Conflict{+at,prior_kind,+ownership} _:
      +witness = Bool.pick(Maybe<&2,S.Evidence>,Nat.is_eq(at,revision),CI.agree(ownership,record),ownership)
      Bool.pick(Receipt,Nat.is_lt(at,revision),current(record),Conflict{at,prior_kind,witness})
    case Current{+previous,+input,+match_claim} label:
      match previous:
        case S.Evidence{_,_,_,_,_,_,_,_,_,_,+at,_,_,_,_,_,_,_,_,_}:
          resolve_current(Nat.is_lt(at,revision),Nat.is_lt(revision,at),previous,input,match_claim,record,revision,label)

def update(entry: Map<&2, Receipt> & Receipt, id: String, record: S.Evidence, revision: Nat, kind: String) -> Map<&2, Receipt>:
  match entry:
    case (table, Missing{}): Map.set(&2,Receipt,table,id,resolve(Missing{},record,revision,kind))
    case (table, prior): Map.put(&2,Receipt,table,id,resolve(prior,record,revision,kind))

def entity(item: S.Evidence) -> String:
  match item:
    case S.Evidence{source,+kind,id,_,run,_,_,_,_,_,_,first,_,_,repo,attempt,sha,job,_,_}:
      +action = Bool.or(String.eq(kind,"github_actions_job"),String.eq(kind,"github_actions_attempt"))
      +step = String.eq(kind,"github_actions_step")
      +job_key = key(repo,key(run,key(attempt,job)))
      +receipt = Bool.pick(String,step,key(job_key,key(sha,Nat.show(first))),Bool.pick(String,action,job_key,id))
      key(String.reverse(receipt),key(source,receipt_kind(kind)))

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
    case Step{Current{record,input,match_claim},details} <> rest:
      +row = with_input(record,input,match_claim)
      selected(rest,CI.recover_step(details,row) <> rows,conflicts,lifecycle_disputed,ci_disputed,ownership_disputed)
    case Step{Conflict{_,_,_},_} <> rest:
      selected(rest,rows,Nat.add(conflicts,1n),lifecycle_disputed,True{},ownership_disputed)
    case Step{_,_} <> rest: selected(rest,rows,conflicts,lifecycle_disputed,ci_disputed,ownership_disputed)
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
