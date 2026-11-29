import Base
import ./activity-spans.bend as S
import ./runtime/classify.bend as C

def same(repo: String, run: String, attempt: String, sha: String, record: S.Evidence) -> Bool:
  match record:
    case S.Evidence{_,_,_,_,id,_,_,_,_,_,_,_,_,_,r,a,h,_}:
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

def nonempty(value: String) -> Bool:
  Bool.not(String.is_empty(value))

def exact(links: List<&2,S.Evidence>, +repo: String, +run: String, +attempt: String, +sha: String,
    +pr: String, +link: Link) -> Link:
  match links:
    case []: link
    case +row <> rest:
      match row:
        case S.Evidence{_,kind,_,+thread,_,_,number,_,_,_,_,_,_,_,owner_repo,_,_,_}:
          +direct = same(repo,run,attempt,sha,row)
          +through_pr = Bool.and(String.eq(kind,"t3_pr_link"),
            Bool.and(nonempty(pr),Bool.and(String.eq(pr,number),String.eq(repo,owner_repo))))
          +valid = Bool.and(nonempty(thread),Bool.or(direct,through_pr))
          exact(rest,repo,run,attempt,sha,pr,Bool.pick(Link,valid,bind(link,thread),link))

def identity(+repo: String,+run: String,+attempt: String,+sha: String) -> Bool:
  Bool.and(nonempty(repo),Bool.and(nonempty(run),Bool.and(nonempty(attempt),nonempty(sha))))

def component(+value: String) -> String:
  String.concat([Nat.show(String.length(value)),":",value])

def key(repo: String,run: String,attempt: String,sha: String) -> String:
  String.concat([component(repo),component(run),component(attempt),sha])

def resolve_attempt(valid: Bool, links: List<&2,S.Evidence>, repo: String, run: String, attempt: String,
    sha: String, pr: String) -> Link:
  match valid:
    case True{}: exact(links,repo,run,attempt,sha,pr,Unlinked{})
    case False{}: Unlinked{}

def attempt_links(rows: List<&2,S.Evidence>, +links: List<&2,S.Evidence>, table: Map<&2,Link>) -> Map<&2,Link>:
  match rows:
    case []: table
    case S.Evidence{_,_,_,_,+run,_,pr,_,_,_,_,_,_,_,+repo,+attempt,+sha,_} <> rest:
      +binding = resolve_attempt(identity(repo,run,attempt,sha),links,repo,run,attempt,sha,pr)
      attempt_links(rest,links,Map.set(&2,Link,table,key(repo,run,attempt,sha),binding))

def binding(entry: Map<&2,Link> & Link) -> Link:
  match entry:
    case (_, value): value

def evidence(row: S.Evidence, table: Map<&2,Link>) -> Link:
  match row:
    case S.Evidence{_,_,_,_,run,_,_,_,_,_,_,_,_,_,repo,attempt,sha,_}:
      binding(Map.get(Link,Unlinked{},table,key(repo,run,attempt,sha)))

def linked(row: S.Evidence, match_link: Link, tail: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match row match_link:
    case S.Evidence{src,kind,id,_,run,session,group,status,stamp,seen,rev,a,b,c,repo,attempt,sha,job} Linked{thread}:
      S.Evidence{src,kind,id,thread,run,session,group,status,stamp,seen,rev,a,b,c,repo,attempt,sha,job} <> tail
    case _ _: tail

def joined(rows: List<&2,S.Evidence>, +table: Map<&2,Link>, result: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match rows:
    case []: List.reverse(&2,S.Evidence,result)
    case +item <> rest: joined(rest,table,linked(item,evidence(item,table),result))

def join(rows: List<&2,S.Evidence>, links: List<&2,S.Evidence>, attempts: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  joined(rows,attempt_links(attempts,links,Map.new(&2,Link)),[])

def step_lane(+repo: String, +run: String, attempt: String, +job: String, +number: Nat, program: String, action: String,
    +status: String, start: Nat, end: Nat, lo: Nat, hi: Nat, +tail: List<&2,S.Thread>) -> List<&2,S.Thread>:
  +category = C.category(program,action)
  +label = Bool.pick(String,String.is_empty(category),"Step execution",category)
  +failed = Bool.or(String.eq(status,"failure"),String.eq(status,"timed_out"))
  +operation = Bool.pick(String,failed,String.concat([label," failed"]),label)
  +id = String.concat(["Step ",Nat.show(number)," · Job ",job," · ",repo," #",run,"/",attempt])
  +url = String.concat(["https://github.com/",repo,"/actions/runs/",run,"/job/",job,"#step:",Nat.show(number),":1"])
  +spans = S.clip(S.span(start,end,"CI",operation,url,[]),lo,hi)
  Bool.pick(List<&2,S.Thread>,List.is_empty(&2,S.Span,spans),tail,S.Thread{id,spans} <> tail)

def lane(record: S.Evidence, +lo: Nat, +hi: Nat, named: Bool, +tail: List<&2,S.Thread>) -> List<&2,S.Thread>:
  match record:
    case S.Evidence{_,"github_actions_step",_,_,run,program,action,status,_,_,_,number,start,end,repo,attempt,_,job}:
      step_lane(repo,run,attempt,job,number,program,action,status,start,end,lo,hi,tail)
    case S.Evidence{_,kind,_,_,run,_,+name,+status,_,_,_,created,+start,end,repo,attempt,job_sha,job}:
      +attempt_lane = String.eq(kind,"github_actions_attempt")
      +label = Bool.pick(String,attempt_lane,"Attempt",String.concat(["Job ",job]))
      +id = String.concat([label," · ",repo," #",run,"/",attempt])
      +execute = Bool.pick(String,attempt_lane,"Attempt elapsed",
        Bool.pick(String,Bool.or(String.eq(status,"failure"),String.eq(status,"timed_out")),"Job failed","Job execution"))
      +queue = Bool.pick(String,attempt_lane,"Attempt queue","Job queue")
      +prefix = Bool.pick(String,Bool.and(named,Bool.not(String.is_empty(name))),String.append(name," · "),"")
      +spans = S.clip(S.span(created,start,"CI",String.append(prefix,queue),"",
        S.span(start,end,"CI",String.append(prefix,execute),"",[])),lo,hi)
      Bool.pick(List<&2,S.Thread>,Nat.is_gt(List.length(&2,S.Span,spans),0n),S.Thread{id,spans} <> tail,tail)

def lanes(rows: List<&2,S.Evidence>, +from: Nat,+to: Nat, +named: Bool, result: List<&2,S.Thread>) -> List<&2,S.Thread>:
  match rows:
    case []: List.reverse(&2,S.Thread,result)
    case head <> rest: lanes(rest,from,to,named,lane(head,from,to,named,result))

def timeline(rows: List<&2,S.Evidence>, from: Nat,to: Nat) -> List<&2,S.Thread>:
  lanes(rows,from,to,False{},[])

def overview_jobs(rows: List<&2,S.Evidence>, from: Nat,to: Nat) -> List<&2,S.Thread>:
  lanes(rows,from,to,True{},[])
