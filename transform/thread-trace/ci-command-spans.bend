import Base
import ../runtime/json.bend as W
import ../activity-spans.bend as S
import ../thread-command-links.bend as Link

def number(value: Maybe<&2,Nat>) -> Nat:
  match value:
    case Some{n}: n
    case _: 0n

def add(repo: String, +parent: Link.Span, key: String, +command: W.Value, +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match parent:
    case Link.Span{+id,_,_,_,evidence,_,lo,hi,url,_,_,_,_,_}:
      +start = Nat.max(lo,number(W.clock(command,"start")))
      +end = Nat.min(hi,number(W.clock(command,"end")))
      +input = W.field(command,"name")
      +name = String.concat([repo," · ",input])
      +status = Bool.pick(String,Nat.is_eq(number(W.clock(command,"status")),0n),"success","failure")
      +span : Link.Span = Link.Span{String.concat([id,"/command/",key]),id,name,"github_history",evidence,status,
        start,end,url,"",input,"","","ci_execution"}
      Bool.pick(List<&2,Link.Span>,Bool.and(W.named(input),S.valid(start,end)),span <> out,out)

def entries(rows: List<&2,W.Field>, +repo: String, +parent: Link.Span, +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match rows:
    case []: out
    case W.Field{key,command} <> rest: entries(rest,repo,parent,add(repo,parent,key,command,out))

def measured(value: W.Value, repo: String, +parent: Link.Span, out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match value:
    case W.ObjectValue{fields}: entries(fields,repo,parent,parent <> out)
    case _: parent <> out

def project(+value: W.Value, repo: String, parent: Link.Span, fallback: List<&2,Link.Span>, out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match value:
    case W.ObjectValue{_ <> _}:
      measured(value,repo,parent,out)
    case _: fallback
