import Base
import ../activity-ci.bend as CI
import ../activity-spans.bend as S
import ../runtime/pair.bend as P
import ../runtime/json.bend as W
import ../thread-command-links.bend as Link

def association(kind: String) -> Bool:
  match kind:
    case "ci-success": True{}
    case "ci-observer": True{}
    case _: False{}

def receipt_url(parts: List<&2,String>) -> String:
  match parts:
    case kind <> repo <> run <> attempt <> _ <> []:
      Bool.pick(String,association(kind),String.concat(["https://github.com/",repo,"/actions/runs/",run,"/attempts/",attempt]),"")
    case _: ""

def receipt_key(parts: List<&2,String>) -> String:
  match parts:
    case kind <> repo <> run <> attempt <> sha <> []: Bool.pick(String,association(kind),CI.key(repo,run,attempt,sha),"")
    case _: ""

def url(receipt: String) -> String:
  receipt_url(String.split(receipt,'|'))

def key(receipt: String) -> String:
  receipt_key(String.split(receipt,'|'))

def observed_parts(parts: List<&2,String>, repository: String, head: String, receipt: String) -> String:
  match parts:
    case "ci-success" <> repo <> _ <> _ <> sha <> []:
      Bool.pick(String,Bool.and(String.eq(repo,repository),String.eq(head,sha)),receipt,"")
    case _: ""

def observed_phase(+value: String, repository: String, head: String) -> String:
  observed_parts(String.split(value,'|'),repository,head,value)

def phase_id(id: String, phase: String) -> String:
  String.concat(["wait-phase:",phase,":",id])

def phase_span(+id: String, phase: String, name: String, +lo: Nat, +hi: Nat, +receipt: String, +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  Bool.pick(List<&2,Link.Span>,Nat.is_lt(lo,hi),
    Link.Span{phase_id(id,phase),id,name,"transform","","",lo,hi,url(receipt),"","",key(receipt),"","wait_group"} <> out,out)

def record_key(row: S.Evidence) -> String:
  match row:
    case S.Evidence{_,_,_,_,run,_,_,_,_,_,_,_,_,_,repo,attempt,head,_,_,_}: CI.key(repo,run,attempt,head)

def attempt_keys(rows: List<&2,S.Evidence>, +out: Set) -> Set:
  match rows:
    case []: out
    case row <> rest: attempt_keys(rest,Set.add(out,record_key(row)))

def present(found: Set & Bool) -> Bool:
  match found:
    case (_,yes): yes

def pending(owner: CI.Link) -> Bool:
  match owner:
    case CI.Unlinked{}: True{}
    case _: False{}

def add_row(found: Map<&2,List<&2,S.Evidence>> & List<&2,S.Evidence>, key: String, row: S.Evidence) -> Map<&2,List<&2,S.Evidence>>:
  match found:
    case (table,rows): Map.set(&2,List<&2,S.Evidence>,table,key,row <> rows)

def index_rows(rows: List<&2,S.Evidence>, +attempts: Set, +owners: Map<&2,CI.Link>,
    +out: Map<&2,List<&2,S.Evidence>>) -> Map<&2,List<&2,S.Evidence>>:
  match rows:
    case []: out
    case +row <> rest:
      +key = record_key(row)
      +keep = Bool.and(present(Set.has(attempts,key)),pending(CI.evidence(row,owners)))
      index_rows(rest,attempts,owners,Bool.pick(Map<&2,List<&2,S.Evidence>>,keep,
        add_row(Map.get(List<&2,S.Evidence>,[],out,key),key,row),out))

def index(rows: List<&2,S.Evidence>, attempts: List<&2,S.Evidence>, owners: Map<&2,CI.Link>) -> Map<&2,List<&2,S.Evidence>>:
  index_rows(rows,attempt_keys(attempts,Set.new()),owners,Map.new(&2,List<&2,S.Evidence>))

type Context is Data:
  Context{parent: String, key: String, rows: List<&2,S.Evidence>}

def add_context(found: Map<&2,List<&2,S.Evidence>> & List<&2,S.Evidence>, +key: String,
    parent: P.TextClaim, +out: List<&2,Context>) -> List<&2,Context>:
  match found parent:
    case (_,[]) _: out
    case (_,rows) P.AssertedText{id}: Context{id,String.append("ci:",key),rows} <> out
    case _ _: out

type Phase is Data:
  Phase{key: String, parent: P.TextClaim}

def contexts(phases: List<&2,Phase>, +index: Map<&2,List<&2,S.Evidence>>, +out: List<&2,Context>) -> List<&2,Context>:
  match phases:
    case []: out
    case Phase{+key,parent} <> rest:
      contexts(rest,index,add_context(Map.get(List<&2,S.Evidence>,[],index,key),key,parent,out))

def bind(found: Map<&2,Phase> & Phase, key: String, parent: String) -> Map<&2,Phase>:
  match found:
    case (table,Phase{label,claim}): Map.set(&2,Phase,table,key,Phase{label,P.text_claim(claim,parent)})

def bindings(spans: List<&2,Link.Span>, index: Map<&2,List<&2,S.Evidence>>, +parents: Map<&2,Phase>) -> List<&2,Context>:
  match spans:
    case []: contexts(Map.values(&2,Phase,parents),index,[])
    case Link.Span{_,_,_,"transform",_,_,_,_,_,_,_,"",_,"wait_group"} <> rest:
      bindings(rest,index,parents)
    case Link.Span{id,_,_,"transform",_,_,_,_,_,_,_,+key,_,"wait_group"} <> rest:
      bindings(rest,index,bind(Map.get(Phase,Phase{key,P.Absent{}},parents,key),key,id))
    case _ <> rest: bindings(rest,index,parents)

def visible_attempt(spans: List<&2,Link.Span>, +key: String) -> Bool:
  match spans:
    case []: False{}
    case Link.Span{id,_,_,_,_,_,_,_,_,_,_,_,_,_} <> rest:
      Bool.or(String.eq(id,key),visible_attempt(rest,key))

def parent_spans(spans: List<&2,Link.Span>, +parent: String, +key: String, +attempt: Bool,
    +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match spans:
    case []: out
    case Link.Span{id,+old,name,source,evidence,status,a,b,url,tool,input,_,classification,activity} <> rest:
      +root = Bool.or(String.is_empty(old),Bool.and(Bool.not(attempt),String.eq(old,key)))
      parent_spans(rest,parent,key,attempt,
        Link.Span{id,Bool.pick(String,root,parent,old),name,source,evidence,status,a,b,url,tool,input,"post-merge-ci-context",classification,activity} <> out)

def ci_spans(~project: S.Evidence -> Nat -> Nat -> List<&2,Link.Span> -> List<&2,Link.Span>, rows: List<&2,S.Evidence>, +from: Nat, +to: Nat, +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match rows:
    case []: out
    case row <> rest: ci_spans(~project,rest,from,to,project(row,from,to,out))

def context_spans(~project: S.Evidence -> Nat -> Nat -> List<&2,Link.Span> -> List<&2,Link.Span>, rows: List<&2,Context>, +from: Nat, +to: Nat, out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match rows:
    case []: out
    case Context{parent,+key,items} <> rest:
      +spans = ci_spans(~project,items,from,to,[])
      context_spans(~project,rest,from,to,parent_spans(spans,parent,key,visible_attempt(spans,key),out))
