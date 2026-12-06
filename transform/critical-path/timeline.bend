import Base
import ../runtime/json.bend as W
import ./main.bend as C
import ../thread-command-links.bend as Link
import ../thread-trace.bend as Trace
import ../thread-trace/spend/run-bindings.bend as Bindings
import ../activity-spans.bend as Evidence
import ../spend/report.bend as Spend
import ../spend/attribution.bend as Attribute
import ../spend/reconcile.bend as Usage

type Segment is Data:
  Segment{startMs: Nat, endMs: Nat, classification: String, spendActivity: String}

type Block is Data:
  Block{startMs: Nat, endMs: Nat, classification: String, modelMs: Nat, segments: List<&2,Segment>}

type Weight is Data:
  Weight{label: String, duration: Nat}

type Pending is Data:
  Empty{}
  Pending{start: Nat, end: Nat, model: Nat, modelLabels: Map<&2,Weight>, otherLabels: Map<&2,Weight>,
    segments: List<&2,Segment>}

def increment(found: Map<&2,Weight> & Weight, +key: String, duration: Nat) -> Map<&2,Weight>:
  match found:
    case (table,Weight{_,prior}): Map.set(&2,Weight,table,key,Weight{key,Nat.add(prior,duration)})

def add(table: Map<&2,Weight>, +key: String, duration: Nat) -> Map<&2,Weight>:
  increment(Map.get(Weight,Weight{key,0n},table,key),key,duration)

def accumulate(is_model: Bool, +lo: Nat, +hi: Nat, classification: String, cost: String, +segment: Segment,
    start: Nat, +model: Nat, models: Map<&2,Weight>, others: Map<&2,Weight>, rows: List<&2,Segment>) -> Pending:
  match is_model:
    case True{}:
      +duration = Nat.sub(hi,lo)
      Pending{start,hi,Nat.add(model,duration),add(models,W.prefer(cost,"Unattributed"),duration),others,segment <> rows}
    case False{}:
      Pending{start,hi,model,models,add(others,classification,Nat.sub(hi,lo)),segment <> rows}

def append(+segment: Segment, pending: Pending) -> Pending:
  match segment pending:
    case Segment{+a,b,+category,cost} Empty{}:
      accumulate(String.eq(category,"model_call"),a,b,category,cost,segment,a,0n,Map.new(&2,Weight),Map.new(&2,Weight),[])
    case Segment{a,b,+category,cost} Pending{start,_,model,models,others,prior}:
      accumulate(String.eq(category,"model_call"),a,b,category,cost,segment,start,model,models,others,prior)

def heavier(+first: Weight, +second: Weight) -> Weight:
  match first second:
    case Weight{a,+x} Weight{b,+y}:
      +earlier = String.is_lt(a,b)
      Bool.pick(Weight,Bool.or(Nat.is_gt(x,y),Bool.and(Nat.is_eq(x,y),earlier)),first,second)

def dominant(weights: List<&2,Weight>, best: Weight) -> String:
  match weights best:
    case [] Weight{label,_}: label
    case weight <> tail best: dominant(tail,heavier(weight,best))

def finish(pending: Pending, out: List<&2,Block>) -> List<&2,Block>:
  match pending:
    case Empty{}: out
    case Pending{+a,+b,+model,models,others,rows}:
      +model_majority = Nat.is_gt(Nat.mul(model,2n),Nat.sub(b,a))
      +labels = Bool.pick(Map<&2,Weight>,model_majority,models,others)
      Block{a,b,dominant(Map.values(&2,Weight,labels),Weight{"Unattributed",0n}),model,
        List.reverse(&2,Segment,rows)} <> out

def standalone(+row: Segment, out: List<&2,Block>) -> List<&2,Block>:
  match row:
    case Segment{+start,+end,+label,_}:
      +model = Bool.pick(Nat,String.eq(label,"model_call"),Nat.sub(end,start),0n)
      Block{start,end,label,model,[row]} <> out

