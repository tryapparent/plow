import Base
import ./activity-spans.bend as S
import ./activity-ci.bend as CI
import ./runtime/classify.bend as C

type Span is Data:
  Span{id: String, parent: String, name: String, source: String, evidenceId: String, status: String,
    start: Nat, end: Nat, url: String}

type ThreadTrace is Data:
  ThreadTrace{spans: List<&2, Span>, unknown: Nat, partial: Bool, ciPartial: Bool}

def named(value: String) -> Bool:
  Bool.not(String.is_empty(value))

def within(+a: Nat, +b: Nat, +lo: Nat, hi: Nat) -> Bool:
  Bool.and(Nat.is_gt(a,0n),Bool.and(Nat.is_le(a,b),Bool.and(Nat.is_le(lo,b),Nat.is_le(a,hi))))

def add(+span: Span, from: Nat, to: Nat, +tail: List<&2,Span>) -> List<&2,Span>:
  match span:
    case Span{_,_,_,_,_,_,a,b,_}:
      Bool.pick(List<&2,Span>,within(a,b,from,to),span <> tail,tail)

def t3_key(run: String) -> String:
  String.append("run:",run)

def ci_key(repo: String,run: String,attempt: String,sha: String) -> String:
  String.append("ci:",CI.key(repo,run,attempt,sha))

def ci_url(repo: String,run: String) -> String:
  String.concat(["https://github.com/",repo,"/actions/runs/",run])

def project_kind(kind: String, +source: String, +id: String, +run: String, session: String, group: String,
    status: String, first: Nat, +s: Nat, e: Nat, +repo: String, +attempt: String, sha: String, +job: String,
    +lo: Nat, +hi: Nat, +tail: List<&2,Span>) -> List<&2,Span>:
  match kind:
    case "run":
      +wait = add(Span{String.append("admission:",id),"","T3 admission wait",source,id,"",first,s,""},lo,hi,tail)
      add(Span{t3_key(run),"","Agent run",source,id,status,s,e,""},lo,hi,wait)
    case "operation":
      +name = S.safe_operation(group)
      Bool.pick(List<&2,Span>,named(name),
        add(Span{String.append("operation:",id),t3_key(run),name,source,id,status,s,e,""},lo,hi,tail),tail)
    case "github_actions_attempt":
      +key = ci_key(repo,run,attempt,sha)
      +url = String.concat([ci_url(repo,run),"/attempts/",attempt])
      +wait = add(Span{String.append("queue:",key),"","CI attempt queue",source,id,"",first,s,url},lo,hi,tail)
      +name = String.concat(["CI attempt ",attempt," · ",repo," #",run])
      add(Span{key,"",name,source,id,status,s,e,url},lo,hi,wait)
    case "github_actions_job":
      +parent = ci_key(repo,run,attempt,sha)
      +key = String.concat([parent,"/job/",job])
      +url = String.concat([ci_url(repo,run),"/job/",job])
      +wait = add(Span{String.append("queue:",key),parent,"CI job queue",source,id,"",first,s,url},lo,hi,tail)
      +name = String.concat(["CI job · ",group," #",job])
      add(Span{key,parent,name,source,id,status,s,e,url},lo,hi,wait)
    case "github_actions_step":
      +parent = String.concat([ci_key(repo,run,attempt,sha),"/job/",job])
      +step = Nat.show(first)
      +key = String.concat([parent,"/step/",step])
      +url = String.concat([ci_url(repo,run),"/job/",job,"#step:",step,":1"])
      +base = String.append("CI step ",step)
      +category = C.category(session,group)
      +name = Bool.pick(String,named(category),String.concat([base," · ",category]),base)
      add(Span{key,parent,name,source,id,status,s,e,url},lo,hi,tail)
    case _: tail

def project(row: S.Evidence, lo: Nat, hi: Nat, tail: List<&2,Span>) -> List<&2,Span>:
  match row:
    case S.Evidence{source,kind,id,_,run,session,group,status,_,_,_,first,s,e,repo,attempt,sha,job}:
      project_kind(kind,source,id,run,session,group,status,first,s,e,repo,attempt,sha,job,lo,hi,tail)

def missing(kind: String, +a: Nat, +b: Nat) -> Bool:
  match kind:
    case "run": Bool.not(within(a,b,0n,b))
    case "operation": Bool.not(within(a,b,0n,b))
    case "github_actions_attempt": Bool.not(within(a,b,0n,b))
    case "github_actions_job": Bool.not(within(a,b,0n,b))
    case "github_actions_step": Bool.not(within(a,b,0n,b))
    case _: False{}

def collect(rows: List<&2,S.Evidence>, +thread: String, +lo: Nat, +hi: Nat,
    +spans: List<&2,Span>, +unknown: Nat, +partial: Bool, +ci_partial: Bool) -> ThreadTrace:
  match rows:
    case []: ThreadTrace{List.reverse(&2,Span,spans),unknown,partial,ci_partial}
    case +row <> rest:
      match row:
        case S.Evidence{_,kind,_,owner,_,_,_,_,stamp,_,_,_,a,b,_,_,_,_}:
          +own = String.eq(owner,thread)
          +gap = Bool.and(Nat.is_le(lo,stamp),missing(kind,a,b))
          collect(rest,thread,lo,hi,Bool.pick(List<&2,Span>,own,project(row,lo,hi,spans),spans),
            Nat.add(unknown,Bool.pick(Nat,Bool.and(own,gap),1n,0n)),partial,ci_partial)
