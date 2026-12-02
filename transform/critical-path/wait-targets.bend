import Base
import ../activity-spans.bend as S
import ../runtime/pair.bend as P
import ../runtime/json.bend as W
import ../thread-command-links.bend as Link

type WaitFact is Data:
  WaitFact{id: String, start: Nat, end: Nat, request: String, result: String, phase: String}

type WaitTarget is Data:
  WaitTarget{id: String, title: String, repository: String, head: String}

type WaitProgress is Data:
  WaitProgress{url: String, at: Nat}

type WaitPoll is Data:
  WaitPoll{span: Link.Span, phase: String}

type WaitGroup is Data:
  WaitGroup{target: WaitTarget, parent: String, start: Nat, end: Nat, polls: List<&2,WaitPoll>}

type WaitProjection is Data:
  WaitProjection{trace: List<&2,Link.Span>, path: List<&2,Link.Span>}

type WaitProducer is Data:
  WaitProducer{count: Nat, first: Maybe<&2,WaitFact>}

type WaitGrouping is Data:
  WaitGrouping{groups: Map<&2,WaitGroup>, trace: List<&2,Link.Span>}

type WaitIndex is Data:
  WaitIndex{handles: Map<&2,List<&2,WaitFact>>, byCall: Map<&2,WaitFact>}

def scope_parts(parts: List<&2,String>, session: String, value: String) -> String:
  match parts:
    case +kind <> handle <> []:
      +scoped = Bool.or(String.eq(kind,"cell"),String.eq(kind,"process"))
      Bool.pick(String,scoped,String.concat([kind,"|",W.key(session,handle)]),value)
    case _: value

def empty_fact() -> WaitFact:
  WaitFact{"",0n,0n,"","",""}

def by_id(rows: List<&2,WaitFact>, +out: Map<&2,WaitFact>) -> Map<&2,WaitFact>:
  match rows:
    case []: out
    case +row <> rest:
      match row:
        case WaitFact{id,_,_,_,_,_}: by_id(rest,Map.set(&2,WaitFact,out,id,row))

def get_fact(found: Map<&2,WaitFact> & WaitFact) -> WaitFact:
  match found:
    case (_,fact): fact

def insert_handle(found: Map<&2,List<&2,WaitFact>> & List<&2,WaitFact>, key: String, fact: WaitFact) -> Map<&2,List<&2,WaitFact>>:
  match found:
    case (table,prior): Map.set(&2,List<&2,WaitFact>,table,key,fact <> prior)

def producer_result(value: WaitProducer) -> Maybe<&2,WaitFact>:
  match value:
    case WaitProducer{1n,first}: first
    case _: None{}

def producers_before(rows: List<&2,WaitFact>, +at: Nat, +lo: Nat, state: WaitProducer) -> WaitProducer:
  match rows state:
    case [] _: state
    case WaitFact{id,+start,+end,request,result,phase} <> rest WaitProducer{+count,first}:
      +eligible = Bool.and(Nat.is_le(lo,start),Nat.is_le(end,at))
      producers_before(rest,at,lo,WaitProducer{Nat.add(count,Bool.pick(Nat,eligible,1n,0n)),
        Bool.pick(Maybe<&2,WaitFact>,eligible,Some{WaitFact{id,start,end,request,result,phase}},first)})

def before(found: Map<&2,List<&2,WaitFact>> & List<&2,WaitFact>, at: Nat, lo: Nat) -> Maybe<&2,WaitFact>:
  match found:
    case (_,rows): producer_result(producers_before(rows,at,lo,WaitProducer{0n,None{}}))

def target_parts(parts: List<&2,String>, id: String) -> WaitTarget:
  match parts:
    case "post-merge" <> repository <> +head <> []: WaitTarget{id,String.append("Post-merge verification · ",String.take(head,12n)),repository,head}
    case "command" <> "platform/enablement/git/transport/push.sh" <> []: WaitTarget{id,"Guarded push","",""}
    case "command" <> "dashboard/enablement/verify.sh" <> []: WaitTarget{id,"Dashboard verification","",""}
    case _: WaitTarget{id,"Waiting for process output","",""}

def insert_group(found: Map<&2,WaitGroup> & WaitGroup, key: String, poll: WaitPoll, a: Nat, b: Nat) -> Map<&2,WaitGroup>:
  match found:
    case (table,WaitGroup{target,parent,start,end,polls}):
      Map.set(&2,WaitGroup,table,key,WaitGroup{target,parent,Nat.min(start,a),Nat.max(end,b),poll <> polls})

