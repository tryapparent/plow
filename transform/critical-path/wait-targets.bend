import Base
import ../activity-spans.bend as S
import ../runtime/pair.bend as P
import ../runtime/json.bend as W
import ../thread-command-links.bend as Link
import ./wait-ci.bend as CI
import ./wait-command.bend as Command

type WaitProgress is Data:
  WaitProgress{url: String, at: Nat}

type WaitPoll is Data:
  WaitPoll{span: Link.Span, phase: String}

type WaitGroup is Data:
  WaitGroup{target: Command.WaitTarget, parent: String, start: Nat, end: Nat, polls: List<&2,WaitPoll>}

type WaitProjection is Data:
  WaitProjection{trace: List<&2,Link.Span>, path: List<&2,Link.Span>}

type WaitProducer is Data:
  WaitProducer{count: Nat, first: Maybe<&2,Command.WaitFact>}

type WaitGrouping is Data:
  WaitGrouping{groups: Map<&2,WaitGroup>, trace: List<&2,Link.Span>}

type WaitIndex is Data:
  WaitIndex{handles: Map<&2,List<&2,Command.WaitFact>>, byCall: Map<&2,Command.WaitFact>}

def empty_fact() -> Command.WaitFact:
  Command.WaitFact{"",0n,0n,"","","",Command.LaunchPreview{"",""}}

def by_id(rows: List<&2,Command.WaitFact>, +out: Map<&2,Command.WaitFact>) -> Map<&2,Command.WaitFact>:
  match rows:
    case []: out
    case +row <> rest:
      match row:
        case Command.WaitFact{id,_,_,_,_,_,_}: by_id(rest,Map.set(&2,Command.WaitFact,out,id,row))

def get_fact(found: Map<&2,Command.WaitFact> & Command.WaitFact) -> Command.WaitFact:
  match found:
    case (_,fact): fact

def insert_handle(found: Map<&2,List<&2,Command.WaitFact>> & List<&2,Command.WaitFact>, key: String, fact: Command.WaitFact) -> Map<&2,List<&2,Command.WaitFact>>:
  match found:
    case (table,prior): Map.set(&2,List<&2,Command.WaitFact>,table,key,fact <> prior)

def producer_result(value: WaitProducer) -> Maybe<&2,Command.WaitFact>:
  match value:
    case WaitProducer{1n,first}: first
    case _: None{}

def producers_before(rows: List<&2,Command.WaitFact>, +at: Nat, +lo: Nat, state: WaitProducer) -> WaitProducer:
  match rows state:
    case [] _: state
    case Command.WaitFact{id,+start,+end,request,result,phase,preview} <> rest WaitProducer{+count,first}:
      +eligible = Bool.and(Nat.is_le(lo,start),Nat.is_le(end,at))
      producers_before(rest,at,lo,WaitProducer{Nat.add(count,Bool.pick(Nat,eligible,1n,0n)),
        Bool.pick(Maybe<&2,Command.WaitFact>,eligible,Some{Command.WaitFact{id,start,end,request,result,phase,preview}},first)})

def before(found: Map<&2,List<&2,Command.WaitFact>> & List<&2,Command.WaitFact>, at: Nat, lo: Nat) -> WaitProducer:
  match found:
    case (_,rows): producers_before(rows,at,lo,WaitProducer{0n,None{}})

def insert_group(found: Map<&2,WaitGroup> & WaitGroup, key: String, poll: WaitPoll, a: Nat, b: Nat) -> Map<&2,WaitGroup>:
  match found:
    case (table,WaitGroup{target,parent,start,end,polls}):
      Map.set(&2,WaitGroup,table,key,WaitGroup{target,parent,Nat.min(start,a),Nat.max(end,b),poll <> polls})

def unknown_poll(span: Link.Span, name: String, state: WaitGrouping) -> WaitGrouping:
  match span state:
    case Link.Span{id,parent,_,source,evidence,status,a,b,url,tool,input,fp,classification,activity} WaitGrouping{groups,trace}:
      WaitGrouping{groups,Link.Span{id,parent,name,source,evidence,status,a,b,url,tool,input,fp,classification,activity} <> trace}

