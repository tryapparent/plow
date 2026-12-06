import Base
import ./activity-spans.bend as S
import ./runtime/json.bend as W

def same(repo: String, run: String, attempt: String, sha: String, record: S.Evidence) -> Bool:
  match record:
    case S.Evidence{_,_,_,_,id,_,_,_,_,_,_,_,_,_,r,a,h,_,_,_}:
      Bool.and(String.eq(repo,r),Bool.and(String.eq(run,id),Bool.and(String.eq(attempt,a),String.eq(sha,h))))

type Link is Data:
  Unlinked{}
  Linked{thread: String}
  Ambiguous{}

def bind(previous: Link, +thread: String) -> Link:
  match previous:
    case Unlinked{}: Linked{thread}
    case Linked{other}: Bool.pick(Link,String.eq(thread,other),Linked{thread},Ambiguous{})
    case Ambiguous{}: Ambiguous{}

# Job inventory can change independently of the attempt's updated clock.
# Preserve a known PR link, then keep a deterministic source witness.
def prefer_attempt_receipt(previous: S.Evidence, record: S.Evidence) -> Bool:
  match previous record:
    case S.Evidence{_,_,id,_,_,_,pr,_,_,+seen,_,_,_,_,_,_,_,_,_,_}
         S.Evidence{_,_,next,_,_,_,next_pr,_,_,+observed,_,_,_,_,_,_,_,_,_,_}:
      +prior_linked = W.named(pr)
      +next_linked = W.named(next_pr)
      +later = Bool.or(Nat.is_gt(observed,seen),Bool.and(Nat.is_eq(observed,seen),String.is_lt(next,id)))
      Bool.pick(Bool,Bool.and(prior_linked,next_linked),later,Bool.or(next_linked,Bool.and(Bool.not(prior_linked),later)))

def nonempty(value: String) -> Bool:
  Bool.not(String.is_empty(value))

def exact(links: List<&2,S.Evidence>, +repo: String, +run: String, +attempt: String, +sha: String,
    +pr: String, +link: Link) -> Link:
  match links:
    case []: link
    case +row <> rest:
      match row:
        case S.Evidence{_,kind,_,+thread,_,_,number,_,_,_,_,_,_,_,owner_repo,_,_,_,_,_}:
          +direct = same(repo,run,attempt,sha,row)
          +through_pr = Bool.and(Bool.or(String.eq(kind,"t3_pr_link"),String.eq(kind,"codex_pr_link")),
            Bool.and(nonempty(pr),Bool.and(String.eq(pr,number),String.eq(repo,owner_repo))))
          +valid = Bool.and(nonempty(thread),Bool.or(direct,through_pr))
          exact(rest,repo,run,attempt,sha,pr,Bool.pick(Link,valid,bind(link,thread),link))

def identity(+repo: String,+run: String,+attempt: String,+sha: String) -> Bool:
  Bool.and(nonempty(repo),Bool.and(nonempty(run),Bool.and(nonempty(attempt),nonempty(sha))))

def component(+value: String) -> String:
  String.concat([Nat.show(String.length(value)),":",value])

def key(repo: String,run: String,attempt: String,sha: String) -> String:
  String.concat([component(repo),component(run),component(attempt),sha])

type StepDetail is Data:
  NoDetail{}
  StepDetail{record: S.Evidence, revision: Nat, id: String}
  DisputedDetail{revision: Nat, detail: Nat}

def step_clock_key(row: S.Evidence) -> String:
  match row:
    case S.Evidence{_,_,_,_,_,_,_,status,stamp,_,_,_,start,end,_,_,sha,_,_,_}:
      String.concat([component(sha),component(status),component(Nat.show(stamp)),component(Nat.show(start)),Nat.show(end)])

