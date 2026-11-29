import Base
import ./activity-spans.bend as S
import ./activity-ci.bend as CI
import ./thread-trace.bend as Trace

type Receipt is Data:
  Missing{}
  Current{record: S.Evidence}
  Conflict{revision: Nat}

type Batch is Data:
  Batch{id: String, runs: List<&2, S.Evidence>, ops: List<&2, S.Evidence>}

def key(+left: String,right: String) -> String:
  String.concat([Nat.show(String.length(left)),":",left,right])

def signature(item: S.Evidence) -> String:
  match item:
    case S.Evidence{source,kind,id,thread,run,session,group,status,stamp,_,revision,a,b,c,repo,attempt,sha,job}:
      String.concat([key(source,kind),key(id,thread),key(run,session),key(group,status),key(Nat.show(stamp),Nat.show(revision)),
        key(Nat.show(a),Nat.show(b)),key(Nat.show(c),repo),key(attempt,sha),job])

def resolve(prior: Receipt, +record: S.Evidence, +revision: Nat) -> Receipt:
  match prior:
    case Missing{}: Current{record}
    case Conflict{+at}: Bool.pick(Receipt,Nat.is_lt(at,revision),Current{record},Conflict{at})
    case Current{+previous}:
      match previous:
        case S.Evidence{_,_,_,_,_,_,_,_,_,_,+at,_,_,_,_,_,_,_}:
          Bool.pick(Receipt,Nat.is_lt(at,revision),Current{record},
            Bool.pick(Receipt,Bool.or(Nat.is_lt(revision,at),String.eq(signature(previous),signature(record))),Current{previous},Conflict{revision}))

def update(entry: Map<&2, Receipt> & Receipt, id: String, record: S.Evidence, revision: Nat) -> Map<&2, Receipt>:
  match entry:
    case (table, prior): Map.set(&2,Receipt,table,id,resolve(prior,record,revision))

def entity(item: S.Evidence) -> String:
  match item:
    case S.Evidence{source,+kind,id,_,run,_,_,_,_,_,_,first,_,_,repo,attempt,_,job}:
      +action = Bool.or(String.eq(kind,"github_actions_job"),String.eq(kind,"github_actions_attempt"))
      +step = String.eq(kind,"github_actions_step")
      +job_key = key(repo,key(run,key(attempt,job)))
      key(source,key(kind,Bool.pick(String,step,key(job_key,Nat.show(first)),Bool.pick(String,action,job_key,id))))

def index(items: List<&2, S.Evidence>, +limit: Nat, +observed: Nat, +table: Map<&2, Receipt>) -> Map<&2, Receipt>:
  match items:
    case []: table
    case +item <> rest:
      match item:
        case S.Evidence{source,+kind,+id,_,_,_,_,_,stamp,seen,revision,_,_,_,_,_,_,_}:
          +identity = entity(item)
          +valid = Bool.and(Bool.not(Bool.or(String.is_empty(id),String.is_empty(kind))),
            Bool.and(Nat.is_le(stamp,limit),Nat.is_le(seen,observed)))
          index(rest,limit,observed,Bool.pick(Map<&2,Receipt>,valid,
            update(Map.get(Receipt,Missing{},table,identity),identity,item,revision),table))

type Indexed is Data:
  Indexed{rows: List<&2, S.Evidence>, conflicts: Nat}

def selected(items: List<&2, Receipt>, +rows: List<&2, S.Evidence>, +conflicts: Nat) -> Indexed:
  match items:
    case []: Indexed{rows,conflicts}
    case Current{row} <> rest: selected(rest,row <> rows,conflicts)
    case Conflict{_} <> rest: selected(rest,rows,Nat.add(conflicts,1n))
    case Missing{} <> rest: selected(rest,rows,conflicts)

def classified(rows: List<&2, S.Evidence>, +kind: String, +matches: List<&2,S.Evidence>) -> List<&2, S.Evidence>:
  match rows:
    case []: List.reverse(&2,S.Evidence,matches)
    case +row <> rest:
      match row:
        case S.Evidence{_,label,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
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
        case S.Evidence{_,+kind,_,+id,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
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

def thread_before(a: S.Thread,b: S.Thread) -> Bool:
  match a b:
    case S.Thread{x,_} S.Thread{y,_}: String.is_lt(x,y)

def clock_gaps(runs: List<&2, S.Evidence>, +lo: Nat, +hi: Nat) -> Nat:
  match runs:
    case []: 0n
    case S.Evidence{_,_,_,_,_,_,_,_,+stamp,_,_,r,+s,e,_,_,_,_} <> rest:
      +unknown = Bool.or(Bool.not(S.valid(r,s)),Bool.not(S.valid(s,e)))
      +in_window = Bool.and(Nat.is_ge(stamp,lo),Nat.is_lt(stamp,hi))
      Nat.add(Bool.pick(Nat,Bool.and(unknown,in_window),1n,0n),clock_gaps(rest,lo,hi))

def thread_trace_rows(indexed: Indexed, thread: String, from: Nat, to: Nat, partial: Bool, +ci_partial: Bool) -> Trace.ThreadTrace:
  match indexed:
    case Indexed{+rows,+conflicts}:
      +incomplete = Bool.or(partial,Nat.is_gt(conflicts,0n))
      +ci_gap = Bool.or(ci_partial,Nat.is_gt(conflicts,0n))
      +attempts = classifiers(rows,"github_actions_attempt")
      +links = S.concat(~S.Evidence,[classifiers(rows,"t3_ci_link"),classifiers(rows,"t3_pr_link")])
      +ci = CI.join(S.concat(~S.Evidence,[attempts,classifiers(rows,"github_actions_job"),classifiers(rows,"github_actions_step")]),links,attempts)
      +local = S.concat(~S.Evidence,[classifiers(rows,"run"),classifiers(rows,"operation")])
      Trace.collect(S.concat(~S.Evidence,[local,Bool.pick(List<&2,S.Evidence>,ci_gap,[],ci)]),
        thread,from,to,[],0n,incomplete,ci_gap)

def thread_trace(records: List<&2,S.Evidence>, thread: String, from: Nat, +to: Nat, observed: Nat,
    partial: Bool, ci_partial: Bool) -> Trace.ThreadTrace:
  thread_trace_rows(selected(Map.values(&2,Receipt,index(records,to,observed,Map.new(&2,Receipt))),[],0n),
    thread,from,to,partial,ci_partial)