def collect_poll(+span: Link.Span, +fact: Command.WaitFact, resolved: Maybe<&2,Command.WaitTarget>, missing: String, state: WaitGrouping) -> WaitGrouping:
  match span fact resolved state:
    case Link.Span{id,+parent,_,source,evidence,status,+a,+b,url,tool,input,fp,classification,activity} Command.WaitFact{_,_,_,_,_,phase,_}
         Some{Command.WaitTarget{+target,title,repo,head,+poll,preview,+observer}} WaitGrouping{groups,trace}:
      +key = W.key(parent,target)
      +inserted = insert_group(Map.get(WaitGroup,WaitGroup{Command.WaitTarget{target,title,repo,head,poll,preview,observer},parent,a,b,[]},groups,key),key,
        WaitPoll{Link.Span{id,parent,poll,source,evidence,status,a,b,W.prefer(CI.url(observer),url),tool,input,fp,classification,activity},phase},a,b)
      WaitGrouping{inserted,trace}
    case _ _ _ _: unknown_poll(span,missing,state)

def retain(span: Link.Span, state: WaitGrouping) -> WaitGrouping:
  match state:
    case WaitGrouping{groups,trace}: WaitGrouping{groups,span <> trace}

def observed_parts(parts: List<&2,String>, repository: String, head: String, receipt: String) -> String:
  match parts:
    case "ci-success" <> repo <> _ <> _ <> sha <> []:
      Bool.pick(String,Bool.and(String.eq(repo,repository),String.eq(head,sha)),receipt,"")
    case _: ""

