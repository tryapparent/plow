import Base
import ../activity-spans.bend as S
import ../activity-ci.bend as CI
import ../thread-command-links.bend as Link
import ../runtime/json.bend as W

type Receipt is Data:
  Missing{}
  Watch{id: String, repository: String, pr: String, head: String, registered: Nat, outcome: String}
  Conflict{}

def key(thread: String, run: String, at: Nat) -> String:
  W.key(thread,W.key(run,Nat.show(at)))

def add(found: Map<&2,Receipt> & Receipt, lookup: String, watch: Receipt) -> Map<&2,Receipt>:
  match found:
    case (table,Missing{}): Map.set(&2,Receipt,table,lookup,watch)
    case (table,_): Map.set(&2,Receipt,table,lookup,Conflict{})

def check_outcome(outcome: String) -> String:
  match outcome:
    case "success": "success"
    case "failure": "failure"
    case _: ""

def index(rows: List<&2,S.Evidence>, +table: Map<&2,Receipt>) -> Map<&2,Receipt>:
  match rows:
    case []: table
    case S.Evidence{_,_,id,thread,run,_,pr,status,at,_,_,registered,_,_,repo,_,head,_,_,_} <> rest:
      +lookup = key(thread,run,at)
      index(rest,add(Map.get(Receipt,Missing{},table,lookup),lookup,Watch{id,repo,pr,head,registered,check_outcome(status)}))

def receipt(found: Map<&2,Receipt> & Receipt) -> Receipt:
  match found:
    case (_,value): value