type State is Data:
  State{pending: Pending, out: List<&2,Block>}

def fits(fits: Bool, row: Segment, +pending: Pending, +out: List<&2,Block>) -> State:
  match fits:
    case True{}: State{append(row,pending),out}
    case False{}: State{append(row,Empty{}),finish(pending,out)}

def next_short(+row: Segment, +pending: Pending, out: List<&2,Block>) -> State:
  match row pending:
    case Segment{a,b,_,_} Pending{start,last,_,_,_,_}:
      fits(Bool.and(Nat.is_eq(a,last),Nat.is_le(Nat.sub(b,start),300000n)),row,pending,out)
    case _ Empty{}: State{append(row,Empty{}),out}

def next(valid: Bool, short: Bool, row: Segment, pending: Pending, out: List<&2,Block>) -> State:
  match valid short:
    case False{} _: State{pending,out}
    case True{} False{}: State{Empty{},standalone(row,finish(pending,out))}
    case True{} True{}: next_short(row,pending,out)

def push(+row: Segment, state: State) -> State:
  match row state:
    case Segment{+a,+b,_,_} State{pending,out}:
      next(Nat.is_lt(a,b),Nat.is_lt(Nat.sub(b,a),300000n),row,pending,out)

def group(rows: List<&2,Segment>, +state: State) -> List<&2,Block>:
  match rows state:
    case [] State{pending,out}: List.reverse(&2,Block,finish(pending,out))
    case row <> tail _: group(tail,push(row,state))

def blocks(rows: List<&2,Segment>) -> List<&2,Block>:
  group(rows,State{Empty{},[]})

type Credit is Data:
  Credit{threadKey: String, runKey: String, timestampMs: Nat, activity: String}

type Lane is Data:
  Lane{threadKey: String, runKey: String, status: String, startMs: Nat, endMs: Nat, blocks: List<&2,Block>}

type Label is Data:
  Missing{}
  Selected{activity: String}
  Ambiguous{}

def choose(+candidate: String, prior: Label) -> Label:
  match prior:
    case Missing{}: Selected{candidate}
    case Selected{old}: Bool.pick(Label,String.eq(candidate,old),Selected{candidate},Ambiguous{})
    case Ambiguous{}: Ambiguous{}

def credit_label(rows: List<&2,Credit>, +thread: String, +run: String, +lo: Nat, +hi: Nat, +label: Label) -> Label:
  match rows:
    case []: label
    case Credit{owner,key,+at,+activity} <> tail:
      +inside = Bool.and(Nat.is_ge(at,lo),Nat.is_lt(at,hi))
      +bound = Bool.and(String.eq(owner,thread),String.eq(key,run))
      +eligible = Bool.and(bound,Bool.and(inside,W.named(activity)))
      credit_label(tail,thread,run,lo,hi,Bool.pick(Label,eligible,choose(activity,label),label))

def selected(label: Label) -> String:
  match label:
    case Selected{activity}: activity
    case _: ""

def clipped(rows: List<&2,C.Interval>, +at: Nat, +until: Nat, +thread: String, +run: String, +credits: List<&2,Credit>,
    +out: List<&2,Segment>) -> List<&2,Segment>:
  match rows:
    case []: List.reverse(&2,Segment,out)
    case C.Interval{+label,start,end,_,_,_,_} <> tail:
      +lo = Nat.max(at,start)
      +hi = Nat.min(until,end)
      +credit = Bool.pick(String,String.eq(label,"model_call"),selected(credit_label(credits,thread,run,lo,hi,Missing{})),"")
      clipped(tail,at,until,thread,run,credits,Bool.pick(List<&2,Segment>,Nat.is_lt(lo,hi),Segment{lo,hi,label,credit} <> out,out))

def parent_index(rows: List<&2,Link.Span>, table: Map<&2,String>) -> Map<&2,String>:
  match rows:
    case []: table
    case Link.Span{id,parent,_,_,_,_,_,_,_,_,_,_,_,_} <> tail:
      parent_index(tail,Map.set(&2,String,table,id,parent))