def has_step_detail(row: S.Evidence) -> Bool:
  match row:
    case S.Evidence{_,_,_,_,_,_,action,_,_,_,_,_,_,_,_,_,_,_,+input,S.ToolEvidence{_,syntax}}:
      +label = W.field(syntax,"stepName")
      +generic = Bool.and(String.eq(input,"bash"),Bool.or(String.is_empty(label),String.eq(label,"Run bash")))
      Bool.or(nonempty(action),Bool.and(Bool.or(nonempty(input),nonempty(label)),Bool.not(generic)))

def measured(value: W.Value) -> Bool:
  match value:
    case W.ObjectValue{_ <> _}: True{}
    case _: False{}

def detail_depth(row: S.Evidence) -> Nat:
  match row:
    case S.Evidence{_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,S.ToolEvidence{_,+syntax}}:
      Bool.pick(Nat,measured(W.at(syntax,"scriptCommands")),2n,
        Bool.pick(Nat,W.named(W.field(syntax,"scriptOperation")),1n,0n))

def prefer_detail(+next: Nat, +old: Nat, by_revision: Bool) -> Bool:
  Bool.pick(Bool,Nat.is_eq(next,old),by_revision,Nat.is_gt(next,old))

def detail_with_depth(+prior: StepDetail, +row: S.Evidence, +revision: Nat, +id: String, +depth: Nat) -> StepDetail:
  match prior:
    case NoDetail{}: StepDetail{row,revision,id}
    case StepDetail{stored,+at,other}:
      +old = detail_depth(stored)
      +conflict = Bool.and(Nat.is_eq(depth,old),Bool.and(Nat.is_eq(at,revision),Bool.not(String.eq(id,other))))
      Bool.pick(StepDetail,prefer_detail(depth,old,Nat.is_gt(revision,at)),StepDetail{row,revision,id},
        Bool.pick(StepDetail,conflict,DisputedDetail{at,depth},prior))
    case DisputedDetail{at,old}:
      Bool.pick(StepDetail,prefer_detail(depth,old,Nat.is_gt(revision,at)),StepDetail{row,revision,id},prior)

def detail_version(prior: StepDetail, +row: S.Evidence, revision: Nat, id: String) -> StepDetail:
  detail_with_depth(prior,row,revision,id,detail_depth(row))

def remember(lookup: Map<&2,StepDetail> & StepDetail, clock: String, +row: S.Evidence) -> Map<&2,StepDetail>:
  match lookup row:
    case Tuple{table,prior} S.Evidence{_,_,id,_,_,_,_,_,_,_,revision,_,_,_,_,_,_,_,_,_}:
      Map.set(&2,StepDetail,table,clock,detail_version(prior,row,revision,id))

def step_details(present: Bool, +table: Map<&2,StepDetail>, +row: S.Evidence) -> Map<&2,StepDetail>:
  match present:
    case False{}: table
    case True{}:
      +clock = step_clock_key(row)
      remember(Map.get(StepDetail,NoDetail{},table,clock),clock,row)

def with_step_detail(lookup: Map<&2,StepDetail> & StepDetail, fallback: S.Evidence) -> S.Evidence:
  match lookup:
    case Tuple{_,StepDetail{row,_,_}}: row
    case _: fallback

def recover_step(table: Map<&2,StepDetail>, +row: S.Evidence) -> S.Evidence:
  with_step_detail(Map.get(StepDetail,NoDetail{},table,step_clock_key(row)),row)

def ownership_key(row: S.Evidence) -> String:
  match row:
    case S.Evidence{_,_,_,_,run,_,pr,_,_,_,_,_,_,_,repo,attempt,sha,_,_,_}:
      String.append(component(key(repo,run,attempt,sha)),pr)

def agree(prior: Maybe<&2,S.Evidence>, next: S.Evidence) -> Maybe<&2,S.Evidence>:
  match prior:
    case None{}: None{}
    case Some{+row}: Bool.pick(Maybe<&2,S.Evidence>,String.eq(ownership_key(row),ownership_key(next)),Some{row},None{})

