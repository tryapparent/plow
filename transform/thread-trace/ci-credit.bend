import Base
import ../runtime/json.bend as W
import ../thread-command-links.bend as Link
import ../critical-path/main.bend as Path

def poll_index(rows: List<&2,Link.Span>, +out: Map<&2,String>) -> Map<&2,String>:
  match rows:
    case []: out
    case Link.Span{_,_,_,"transform",id,_,_,_,_,_,_,+key,_,"ci_wait"} <> rest:
      poll_index(rest,Bool.pick(Map<&2,String>,W.named(key),Map.set(&2,String,out,id,String.append("ci:",key)),out))
    case _ <> rest: poll_index(rest,out)

def children(rows: List<&2,Link.Span>, +attempt: String, +wait: String, +lo: Nat, +hi: Nat, +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match rows:
    case []: out
    case Link.Span{+id,+parent,name,"github_history",evidence,status,a,b,url,tool,input,fp,classification,activity} <> rest:
      +prefix = String.append(attempt,"/")
      +job = String.starts_with(id,String.append(prefix,"job/"))
      +queue = Bool.or(String.eq(id,String.append("queue:",attempt)),String.starts_with(id,String.append("queue:",prefix)))
      +start = Nat.max(a,lo)
      +end = Nat.min(b,hi)
      +belongs = Bool.and(Bool.or(job,queue),Nat.is_lt(start,end))
      +nested = Bool.and(String.starts_with(parent,prefix),Bool.not(String.eq(id,String.append("queue:",attempt))))
      +child : Link.Span = Link.Span{id,Bool.pick(String,nested,parent,wait),name,"github_history",evidence,status,start,end,url,tool,input,fp,classification,activity}
      children(rest,attempt,wait,lo,hi,Bool.pick(List<&2,Link.Span>,belongs,child <> out,out))
    case _ <> rest: children(rest,attempt,wait,lo,hi,out)

def credit(+row: Path.Interval, +attempt: String, spans: List<&2,Link.Span>, operations: Map<&2,String>) -> List<&2,Path.Interval>:
  match row attempt:
    case _ "": [row]
    case Path.Interval{"ci_wait",+lo,+hi,+id,_,_,_} _:
      +root : Link.Span = Link.Span{id,"","GitHub Actions wait","transform","","",lo,hi,"","","","","","ci_wait"}
      Path.intervals_with_operations(root <> children(spans,attempt,id,lo,hi,[]),operations)
    case _ _: [row]

def poll_attempt(found: Map<&2,String> & String) -> String:
  match found:
    case (_,attempt): attempt

def coalesce(rows: List<&2,Path.Interval>, +out: List<&2,Path.Interval>) -> List<&2,Path.Interval>:
  match rows:
    case []: out
    case Path.Interval{classification,start,end,span,operation,False{},label} <> rest:
      coalesce(rest,Path.append_interval(classification,span,operation,label,start,end,out))
    case row <> rest: coalesce(rest,row <> out)

# Walk the published intervals backwards so the accumulator is in clock order.
def replace(rows: List<&2,Path.Interval>, +polls: Map<&2,String>, +spans: List<&2,Link.Span>,
    +operations: Map<&2,String>, +out: List<&2,Path.Interval>) -> List<&2,Path.Interval>:
  match rows:
    case []: out
    case Path.Interval{"ci_wait",+lo,+hi,+id,operation,estimated,label} <> rest:
      +attempt = poll_attempt(Map.get(String,"",polls,id))
      +parts = credit(Path.Interval{"ci_wait",lo,hi,id,operation,estimated,label},attempt,spans,operations)
      replace(rest,polls,spans,operations,coalesce(List.reverse(&2,Path.Interval,parts),out))
    case row <> rest: replace(rest,polls,spans,operations,coalesce([row],out))
