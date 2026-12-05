import Base
import ../critical-path/main.bend as Path
import ../runtime/rank.bend as Rank
import ../thread-command-links.bend as Link
import ./investigation.bend as I

type Credit is Data:
  Credit{classification: String, spanId: String}

def trim_label(+value: String) -> String:
  +start = Bool.pick(String,String.starts_with(value," "),String.drop(value,1n),value)
  Bool.pick(String,String.ends_with(start," "),String.take(start,Nat.sub(String.length(start),1n)),start)

def members(commands: List<&2,String>, +credit: Credit, +at: Nat, +total: Nat, +count: Nat, +position: Nat,
    +out: List<&2,Path.Interval>) -> List<&2,Path.Interval>:
  match commands credit:
    case [] _: out
    case command <> rest Credit{+classification,+span}:
      +end = Nat.add(at,Rank.share("sequential",total,count,position))
      +label = trim_label(command)
      +next = Bool.pick(List<&2,Path.Interval>,Nat.is_lt(at,end),
        Path.Interval{classification,at,end,span,label,True{},I.command(label)} <> out,out)
      members(rest,Credit{classification,span},end,total,count,Nat.add(position,1n),next)

def pipeline(stage: String, credit: Credit, at: Nat, total: Nat, out: List<&2,Path.Interval>) -> List<&2,Path.Interval>:
  +commands = String.split(stage,'|')
  members(commands,credit,at,total,List.length(&2,String,commands),1n,out)

def stages(plan: List<&2,String>, +credit: Credit, +at: Nat, +total: Nat, +count: Nat, +position: Nat,
    out: List<&2,Path.Interval>) -> List<&2,Path.Interval>:
  match plan:
    case []: out
    case stage <> rest:
      +share = Rank.share("sequential",total,count,position)
      stages(rest,credit,Nat.add(at,share),total,count,Nat.add(position,1n),pipeline(stage,credit,at,share,out))

def allocate(intervals: List<&2,Path.Interval>, +out: List<&2,Path.Interval>) -> List<&2,Path.Interval>:
  match intervals:
    case []: List.reverse(&2,Path.Interval,out)
    case +row <> rest:
      match row:
        case Path.Interval{+classification,+start,+end,+span,+operation,False{},_}:
          +plan = String.split(operation,'→')
          +execution = Bool.or(String.eq(classification,"command_execution"),String.eq(classification,"ci_execution"))
          +has_plan = Bool.and(execution,I.compound(operation))
          allocate(rest,Bool.pick(List<&2,Path.Interval>,has_plan,
            stages(plan,Credit{classification,span},start,Nat.sub(end,start),List.length(&2,String,plan),1n,out),row <> out))
        case _: allocate(rest,row <> out)

# Use the same stage and pipeline allocation in parts per billion before independently published prices are joined.
def spend_parts() -> Nat:
  1000000000n

def spend_label(activity: String, +name: String, plan: String) -> String:
  +label = I.label("codex_history",activity,name,plan,name)
  Bool.pick(String,String.is_empty(label),name,label)

def spend_call(span: Link.Span, +plan: String, +out: List<&2,Path.Interval>) -> List<&2,Path.Interval>:
  match span:
    case Link.Span{+id,_,+name,"codex_history",_,_,_,_,_,_,_,_,_,+activity}:
      +compound = Bool.and(String.eq(activity,"command_execution"),I.compound(plan))
      +label = spend_label(activity,name,plan)
      +groups = String.split(plan,'→')
      Bool.pick(List<&2,Path.Interval>,compound,
        stages(groups,Credit{activity,id},0n,spend_parts(),List.length(&2,String,groups),1n,out),
        Bool.pick(List<&2,Path.Interval>,String.eq(label,name),out,
          Path.Interval{activity,0n,spend_parts(),id,label,False{},label} <> out))
    case _: out

def spend_attach(found: Map<&2,String> & String, span: Link.Span, out: List<&2,Path.Interval>) -> Map<&2,String> & List<&2,Path.Interval>:
  match found:
    case (plans,plan): (plans,spend_call(span,plan,out))

def spend_id(span: Link.Span) -> String:
  match span:
    case Link.Span{id,_,_,_,_,_,_,_,_,_,_,_,_,_}: id

def spend_rows(spans: List<&2,Link.Span>, +state: Map<&2,String> & List<&2,Path.Interval>) -> List<&2,Path.Interval>:
  match spans state:
    case [] Tuple{_,out}: List.reverse(&2,Path.Interval,out)
    case +span <> rest Tuple{plans,out}:
      spend_rows(rest,spend_attach(Map.get(String,"",plans,spend_id(span)),span,out))
