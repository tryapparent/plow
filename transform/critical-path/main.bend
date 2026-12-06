import Base
import ../activity-spans.bend as S
import ../thread-command-links.bend as Link
import ../thread-trace/investigation.bend as I

type Interval is Data:
  Interval{classification: String, start: Nat, end: Nat, spanId: String, operation: String, estimated: Bool, investigation: String}

type Child is Data:
  Child{id: String, classification: String, start: Nat, end: Nat, spanId: String, operation: String, investigation: String}

type Index is Data:
  Index{children: Map<&2,List<&2,Child>>, lo: Nat, hi: Nat}

def insert(found: Map<&2,List<&2,Child>> & List<&2,Child>, parent: String, child: Child) -> Map<&2,List<&2,Child>>:
  match found:
    case (index,children): Map.set(&2,List<&2,Child>,index,parent,child <> children)

def add_child(found: Set & Bool, +raw_parent: String, child: Child, out: Index) -> Set & Index:
  match found out:
    case Tuple{ids,known} Index{table,lo,hi}:
      +parent = Bool.pick(String,known,raw_parent,"")
      (ids,Index{insert(Map.get(List<&2,Child>,[],table,parent),parent,child),lo,hi})

def append_operation(found: Map<&2,String> & String, +parent: String, child: Child, source: String, name: String, state: Set & Index) -> Map<&2,String> & (Set & Index):
  match found child state:
    case Tuple{operations,+label} Child{id,+classification,+a,+b,span,+credited_name,_} Tuple{ids,Index{table,lo,hi}}:
      +operation = Bool.pick(String,String.is_empty(credited_name),Bool.pick(String,I.compound(label),label,""),credited_name)
      +named : Child = Child{id,classification,a,b,span,operation,I.label(source,classification,name,label,credited_name)}
      (operations,add_child(Set.has(ids,parent),parent,named,Index{table,Nat.min(lo,a),Nat.max(hi,b)}))

def index(spans: List<&2,Link.Span>, state: Map<&2,String> & (Set & Index)) -> Index:
  match spans state:
    case [] Tuple{_,Tuple{_,out}}: out
    case Link.Span{+id,raw_parent,+name,source,evidence,_,a,b,_,_,_,_,_,label} <> rest Tuple{operations,progress}:
      +credited = String.starts_with(id,"credited-wait:")
      +span = Bool.pick(String,credited,evidence,id)
      +child : Child = Child{id,label,a,b,span,Bool.pick(String,credited,name,""),""}
      index(rest,append_operation(Map.get(String,"",operations,id),raw_parent,child,source,name,progress))

def identify(spans: List<&2,Link.Span>, +ids: Set) -> Set:
  match spans:
    case []: ids
    case Link.Span{id,_,_,_,_,_,_,_,_,_,_,_,_,_} <> rest: identify(rest,Set.add(ids,id))

def clip(children: List<&2,Child>, +lo: Nat, +hi: Nat, +out: List<&2,Child>) -> List<&2,Child>:
  match children:
    case []: out
    case Child{id,label,start,end,span,operation,investigation} <> rest:
      +a = Nat.max(lo,start)
      +b = Nat.min(hi,end)
      clip(rest,lo,hi,Bool.pick(List<&2,Child>,Nat.is_lt(a,b),Child{id,label,a,b,span,operation,investigation} <> out,out))

def later(a: Child, b: Child) -> Bool:
  match a b:
    case Child{x,_,+s,+e,_,_,_} Child{y,_,+t,+f,_,_,_}:
      Bool.pick(Bool,Nat.is_eq(e,f),
        Bool.pick(Bool,Nat.is_eq(s,t),String.is_lt(x,y),Nat.is_lt(s,t)),Nat.is_gt(e,f))

def append_interval(+label: String, +span: String, +operation: String, +investigation: String, +a: Nat, +b: Nat, +out: List<&2,Interval>) -> List<&2,Interval>:
  match out:
    case Interval{+next,+start,+end,+next_span,+next_operation,_,+next_investigation} <> rest:
      Bool.pick(List<&2,Interval>,Bool.and(Bool.and(String.eq(operation,next_operation),String.eq(investigation,next_investigation)),Bool.and(String.eq(span,next_span),Bool.and(String.eq(label,next),Nat.is_eq(b,start)))),
        Interval{label,a,end,span,operation,False{},investigation} <> rest,Interval{label,a,b,span,operation,False{},investigation} <> out)
    case []: [Interval{label,a,b,span,operation,False{},investigation}]

def section(+label: String, +span: String, +operation: String, +investigation: String, +a: Nat, +b: Nat, +out: List<&2,Interval>) -> List<&2,Interval>:
  Bool.pick(List<&2,Interval>,Nat.is_lt(a,b),append_interval(label,span,operation,investigation,a,b,out),out)

