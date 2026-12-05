import Base
import ../runtime/pair.bend as P
import ../runtime/json.bend as W
import ../critical-path/main.bend as Path
import ../thread-command-links.bend as Link
import ./command-allocation.bend as Allocation
import ../runtime/shell-plan.bend as Shell
import ../activity-spans.bend as S
import ../activity-ci.bend as CI

type Entry is Data:
  Entry{spanId: String, outline: String, operation: String}

def attach(visible: Bool, id: String, +outline: String, preview: P.Preview, +entries: List<&2,Entry>) -> List<&2,Entry>:
  +label = P.preview_operation(preview)
  Bool.pick(List<&2,Entry>,Bool.and(visible,Bool.or(W.named(outline),W.named(label))),
    Entry{id,outline,label} <> entries,entries)

def ci_key(repo: String, run: String, attempt: String, head: String) -> String:
  String.append("ci:",CI.key(repo,run,attempt,head))

def ci_step(id: String, syntax: W.Value, +entries: List<&2,Entry>) -> List<&2,Entry>:
  +plan = Shell.command_plan(syntax)
  +label = Shell.operation(plan)
  Bool.pick(List<&2,Entry>,W.named(label),Entry{id,Shell.outline(plan),label} <> entries,entries)

def ci_stages(row: S.Evidence, lo: Nat, hi: Nat, +entries: List<&2,Entry>) -> List<&2,Entry>:
  match row:
    case S.Evidence{"github_history","github_actions_step",_,_,run,_,_,"success",_,_,_,number,+start,+end,repo,attempt,head,job,_,S.ToolEvidence{_,syntax}}:
      +id = String.concat([ci_key(repo,run,attempt,head),"/job/",job,"/step/",Nat.show(number)])
      +visible = Bool.and(S.valid(start,end),Bool.and(Nat.is_le(lo,end),Nat.is_le(start,hi)))
      Bool.pick(List<&2,Entry>,visible,ci_step(id,syntax,entries),entries)
    case _: entries

def compound(entries: List<&2,Entry>, +out: List<&2,Entry>) -> List<&2,Entry>:
  match entries:
    case []: List.reverse(&2,Entry,out)
    case Entry{_, "", _} <> rest: compound(rest,out)
    case entry <> rest: compound(rest,entry <> out)

def operations(entries: List<&2,Entry>, +out: Map<&2,String>) -> Map<&2,String>:
  match entries:
    case []: out
    case Entry{id,_,operation} <> rest: operations(rest,Map.set(&2,String,out,id,operation))

def intervals(entries: List<&2,Entry>, spans: List<&2,Link.Span>) -> List<&2,Path.Interval>:
  Allocation.allocate(Path.intervals_with_operations(spans,operations(entries,Map.new(&2,String))),[])