def resolve_attempt(valid: Bool, links: List<&2,S.Evidence>, repo: String, run: String, attempt: String,
    sha: String, pr: String) -> Link:
  match valid:
    case True{}: exact(links,repo,run,attempt,sha,pr,Unlinked{})
    case False{}: Unlinked{}

def attempt_links(rows: List<&2,S.Evidence>, +links: List<&2,S.Evidence>, table: Map<&2,Link>) -> Map<&2,Link>:
  match rows:
    case []: table
    case S.Evidence{_,_,_,_,+run,_,pr,_,_,_,_,_,_,_,+repo,+attempt,+sha,_,_,_} <> rest:
      +binding = resolve_attempt(identity(repo,run,attempt,sha),links,repo,run,attempt,sha,pr)
      attempt_links(rest,links,Map.set(&2,Link,table,key(repo,run,attempt,sha),binding))

def binding(entry: Map<&2,Link> & Link) -> Link:
  match entry:
    case (_, value): value

def evidence(row: S.Evidence, table: Map<&2,Link>) -> Link:
  match row:
    case S.Evidence{_,_,_,_,run,_,_,_,_,_,_,_,_,_,repo,attempt,sha,_,_,_}:
      binding(Map.get(Link,Unlinked{},table,key(repo,run,attempt,sha)))

def linked(row: S.Evidence, match_link: Link, tail: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match row match_link:
    case S.Evidence{src,+kind,id,_,run,session,group,status,stamp,seen,rev,a,b,c,repo,attempt,sha,job,input,command} Linked{thread}:
      +step = String.eq(kind,"github_actions_step")
      S.Evidence{src,kind,id,thread,run,session,group,status,stamp,seen,rev,a,b,c,repo,attempt,sha,job,
        Bool.pick(String,step,input,""),Bool.pick(S.ToolEvidence,step,command,S.no_tool_evidence())} <> tail
    case _ _: tail

def joined(rows: List<&2,S.Evidence>, +table: Map<&2,Link>, result: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match rows:
    case []: List.reverse(&2,S.Evidence,result)
    case +item <> rest: joined(rest,table,linked(item,evidence(item,table),result))

def join(rows: List<&2,S.Evidence>, links: List<&2,S.Evidence>, attempts: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  joined(rows,attempt_links(attempts,links,Map.new(&2,Link)),[])

def lane(record: S.Evidence, +lo: Nat, +hi: Nat, +tail: List<&2,S.Thread>) -> List<&2,S.Thread>:
  match record:
    case S.Evidence{_,"github_actions_job",_,_,run,_,+name,+status,_,_,_,created,+start,end,repo,attempt,job_sha,job,_,_}:
      +id = String.concat(["Job ",job," · ",repo," #",run,"/",attempt])
      +execute = Bool.pick(String,Bool.or(String.eq(status,"failure"),String.eq(status,"timed_out")),"Job failed","Job execution")
      +prefix = Bool.pick(String,Bool.not(String.is_empty(name)),String.append(name," · "),"")
      +spans = S.clip(S.span(created,start,"CI",String.append(prefix,"Job queue"),"",
        S.span(start,end,"CI",String.append(prefix,execute),"",[])),lo,hi)
      Bool.pick(List<&2,S.Thread>,Nat.is_gt(List.length(&2,S.Span,spans),0n),S.Thread{id,spans} <> tail,tail)
    case _: tail

def lanes(rows: List<&2,S.Evidence>, +from: Nat,+to: Nat, result: List<&2,S.Thread>) -> List<&2,S.Thread>:
  match rows:
    case []: List.reverse(&2,S.Thread,result)
    case head <> rest: lanes(rest,from,to,lane(head,from,to,result))

def overview_jobs(rows: List<&2,S.Evidence>, from: Nat,to: Nat) -> List<&2,S.Thread>:
  lanes(rows,from,to,[])