def collect_poll(+span: Link.Span, +fact: WaitFact, resolved: Maybe<&2,WaitTarget>, state: WaitGrouping) -> WaitGrouping:
  match span fact resolved state:
    case Link.Span{id,+parent,_,source,evidence,status,+a,+b,url,tool,input,fp,classification,activity} WaitFact{_,_,_,_,_,phase}
         Some{WaitTarget{+target,title,repo,head}} WaitGrouping{groups,trace}:
      +key = W.key(parent,target)
      +inserted = insert_group(Map.get(WaitGroup,WaitGroup{WaitTarget{target,title,repo,head},parent,a,b,[]},groups,key),key,
        WaitPoll{Link.Span{id,parent,"Wait for process output",source,evidence,status,a,b,url,tool,input,fp,classification,activity},phase},a,b)
      WaitGrouping{inserted,trace}
    case Link.Span{id,parent,_,source,evidence,status,a,b,url,tool,input,fp,classification,activity} _ _ WaitGrouping{groups,trace}:
      WaitGrouping{groups,Link.Span{id,parent,"Wait · target unknown",source,evidence,status,a,b,url,tool,input,fp,classification,activity} <> trace}

def retain(span: Link.Span, state: WaitGrouping) -> WaitGrouping:
  match state:
    case WaitGrouping{groups,trace}: WaitGrouping{groups,span <> trace}

def retain_poll(+span: Link.Span, fact: WaitFact, resolved: Maybe<&2,WaitTarget>, state: WaitGrouping) -> WaitGrouping:
  match resolved:
    case None{}: retain(span,state)
    case Some{_}: collect_poll(span,fact,resolved,state)

def observed_parts(parts: List<&2,String>, repository: String, head: String) -> String:
  match parts:
    case "ci-success" <> +repo <> run <> attempt <> sha <> []:
      Bool.pick(String,Bool.and(String.eq(repo,repository),String.eq(head,sha)),
        String.concat(["https://github.com/",repo,"/actions/runs/",run,"/attempts/",attempt]),"")
    case _: ""

