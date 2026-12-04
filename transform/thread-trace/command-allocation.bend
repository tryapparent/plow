import Base
import ../critical-path/main.bend as Path
import ../runtime/rank.bend as Rank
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
        case Path.Interval{"command_execution",+start,+end,+span,+operation,False{},_}:
          # Only the compound call projection supplies an operation on a command execution.
          +plan = String.split(operation,'→')
          +has_plan = Bool.or(String.contains(operation," → "),String.contains(operation," | "))
          allocate(rest,Bool.pick(List<&2,Path.Interval>,has_plan,
            stages(plan,Credit{"command_execution",span},start,Nat.sub(end,start),List.length(&2,String,plan),1n,out),row <> out))
        case _: allocate(rest,row <> out)