def path_slice(+id: String, parent: String, +lo: Nat, +hi: Nat, +receipt: String, +activity: String, name: String, +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  Bool.pick(List<&2,Link.Span>,Nat.is_lt(lo,hi),
    Link.Span{String.concat(["credited-wait:",activity,":",id]),parent,name,"transform",id,"",lo,hi,CI.url(receipt),"","",CI.key(receipt),"",activity} <> out,out)

def handles(rows: List<&2,Command.WaitFact>, +out: Map<&2,List<&2,Command.WaitFact>>) -> Map<&2,List<&2,Command.WaitFact>>:
  match rows:
    case []: out
    case +row <> rest:
      match row:
        case Command.WaitFact{_,_,_,+request,+result,_,_}:
          +launch = Command.launch(request)
          +poll = Bool.or(String.starts_with(request,"process|"),String.starts_with(request,"processes|"))
          +cell = Bool.and(String.starts_with(result,"cell|"),Bool.or(String.eq(request,"cell-launch"),Bool.or(launch,poll)))
          +producer = Bool.or(cell,Bool.and(String.starts_with(result,"process|"),launch))
          handles(rest,Bool.pick(Map<&2,List<&2,Command.WaitFact>>,producer,insert_handle(Map.get(List<&2,Command.WaitFact>,[],out,result),result,row),out))

def target(found: Maybe<&2,Command.WaitFact>) -> Maybe<&2,Command.WaitTarget>:
  match found:
    case Some{Command.WaitFact{id,_,_,+request,_,_,preview}}: Some{Command.target_parts(String.split(request,'|'),id,preview,request)}
    case None{}: None{}

def process_target(request: String, index: Map<&2,List<&2,Command.WaitFact>>, at: Nat, lo: Nat) -> Maybe<&2,Command.WaitTarget>:
  target(producer_result(before(Map.get(List<&2,Command.WaitFact>,[],index,request),at,lo)))

def process_targets(handles: List<&2,String>, +index: Map<&2,List<&2,Command.WaitFact>>, +at: Nat, +lo: Nat) -> List<&2,Maybe<&2,Command.WaitTarget>>:
  match handles:
    case []: []
    case handle <> rest:
      process_target(String.append("process|",handle),index,at,lo) <> process_targets(rest,index,at,lo)

def batch_target(handles: List<&2,String>, request: String, index: Map<&2,List<&2,Command.WaitFact>>, at: Nat, lo: Nat) -> Maybe<&2,Command.WaitTarget>:
  +targets = process_targets(handles,index,at,lo)
  Some{Command.batch_group(targets,request)}

def requested(parts: List<&2,String>, request: String, index: Map<&2,List<&2,Command.WaitFact>>, at: Nat, lo: Nat) -> Maybe<&2,Command.WaitTarget>:
  match parts:
    case "processes" <> handles: batch_target(handles,request,index,at,lo)
    case _: process_target(request,index,at,lo)

def process_for(found: Maybe<&2,Command.WaitFact>, index: Map<&2,List<&2,Command.WaitFact>>, lo: Nat) -> Maybe<&2,Command.WaitTarget>:
  match found:
    case Some{Command.WaitFact{id,start,_,+request,_,_,preview}}:
      Bool.pick(Maybe<&2,Command.WaitTarget>,Command.launch(request),
        Some{Command.target_parts(String.split(request,'|'),id,preview,request)},requested(String.split(request,'|'),request,index,start,lo))
    case None{}: None{}

def unresolved_cell(value: WaitProducer, has_request: Bool) -> String:
  match value has_request:
    case _ False{}: "Wait · cell handle missing"
    case WaitProducer{0n,_} True{}: "Wait · cell launch missing"
    case WaitProducer{1n,_} True{}: "Wait · process link unresolved"
    case _ True{}: "Wait · cell launch ambiguous"

def group_known(span: Link.Span, fact: Command.WaitFact, +producer: WaitProducer, has_request: Bool,
    index: Map<&2,List<&2,Command.WaitFact>>, lo: Nat, process: Bool, is_wait: Bool, state: WaitGrouping) -> WaitGrouping:
  match process is_wait:
    case True{} _: collect_poll(span,fact,target(producer_result(producer)),"Process poll · launch unresolved",state)
    case False{} True{}:
      +missing = unresolved_cell(producer,has_request)
      collect_poll(span,fact,process_for(producer_result(producer),index,lo),missing,state)
    case _ _: retain(span,state)

def observed_phase(+value: String, repository: String, head: String) -> String:
  observed_parts(String.split(value,'|'),repository,head,value)

def progress(polls: List<&2,WaitPoll>, +repo: String, +head: String, +url: P.TextClaim, +at: Nat) -> WaitProgress:
  match polls:
    case []: WaitProgress{P.text_value(url),at}
    case WaitPoll{Link.Span{_,_,_,_,_,_,_,+end,_,_,_,_,_,_},phase} <> rest:
      +candidate = observed_phase(phase,repo,head)
      +earliest = Bool.pick(Nat,W.named(candidate),Bool.pick(Nat,Nat.is_eq(at,0n),end,Nat.min(at,end)),at)
      progress(rest,repo,head,P.text_claim(url,candidate),earliest)

def emit_polls(polls: List<&2,WaitPoll>, +group: String, +parent: String, +ci: WaitProgress, +out: WaitProjection) -> WaitProjection:
  match polls ci out:
    case [] _ _: out
    case WaitPoll{Link.Span{+id,_,+name,source,evidence,status,+a,+b,source_url,tool,input,fp,classification,activity},_} <> rest
         WaitProgress{+url,+at} WaitProjection{trace,path}:
      +confirmed = W.named(url)
      +split = Bool.pick(Nat,confirmed,Nat.max(a,Nat.min(at,b)),a)
      +phase_parent = Bool.pick(String,Nat.is_le(b,at),CI.phase_id(group,"main-ci"),
        Bool.pick(String,Nat.is_le(at,a),CI.phase_id(group,"rollout"),group))
      +visible_parent = Bool.pick(String,confirmed,phase_parent,group)
      +row : Link.Span = Link.Span{id,visible_parent,name,source,evidence,status,a,b,source_url,tool,input,fp,classification,activity}
      +after = Bool.pick(String,confirmed,"Rollout and Viewer verification",name)
      +next = path_slice(id,parent,a,split,url,"ci_wait","GitHub Actions wait",path_slice(id,parent,split,b,"","process_wait",after,path))
      emit_polls(rest,group,parent,WaitProgress{url,at},WaitProjection{row <> trace,next})

def emit_group(+id: String, +parent: String, title: String, target: String, preview: String, +observer: String, +lo: Nat, +hi: Nat,
    polls: List<&2,WaitPoll>, +ci: WaitProgress, out: WaitProjection) -> WaitProjection:
  match ci out:
    case WaitProgress{+url,at} WaitProjection{+trace,path}:
      +group : Link.Span = Link.Span{id,parent,title,"transform",target,"",lo,hi,CI.url(W.prefer(observer,url)),"",preview,CI.key(observer),"","wait_group"}
      +phases = Bool.pick(List<&2,Link.Span>,W.named(url),
        CI.phase_span(id,"rollout","Dashboard rollout and Viewer verification",at,hi,"",
          CI.phase_span(id,"main-ci","Main CI",lo,at,url,trace)),trace)
      emit_polls(polls,id,parent,ci,WaitProjection{group <> phases,path})

def group_request(parts: List<&2,String>, +request: String, span: Link.Span, fact: Command.WaitFact,
    +index: Map<&2,List<&2,Command.WaitFact>>, +at: Nat, +lo: Nat, is_wait: Bool, state: WaitGrouping) -> WaitGrouping:
  match parts:
    case "processes" <> handles:
      collect_poll(span,fact,batch_target(handles,request,index,at,lo),"Parallel process wait",state)
    case _:
      group_known(span,fact,before(Map.get(List<&2,Command.WaitFact>,[],index,request),at,lo),W.named(request),index,lo,
        String.starts_with(request,"process|"),is_wait,state)

def group_fact(span: Link.Span, +fact: Command.WaitFact, +index: Map<&2,List<&2,Command.WaitFact>>, at: Nat, +lo: Nat,
    is_wait: Bool, state: WaitGrouping) -> WaitGrouping:
  match fact:
    case Command.WaitFact{_,_,_,+request,_,_,_}:
      group_request(String.split(request,'|'),request,span,fact,index,at,lo,is_wait,state)

def emit_groups(groups: List<&2,WaitGroup>, +out: WaitProjection) -> WaitProjection:
  match groups out:
    case [] _: out
    case WaitGroup{Command.WaitTarget{+target,title,repo,head,_,preview,+observer},+parent,a,b,+polls} <> rest WaitProjection{trace,path}:
      +id = String.append("wait-group:",W.key(parent,target))
      +phase = Bool.pick(WaitProgress,W.named(observer),WaitProgress{"",0n},progress(polls,repo,head,P.Absent{},0n))
      emit_groups(rest,emit_group(id,parent,title,target,preview,observer,a,b,polls,phase,WaitProjection{trace,path}))

def index(+calls: List<&2,P.Call>) -> WaitIndex:
  +all = Command.facts(calls,[])
  WaitIndex{handles(all,Map.new(&2,List<&2,Command.WaitFact>)),by_id(all,Map.new(&2,Command.WaitFact))}

def grouped(value: WaitGrouping) -> WaitProjection:
  match value:
    case WaitGrouping{groups,trace}: emit_groups(Map.values(&2,WaitGroup,groups),WaitProjection{List.reverse(&2,Link.Span,trace),[]})

def run_starts(rows: List<&2,Link.Span>, +out: Map<&2,Nat>) -> Map<&2,Nat>:
  match rows:
    case []: out
    case Link.Span{id,_,"Agent run","t3_history",_,_,start,_,_,_,_,_,_,_} <> rest:
      run_starts(rest,Map.set(&2,Nat,out,id,start))
    case _ <> rest: run_starts(rest,out)

def run_start(found: Map<&2,Nat> & Nat) -> Nat:
  match found:
    case (_,start): start

def group_one(+span: Link.Span, index: Map<&2,List<&2,Command.WaitFact>>, by_call: Map<&2,Command.WaitFact>, runs: Map<&2,Nat>, state: WaitGrouping) -> WaitGrouping:
  match span:
    case Link.Span{id,parent,_,_,_,_,a,_,_,+tool,_,_,_,_}:
      group_fact(span,get_fact(Map.get(Command.WaitFact,empty_fact(),by_call,id)),index,a,run_start(Map.get(Nat,0n,runs,parent)),
        Bool.or(String.eq(tool,"wait"),String.eq(tool,"functions.wait")),state)

def group_spans(spans: List<&2,Link.Span>, +index: Map<&2,List<&2,Command.WaitFact>>, +by_call: Map<&2,Command.WaitFact>, +runs: Map<&2,Nat>, +out: WaitGrouping) -> WaitGrouping:
  match spans:
    case []: out
    case span <> rest: group_spans(rest,index,by_call,runs,group_one(span,index,by_call,runs,out))

def project(+spans: List<&2,Link.Span>, index: WaitIndex) -> WaitProjection:
  match index:
    case WaitIndex{handles,by_call}: grouped(group_spans(spans,handles,by_call,run_starts(spans,Map.new(&2,Nat)),WaitGrouping{Map.new(&2,WaitGroup),[]}))