def path_slice(+id: String, parent: String, +lo: Nat, +hi: Nat, url: String, +activity: String, +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  Bool.pick(List<&2,Link.Span>,Nat.is_lt(lo,hi),
    Link.Span{String.concat(["credited-wait:",activity,":",id]),parent,"","transform",id,"",lo,hi,url,"","","","",activity} <> out,out)

def phase_id(id: String, phase: String) -> String:
  String.concat(["wait-phase:",phase,":",id])

def phase_span(+id: String, phase: String, name: String, +lo: Nat, +hi: Nat, url: String, +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  Bool.pick(List<&2,Link.Span>,Nat.is_lt(lo,hi),
    Link.Span{phase_id(id,phase),id,name,"transform","","",lo,hi,url,"","","","","wait_group"} <> out,out)

def scope(session: String, +value: String) -> String:
  scope_parts(String.split(value,'|'),session,value)

def handles(rows: List<&2,WaitFact>, +out: Map<&2,List<&2,WaitFact>>) -> Map<&2,List<&2,WaitFact>>:
  match rows:
    case []: out
    case +row <> rest:
      match row:
        case WaitFact{_,_,_,+request,+result,_}:
          +producer = Bool.or(Bool.and(String.starts_with(result,"cell|"),String.starts_with(request,"process|")),
            Bool.and(String.starts_with(result,"process|"),Bool.or(Bool.or(String.eq(request,"command"),String.starts_with(request,"command|")),String.starts_with(request,"post-merge|"))))
          handles(rest,Bool.pick(Map<&2,List<&2,WaitFact>>,producer,insert_handle(Map.get(List<&2,WaitFact>,[],out,result),result,row),out))

def target(found: Maybe<&2,WaitFact>) -> Maybe<&2,WaitTarget>:
  match found:
    case Some{WaitFact{id,_,_,request,_,_}}: Some{target_parts(String.split(request,'|'),id)}
    case None{}: None{}

def process_for(found: Maybe<&2,WaitFact>, index: Map<&2,List<&2,WaitFact>>, lo: Nat) -> Maybe<&2,WaitTarget>:
  match found:
    case Some{WaitFact{_,start,_,request,_,_}}: target(before(Map.get(List<&2,WaitFact>,[],index,request),start,lo))
    case None{}: None{}

def group_known(span: Link.Span, fact: WaitFact, producer: Maybe<&2,WaitFact>,
    index: Map<&2,List<&2,WaitFact>>, lo: Nat, process: Bool, is_wait: Bool, state: WaitGrouping) -> WaitGrouping:
  match process is_wait:
    case True{} _: retain_poll(span,fact,target(producer),state)
    case False{} True{}: collect_poll(span,fact,process_for(producer,index,lo),state)
    case _ _: retain(span,state)

def observed_phase(value: String, +repository: String, +head: String) -> String:
  observed_parts(String.split(value,'|'),repository,head)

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
    case WaitPoll{Link.Span{+id,_,name,source,evidence,status,+a,+b,_,tool,input,fp,classification,activity},_} <> rest
         WaitProgress{+url,+at} WaitProjection{trace,path}:
      +confirmed = W.named(url)
      +split = Bool.pick(Nat,confirmed,Nat.max(a,Nat.min(at,b)),a)
      +phase_parent = Bool.pick(String,Nat.is_le(b,at),phase_id(group,"main-ci"),
        Bool.pick(String,Nat.is_le(at,a),phase_id(group,"rollout"),group))
      +visible_parent = Bool.pick(String,confirmed,phase_parent,group)
      +row : Link.Span = Link.Span{id,visible_parent,name,source,evidence,status,a,b,"",tool,input,fp,classification,activity}
      +next = path_slice(id,parent,a,split,url,"ci_wait",path_slice(id,parent,split,b,"","process_wait",path))
      emit_polls(rest,group,parent,WaitProgress{url,at},WaitProjection{row <> trace,next})

def emit_group(+id: String, +parent: String, title: String, target: String, +lo: Nat, +hi: Nat,
    polls: List<&2,WaitPoll>, +ci: WaitProgress, out: WaitProjection) -> WaitProjection:
  match ci out:
    case WaitProgress{+url,at} WaitProjection{+trace,path}:
      +group : Link.Span = Link.Span{id,parent,title,"transform",target,"",lo,hi,url,"","","","","wait_group"}
      +phases = Bool.pick(List<&2,Link.Span>,W.named(url),
        phase_span(id,"rollout","Dashboard rollout and Viewer verification",at,hi,"",
          phase_span(id,"main-ci","Main CI",lo,at,url,trace)),trace)
      emit_polls(polls,id,parent,ci,WaitProjection{group <> phases,path})

def facts(calls: List<&2,P.Call>, +out: List<&2,WaitFact>) -> List<&2,WaitFact>:
  match calls:
    case []: out
    case P.Call{P.Identity{_,+session,invocation},_,_,_,_,P.Known{+a},P.Known{+b},_,False{},_,_,tool,input,_,request,result,phase} <> rest:
      +declared = P.text_value(request)
      +res = P.text_value(result)
      +producer = Bool.and(String.starts_with(res,"process|"),Link.shell(P.text_value(tool),P.preview_value(input)))
      +req = W.prefer(declared,Bool.pick(String,producer,"command",""))
      +event = P.text_value(phase)
      +id = W.key(session,invocation)
      +keep = Bool.and(S.valid(a,b),Bool.or(W.named(req),Bool.or(W.named(res),W.named(event))))
      facts(rest,Bool.pick(List<&2,WaitFact>,keep,WaitFact{String.append("codex:",id),a,b,
        scope(session,req),scope(session,res),event} <> out,out))
    case _ <> rest: facts(rest,out)

def group_fact(span: Link.Span, +fact: WaitFact, +index: Map<&2,List<&2,WaitFact>>, at: Nat, +lo: Nat,
    is_wait: Bool, state: WaitGrouping) -> WaitGrouping:
  match fact:
    case WaitFact{_,_,_,+request,_,_}:
      group_known(span,fact,before(Map.get(List<&2,WaitFact>,[],index,request),at,lo),index,lo,
        String.starts_with(request,"process|"),is_wait,state)

def emit_groups(groups: List<&2,WaitGroup>, +out: WaitProjection) -> WaitProjection:
  match groups out:
    case [] _: out
    case WaitGroup{WaitTarget{+target,title,repo,head},+parent,a,b,+polls} <> rest WaitProjection{trace,path}:
      +id = String.append("wait-group:",W.key(parent,target))
      emit_groups(rest,emit_group(id,parent,title,target,a,b,polls,progress(polls,repo,head,P.Absent{},0n),WaitProjection{trace,path}))

def index(+calls: List<&2,P.Call>) -> WaitIndex:
  +all = facts(calls,[])
  WaitIndex{handles(all,Map.new(&2,List<&2,WaitFact>)),by_id(all,Map.new(&2,WaitFact))}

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

def group_one(+span: Link.Span, index: Map<&2,List<&2,WaitFact>>, by_call: Map<&2,WaitFact>, runs: Map<&2,Nat>, state: WaitGrouping) -> WaitGrouping:
  match span:
    case Link.Span{id,parent,_,_,_,_,a,_,_,+tool,_,_,_,_}:
      group_fact(span,get_fact(Map.get(WaitFact,empty_fact(),by_call,id)),index,a,run_start(Map.get(Nat,0n,runs,parent)),
        Bool.or(String.eq(tool,"wait"),String.eq(tool,"functions.wait")),state)

def group_spans(spans: List<&2,Link.Span>, +index: Map<&2,List<&2,WaitFact>>, +by_call: Map<&2,WaitFact>, +runs: Map<&2,Nat>, +out: WaitGrouping) -> WaitGrouping:
  match spans:
    case []: out
    case span <> rest: group_spans(rest,index,by_call,runs,group_one(span,index,by_call,runs,out))

def project(+spans: List<&2,Link.Span>, index: WaitIndex) -> WaitProjection:
  match index:
    case WaitIndex{handles,by_call}: grouped(group_spans(spans,handles,by_call,run_starts(spans,Map.new(&2,Nat)),WaitGrouping{Map.new(&2,WaitGroup),[]}))