type Frame is Data:
  Frame{children: List<&2,Child>, classification: String, start: Nat, cursor: Nat, spanId: String, operation: String, investigation: String}

def frame(found: Map<&2,List<&2,Child>> & List<&2,Child>, label: String, span: String, operation: String, investigation: String, +lo: Nat, +hi: Nat) -> Map<&2,List<&2,Child>> & Frame:
  match found:
    case (table,children):
      (table,Frame{S.sort(~Child,~later,clip(children,lo,hi,[])),label,lo,hi,span,operation,investigation})

type Walk is Data:
  Walk{index: Map<&2,List<&2,Child>>, pending: List<&2,Frame>, output: List<&2,Interval>}

def push(found: Map<&2,List<&2,Child>> & Frame, pending: List<&2,Frame>, out: List<&2,Interval>) -> Walk:
  match found:
    case (table,next): Walk{table,next <> pending,out}

def next_step(eligible: Bool, child: Child, +parent: Frame, +rest: List<&2,Frame>,
    state: Map<&2,List<&2,Child>> & List<&2,Interval>) -> Walk:
  match eligible child parent state:
    case True{} Child{id,+classification,+a,end,span,operation,investigation} Frame{children,+label,lo,+hi,+parent_span,+parent_operation,+parent_investigation} Tuple{table,out}:
      +b = Nat.min(end,hi)
      +named = Bool.pick(String,String.is_empty(classification),"unlabeled",classification)
      push(frame(Map.get(List<&2,Child>,[],table,id),named,span,operation,investigation,a,b),Frame{children,label,lo,a,parent_span,parent_operation,parent_investigation} <> rest,section(label,parent_span,parent_operation,parent_investigation,b,hi,out))
    case _ _ _ Tuple{table,out}: Walk{table,parent <> rest,out}

def walk(fuel: Nat, state: Walk) -> List<&2,Interval>:
  match fuel state:
    case 0n Walk{_,_,out}: out
    case 1n+_ Walk{_,[],out}: out
    case 1n+remaining Walk{table,Frame{[],label,lo,hi,span,operation,investigation} <> rest,out}: walk(remaining,Walk{table,rest,section(label,span,operation,investigation,lo,hi,out)})
    case 1n+remaining Walk{table,Frame{Child{id,classification,+a,b,span,operation,investigation} <> children,label,lo,+hi,parent_span,parent_operation,parent_investigation} <> rest,out}:
      walk(remaining,next_step(Nat.is_lt(a,hi),Child{id,classification,a,b,span,operation,investigation},Frame{children,label,lo,hi,parent_span,parent_operation,parent_investigation},rest,(table,out)))

def indexed_intervals(value: Index, count: Nat) -> List<&2,Interval>:
  match value:
    case Index{children,lo,hi}: walk(Nat.add(Nat.mul(2n,count),1n),push(frame(Map.get(List<&2,Child>,[],children,""),"unlabeled","","","",lo,hi),[],[]))

def intervals_with_operations(+spans: List<&2,Link.Span>, operations: Map<&2,String>) -> List<&2,Interval>:
  match spans:
    case []: []
    case Link.Span{_,_,_,_,_,_,start,_,_,_,_,_,_,_} <> _:
      indexed_intervals(index(spans,(operations,(identify(spans,Set.new()),Index{Map.new(&2,List<&2,Child>),start,0n}))),S.count(~Link.Span,spans,0n))

def intervals(spans: List<&2,Link.Span>) -> List<&2,Interval>:
  intervals_with_operations(spans,Map.new(&2,String))

def eligible_spans(spans: List<&2,Link.Span>, +credit_running: Bool, +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match spans:
    case []: List.reverse(&2,Link.Span,out)
    case +span <> rest:
      match span:
        case Link.Span{id,+parent,_,source,_,_,_,_,_,_,_,_,_,activity}:
          +operation = String.starts_with(id,"operation:")
          +local = Bool.or(String.eq(source,"t3_history"),String.eq(source,"transform"))
          +ci_estimate = Bool.and(String.eq(source,"transform"),String.starts_with(parent,"ci:"))
          +running_excluded = Bool.and(String.eq(activity,"running"),Bool.not(credit_running))
          +display_only = Bool.or(running_excluded,Bool.or(String.eq(activity,"wait_group"),Bool.or(String.starts_with(parent,"wait-group:"),String.starts_with(parent,"wait-phase:"))))
          eligible_spans(rest,credit_running,Bool.pick(List<&2,Link.Span>,
            Bool.or(display_only,Bool.or(ci_estimate,Bool.and(operation,local))),out,span <> out))