def parent_value(found: Map<&2,String> & String) -> String:
  match found:
    case (_,value): value

def owned_step(fuel: Nat, equal: Bool, named: Bool, id: String, +root: String, +parents: Map<&2,String>) -> Bool:
  match fuel equal named:
    case _ True{} _: True{}
    case 1n+n False{} True{}:
      +parent = parent_value(Map.get(String,"",parents,id))
      owned_step(n,String.eq(parent,root),W.named(parent),parent,root,parents)
    case _ _ _: False{}

def owned(fuel: Nat, +id: String, +root: String, parents: Map<&2,String>) -> Bool:
  owned_step(fuel,String.eq(id,root),W.named(id),id,root,parents)

def members(rows: List<&2,Link.Span>, +root: String, +parents: Map<&2,String>, +depth: Nat,
    +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match rows:
    case []: out
    case +row <> tail:
      match row:
        case Link.Span{id,_,_,_,_,_,_,_,_,_,_,_,_,_}:
          members(tail,root,parents,depth,Bool.pick(List<&2,Link.Span>,owned(depth,id,root,parents),row <> out,out))

type Members is Data:
  Members{rows: List<&2,Link.Span>, parents: Map<&2,String>, depth: Nat}

def run_path(memberships: Members, key: String) -> List<&2,C.Interval>:
  match memberships:
    case Members{rows,parents,depth}: C.intervals(members(rows,key,parents,depth,[]))

def lane(eligible: Bool, activity: String, +thread: String, +run: String, status: String, +lo: Nat, +hi: Nat,
    membership: Members, credits: List<&2,Credit>, out: List<&2,Lane>) -> List<&2,Lane>:
  match eligible activity:
    case False{} _: out
    case True{} "running": Lane{thread,run,status,lo,hi,standalone(Segment{lo,hi,"running",""},[])} <> out
    case True{} _: Lane{thread,run,status,lo,hi,blocks(clipped(run_path(membership,run),lo,hi,thread,run,credits,[]))} <> out

def run_in_window(id: String, lo: Nat, hi: Nat) -> Bool:
  Bool.and(String.starts_with(id,"run:"),Nat.is_lt(lo,hi))

def runs(rows: List<&2,Link.Span>, +thread: String, +from: Nat, +cutoff: Nat, +membership: Members,
    +credits: List<&2,Credit>, out: List<&2,Lane>) -> List<&2,Lane>:
  match rows:
    case []: out
    case Link.Span{+id,"",_,"t3_history",_,status,start,end,_,_,_,_,_,activity} <> rest:
      +lo = Nat.max(start,from)
      +hi = Nat.min(end,cutoff)
      +allowed = run_in_window(id,lo,hi)
      runs(rest,thread,from,cutoff,membership,credits,lane(allowed,activity,thread,id,status,lo,hi,membership,credits,out))
    case _ <> rest: runs(rest,thread,from,cutoff,membership,credits,out)

def recent_run(rows: List<&2,Link.Span>, +from: Nat, +cutoff: Nat, found: Bool) -> Bool:
  match rows found:
    case _ True{}: True{}
    case [] False{}: False{}
    case Link.Span{id,"",_,"t3_history",_,_,start,end,_,_,_,_,_,_} <> rest False{}:
      recent_run(rest,from,cutoff,run_in_window(id,Nat.max(start,from),Nat.min(end,cutoff)))
    case _ <> rest False{}: recent_run(rest,from,cutoff,False{})

def thread_lanes(recent: Bool, +spans: List<&2,Link.Span>, thread: String, from: Nat, cutoff: Nat,
    credits: List<&2,Credit>, out: List<&2,Lane>) -> List<&2,Lane>:
  match recent:
    case True{}:
      membership : Members = Members{spans,parent_index(spans,Map.new(&2,String)),Evidence.count(~Link.Span,spans,0n)}
      runs(spans,thread,from,cutoff,membership,credits,out)
    case False{}: out

def lanes(rows: List<&2,Trace.PublishedThread>, +from: Nat, +cutoff: Nat, +credits: List<&2,Credit>,
    out: List<&2,Lane>) -> List<&2,Lane>:
  match rows:
    case []: List.reverse(&2,Lane,out)
    case Trace.PublishedThread{thread,+spans,_,_,_,_,_,_,_} <> rest:
      lanes(rest,from,cutoff,credits,thread_lanes(recent_run(spans,from,cutoff,False{}),spans,thread,from,cutoff,credits,out))

type Binding is Data:
  Binding{thread: String, run: String, from: Nat, to: Nat}

type Owner is Data:
  NoOwner{}
  Bound{thread: String, run: String}
  Uncertain{}

def insert_binding(found: Map<&2,List<&2,Binding>> & List<&2,Binding>, key: String, binding: Binding) -> Map<&2,List<&2,Binding>>:
  match found:
    case (table,prior): Map.set(&2,List<&2,Binding>,table,key,binding <> prior)

def put_binding(valid: Bool, +session: String, item: Binding, table: Map<&2,List<&2,Binding>>) -> Map<&2,List<&2,Binding>>:
  match valid:
    case False{}: table
    case True{}: insert_binding(Map.get(List<&2,Binding>,[],table,session),session,item)

def bindings(rows: List<&2,Evidence.Evidence>, table: Map<&2,List<&2,Binding>>) -> Map<&2,List<&2,Binding>>:
  match rows:
    case []: table
    case Evidence.Evidence{_,"run",_,+thread,+run,+session,_,_,_,_,_,_,+start,+end,_,_,_,_,_,_} <> rest:
      +identity = Bool.and(W.named(thread),Bool.and(W.named(run),W.named(session)))
      +valid = Bool.and(identity,Evidence.valid(start,end))
      bindings(rest,put_binding(valid,session,Binding{thread,Bindings.run_key(run),start,end},table))
    case _ <> rest: bindings(rest,table)

def owner(inside: Bool, +thread: String, +run: String, prior: Owner) -> Owner:
  match inside prior:
    case False{} prior: prior
    case True{} NoOwner{}: Bound{thread,run}
    case True{} Bound{other,key}:
      Bool.pick(Owner,Bool.and(String.eq(thread,other),String.eq(run,key)),Bound{thread,run},Uncertain{})
    case _ _: Uncertain{}

def at_time(rows: List<&2,Binding>, +at: Nat, prior: Owner) -> Owner:
  match rows:
    case []: prior
    case Binding{thread,run,from,to} <> rest:
      at_time(rest,at,owner(Bool.and(Nat.is_le(from,at),Nat.is_lt(at,to)),thread,run,prior))

def credit_for(result: Owner, table: Map<&2,List<&2,Binding>>, at: Nat, activity: String,
    +out: List<&2,Credit>) -> Map<&2,List<&2,Binding>> & List<&2,Credit>:
  match result:
    case Bound{thread,run}: (table,Credit{thread,run,at,activity} <> out)
    case _: (table,out)

def match_credit(found: Map<&2,List<&2,Binding>> & List<&2,Binding>, +at: Nat, activity: String,
    +out: List<&2,Credit>) -> Map<&2,List<&2,Binding>> & List<&2,Credit>:
  match found:
    case (table,rows):
      credit_for(at_time(rows,at,NoOwner{}),table,at,activity,out)

def credits(samples: List<&2,Spend.Sample>, state: Map<&2,List<&2,Binding>> & List<&2,Credit>) -> List<&2,Credit>:
  match samples state:
    case [] Tuple{_,out}: out
    case Spend.Sample{session,at,_,_,Usage.Count{_,False{}},Attribute.Observed{activity,_},Some{_},_,_,_} <> rest Tuple{table,out}:
      credits(rest,match_credit(Map.get(List<&2,Binding>,[],table,session),at,activity,out))
    case _ <> rest state: credits(rest,state)
