import Base
import ./classify.bend as C
import ./json.bend as W
import ./pair.bend as Pair
import ../thread-command-links.bend as Link
import ../thread-trace.bend as Trace

type ReadTotal is Data:
  ReadTotal{run: String, path: String, count: Nat, from: Nat, to: Nat}

def literal(text: String, +allowed: String) -> Bool:
  match text:
    case SNil{}: True{}
    case SCon{c,tail}: Bool.and(String.contains(allowed,String.from_list([c])),literal(tail,allowed))

def unquote(+text: String) -> String:
  +single = Bool.and(String.starts_with(text,"'"),String.ends_with(text,"'"))
  +double = Bool.and(String.starts_with(text,"\""),String.ends_with(text,"\""))
  Bool.pick(String,Bool.or(single,double),String.take(String.drop(text,1n),Nat.sub(String.length(text),2n)),text)

def path(+word: String) -> String:
  +value = unquote(word)
  +valid = Bool.and(Nat.is_le(String.length(value),512n),literal(value,"0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ._/-"))
  Bool.pick(String,Bool.and(valid,Bool.not(String.starts_with(value,"-"))),value,"")

def numeric(+word: String) -> Bool:
  +value = unquote(word)
  Bool.and(W.named(value),literal(value,"0123456789"))

def numeric_bounds(bounds: List<&2,String>) -> Bool:
  match bounds:
    case [first]: numeric(first)
    case [first,last]: Bool.and(numeric(first),numeric(last))
    case _: False{}

def line_selector(word: String) -> Bool:
  +value = unquote(word)
  +bounds = String.split(String.take(value,Nat.sub(String.length(value),1n)),',')
  Bool.and(String.ends_with(value,"p"),numeric_bounds(bounds))

def words(args: List<&2,String>) -> String:
  match args:
    case ["cat",file]: path(file)
    case ["cat","--",file]: path(file)
    case ["head",file]: path(file)
    case ["tail",file]: path(file)
    case ["head","-n",count,file]: Bool.pick(String,numeric(count),path(file),"")
    case ["tail","-n",count,file]: Bool.pick(String,numeric(count),path(file),"")
    case ["sed","-n",selector,file]: Bool.pick(String,line_selector(selector),path(file),"")
    case ["nl","-ba",file,"|","sed","-n",selector]: Bool.pick(String,line_selector(selector),path(file),"")
    case _: ""

def read_path(tool: String, +preview: String) -> String:
  +leaf = C.tool_leaf(tool)
  +input = Bool.pick(String,String.eq(leaf,"exec"),String.drop(preview,14n),preview)
  +single = Link.shell(leaf,preview)
  words(String.split(Link.command(Bool.pick(String,single,input,"")),' '))

def bump(prior: ReadTotal, +from: Nat, +to: Nat) -> ReadTotal:
  match prior:
    case ReadTotal{run,path,count,+last_from,+last_to}:
      +later = Bool.or(Nat.is_gt(from,last_from),Bool.and(Nat.is_eq(from,last_from),Nat.is_gt(to,last_to)))
      ReadTotal{run,path,Nat.add(count,1n),Bool.pick(Nat,later,from,last_from),Bool.pick(Nat,later,to,last_to)}

def update(found: Map<&2,ReadTotal> & ReadTotal, key: String, from: Nat, to: Nat) -> Map<&2,ReadTotal>:
  match found:
    case (next,prior): Map.set(&2,ReadTotal,next,key,bump(prior,from,to))

def add(totals: Map<&2,ReadTotal>, +run: String, +file: String, from: Nat, to: Nat) -> Map<&2,ReadTotal>:
  +key = W.key(run,file)
  update(Map.get(ReadTotal,ReadTotal{run,file,0n,0n,0n},totals,key),key,from,to)

def scan(spans: List<&2,Link.Span>, +totals: Map<&2,ReadTotal>) -> Map<&2,ReadTotal>:
  match spans:
    case []: totals
    case Link.Span{_,+run,_,"codex_history",_,_,from,to,_,tool,input,_,_,"command_execution"} <> rest:
      +file = read_path(tool,input)
      +eligible = Bool.and(String.starts_with(run,"run:"),W.named(file))
      scan(rest,Bool.pick(Map<&2,ReadTotal>,eligible,add(totals,run,file,from,to),totals))
    case _ <> rest: scan(rest,totals)

def repeated(totals: List<&2,ReadTotal>) -> List<&2,ReadTotal>:
  match totals:
    case []: []
    case ReadTotal{_,_,1n,_,_} <> rest: repeated(rest)
    case total <> rest: total <> repeated(rest)

def rank(spans: List<&2,Link.Span>) -> List<&2,ReadTotal>:
  repeated(Map.values(&2,ReadTotal,scan(spans,Map.new(&2,ReadTotal))))

type ThreadReads is Data:
  ThreadReads{threadKey: String, repository: String, reads: List<&2,ReadTotal>}

type CIRepository is Data:
  CIRepository{seen: Pair.TextClaim, failed: Bool}

def attempt_repository(parts: List<&2,String>) -> String:
  match parts:
    case ["https:","","github.com",+owner,+repo,"actions","runs",run,"attempts",attempt]:
      Bool.pick(String,Bool.and(Bool.and(W.named(owner),W.named(repo)),Bool.and(numeric(run),numeric(attempt))),
        String.concat([owner,"/",repo]),"")
    case _: ""

def note_attempt(+repo: String, status: String, state: CIRepository) -> CIRepository:
  match state:
    case CIRepository{known,failed}:
      CIRepository{Pair.text_claim(known,repo),Bool.or(failed,Bool.and(W.named(repo),String.eq(status,"failure")))}

def ci_repository(spans: List<&2,Link.Span>, +state: CIRepository) -> String:
  match spans state:
    case [] CIRepository{claim,failed}: Bool.pick(String,failed,Pair.text_value(claim),"")
    case Link.Span{_,_,_,"github_history",_,status,_,_,url,_,_,_,_,"ci_execution"} <> rest _:
      ci_repository(rest,note_attempt(attempt_repository(String.split(url,'/')),status,state))
    case _ <> rest _: ci_repository(rest,state)

def attach_reads(thread: String, reads: List<&2,ReadTotal>, repository: String, tail: List<&2,ThreadReads>) -> List<&2,ThreadReads>:
  match reads:
    case []: tail
    case _: ThreadReads{thread,repository,reads} <> tail

def attach(thread: String, +spans: List<&2,Link.Span>, tail: List<&2,ThreadReads>) -> List<&2,ThreadReads>:
  attach_reads(thread,rank(spans),ci_repository(spans,CIRepository{Pair.Absent{},False{}}),tail)

def threads(items: List<&2,Trace.PublishedThread>) -> List<&2,ThreadReads>:
  match items:
    case []: []
    case Trace.PublishedThread{thread,spans,_,_,_} <> rest: attach(thread,spans,threads(rest))

def publication(value: Trace.Publication) -> List<&2,ThreadReads>:
  match value:
    case Trace.Publication{_,_,_,_,_,_,items}: threads(items)