def replace(+gap: S.Evidence, watch: Receipt, +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match gap watch:
    case S.Evidence{+source,kind,id,+thread,+run,"notification_wait",group,status,+at,+seen,+rev,first,+lo,+hi,_,_,_,_,_,_}
         Watch{watch_id,+repo,+pr,+head,+registered,outcome}:
      +start = Nat.max(lo,registered)
      +valid = Bool.and(Bool.and(Nat.is_gt(registered,0n),Nat.is_lt(start,hi)),
        Bool.and(W.named(repo),Bool.and(W.named(pr),W.named(head))))
      +prefix : S.Evidence = S.Evidence{source,kind,id,thread,run,"notification_wait",group,status,at,seen,rev,first,lo,start,
        "","","","", "",S.no_tool_evidence()}
      +wait : S.Evidence = S.Evidence{source,"t3_ci_wait",watch_id,thread,run,"",pr,outcome,at,seen,rev,registered,start,hi,
        repo,"",head,"","",S.no_tool_evidence()}
      Bool.pick(List<&2,S.Evidence>,valid,
        wait <> Bool.pick(List<&2,S.Evidence>,Nat.is_lt(lo,start),prefix <> out,out),gap <> out)
    case _ _: gap <> out

def gaps(rows: List<&2,S.Evidence>, +watches: Map<&2,Receipt>, +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match rows:
    case []: out
    case +gap <> rest:
      match gap:
        case S.Evidence{_,_,_,thread,run,_,_,_,at,_,_,_,_,_,_,_,_,_,_,_}:
          gaps(rest,watches,replace(gap,receipt(Map.get(Receipt,Missing{},watches,key(thread,run,at))),out))

def waits_for_thread(found: Map<&2,List<&2,S.Evidence>> & List<&2,S.Evidence>, thread: String,
    wait: S.Evidence) -> Map<&2,List<&2,S.Evidence>>:
  match found:
    case (table,rows): Map.set(&2,List<&2,S.Evidence>,table,thread,wait <> rows)

def index_waits(rows: List<&2,S.Evidence>, +table: Map<&2,List<&2,S.Evidence>>) -> Map<&2,List<&2,S.Evidence>>:
  match rows:
    case []: table
    case +row <> rest:
      match row:
        case S.Evidence{_,"t3_ci_wait",_,+thread,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
          index_waits(rest,waits_for_thread(Map.get(List<&2,S.Evidence>,[],table,thread),thread,row))
        case _: index_waits(rest,table)

type Parent is Data:
  Parent{id: String, start: Nat, end: Nat, attemptSpan: Bool}
  NoParent{}
  Ambiguous{}

def bind(next: Parent, previous: Parent) -> Parent:
  match previous:
    case NoParent{}: next
    case _: Ambiguous{}

def parent(waits: List<&2,S.Evidence>, +repo: String, +pr: String, +head: String,
    +first: Nat, +start: Nat, +end: Nat, +job_tail: Nat, +out: Parent) -> Parent:
  match waits:
    case []: out
    case S.Evidence{_,_,id,_,_,_,number,_,_,_,_,_,+lo,+hi,other_repo,_,other_head,_,_,_} <> rest:
      +at = Bool.pick(Nat,Nat.is_gt(start,0n),start,first)
      +started_inside = Bool.and(Nat.is_le(lo,at),Nat.is_lt(at,hi))
      +witness = Bool.pick(Nat,Nat.is_gt(end,0n),end,job_tail)
      +finished_inside = Bool.and(Nat.is_lt(at,lo),Bool.and(Nat.is_lt(lo,witness),Nat.is_le(witness,hi)))
      +matches = Bool.and(Bool.and(String.eq(repo,other_repo),Bool.and(String.eq(pr,number),String.eq(head,other_head))),
        Bool.or(started_inside,finished_inside))
      +timed = Bool.and(Nat.is_gt(start,0n),Nat.is_lt(start,end))
      parent(rest,repo,pr,head,first,start,end,job_tail,Bool.pick(Parent,matches,
        bind(Parent{String.append("ci-wait:",id),lo,hi,timed},out),out))

def add_attempt(found: Map<&2,List<&2,S.Evidence>> & List<&2,S.Evidence>, +table: Map<&2,Parent>,
    +repo: String, key: String, +head: String, pr: String, first: Nat, start: Nat, end: Nat, job_tail: Nat)
    -> Map<&2,List<&2,S.Evidence>> & Map<&2,Parent>:
  match found:
    case (waits,rows): (waits,Map.set(&2,Parent,table,key,
      parent(rows,repo,pr,head,first,start,end,job_tail,NoParent{})))

def latest_job(found: Map<&2,Nat> & Nat, key: String, end: Nat) -> Map<&2,Nat>:
  match found:
    case (table,prior): Map.set(&2,Nat,table,key,Nat.max(prior,end))

def job_ends(rows: List<&2,S.Evidence>, +table: Map<&2,Nat>) -> Map<&2,Nat>:
  match rows:
    case []: table
    case S.Evidence{_,"github_actions_job",_,_,run,_,_,_,_,_,_,_,start,+end,repo,attempt,head,_,_,_} <> rest:
      +key = CI.key(repo,run,attempt,head)
      job_ends(rest,Bool.pick(Map<&2,Nat>,S.valid(start,end),latest_job(Map.get(Nat,0n,table,key),key,end),table))
    case _ <> rest: job_ends(rest,table)

def job_end(found: Map<&2,Nat> & Nat) -> Nat:
  match found:
    case (_,end): end

def index_attempts(rows: List<&2,S.Evidence>, +ends: Map<&2,Nat>,
    state: Map<&2,List<&2,S.Evidence>> & Map<&2,Parent>) -> Map<&2,Parent>:
  match rows state:
    case [] Tuple{_,table}: table
    case S.Evidence{_,"github_actions_attempt",_,thread,run,_,pr,_,_,_,_,first,start,end,+repo,attempt,+head,_,_,_} <> rest
         Tuple{waits,table}:
      +key = CI.key(repo,run,attempt,head)
      +tail = job_end(Map.get(Nat,0n,ends,key))
      index_attempts(rest,ends,add_attempt(Map.get(List<&2,S.Evidence>,[],waits,thread),table,repo,key,head,pr,first,start,end,tail))
    case _ <> rest _: index_attempts(rest,ends,state)

def span_parent(found: Map<&2,Parent> & Parent, kind: String, start: Nat, end: Nat) -> String:
  match found:
    case (_,Parent{id,lo,hi,timed}):
      +overlap = Bool.and(Nat.is_lt(lo,end),Nat.is_lt(start,hi))
      Bool.pick(String,Bool.and(overlap,Bool.or(String.eq(kind,"github_actions_attempt"),Bool.not(timed))),id,"")
    case _: ""

def linked(rows: List<&2,S.Evidence>, +parents: Map<&2,Parent>, +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match rows:
    case []: out
    case +row <> rest:
      match row:
        case S.Evidence{_,"github_actions_step",_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
          linked(rest,parents,row <> out)
        case S.Evidence{source,+kind,id,thread,+run,session,group,status,at,seen,rev,+first,+start,+end,+repo,+attempt,+head,job,_,tool}:
          +parent_id = span_parent(Map.get(Parent,NoParent{},parents,CI.key(repo,run,attempt,head)),kind,
            Bool.pick(Nat,Nat.is_gt(first,0n),Nat.min(first,start),start),Nat.max(start,end))
          linked(rest,parents,S.Evidence{source,kind,id,thread,run,session,group,status,at,seen,rev,first,start,end,
            repo,attempt,head,job,parent_id,tool} <> out)

def attach(+rows: List<&2,S.Evidence>, waits: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  linked(rows,index_attempts(rows,job_ends(rows,Map.new(&2,Nat)),(index_waits(waits,Map.new(&2,List<&2,S.Evidence>)),Map.new(&2,Parent))),[])

type Bounds is Data:
  Bounds{start: Nat, end: Nat}

def wait_bounds(rows: List<&2,Link.Span>, +out: List<&2,Bounds>) -> List<&2,Bounds>:
  match rows:
    case []: out
    case Link.Span{_,_,_,_,_,_,start,end,_,_,_,_,_,"ci_wait"} <> rest: wait_bounds(rest,Bounds{start,end} <> out)
    case _ <> rest: wait_bounds(rest,out)

def overlaps(waits: List<&2,Bounds>, +start: Nat, +end: Nat) -> Bool:
  match waits:
    case []: False{}
    case Bounds{lo,hi} <> rest:
      Bool.or(Bool.and(Nat.is_lt(lo,end),Nat.is_lt(start,hi)),overlaps(rest,start,end))

def present(result: Set & Bool) -> Bool:
  match result:
    case (_,found): found

def span_ids(rows: List<&2,Link.Span>, +out: Set) -> Set:
  match rows:
    case []: out
    case Link.Span{id,_,_,_,_,_,_,_,_,_,_,_,_,_} <> rest: span_ids(rest,Set.add(out,id))

def hide_orphans(rows: List<&2,Link.Span>, +ids: Set, +waits: List<&2,Bounds>, +out: Set) -> Set:
  match rows:
    case []: out
    case Link.Span{id,parent,_,"github_history",_,_,start,end,_,_,_,_,_,_} <> rest:
      hide_orphans(rest,ids,waits,Bool.pick(Set,Bool.and(Bool.not(present(Set.has(ids,parent))),overlaps(waits,start,end)),
        Set.add(out,id),out))
    case _ <> rest: hide_orphans(rest,ids,waits,out)

def hide_children(rows: List<&2,Link.Span>, +out: Set) -> Set:
  match rows:
    case []: out
    case Link.Span{id,parent,_,"github_history",_,_,_,_,_,_,_,_,_,_} <> rest:
      hide_children(rest,Bool.pick(Set,present(Set.has(out,parent)),Set.add(out,id),out))
    case _ <> rest: hide_children(rest,out)

def visible(rows: List<&2,Link.Span>, +hidden: Set, +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match rows:
    case []: List.reverse(&2,Link.Span,out)
    case +span <> rest:
      match span:
        case Link.Span{id,_,_,_,_,_,_,_,_,_,_,_,_,_}:
          visible(rest,hidden,Bool.pick(List<&2,Link.Span>,present(Set.has(hidden,id)),out,span <> out))

def restrict_path(+spans: List<&2,Link.Span>, waits: List<&2,Bounds>) -> List<&2,Link.Span>:
  match waits:
    case []: spans
    case _:
      +root = hide_orphans(spans,span_ids(spans,Set.new()),waits,Set.new())
      visible(spans,hide_children(spans,hide_children(spans,root)),[])

def path_spans(+spans: List<&2,Link.Span>) -> List<&2,Link.Span>:
  restrict_path(spans,wait_bounds(spans,[]))
