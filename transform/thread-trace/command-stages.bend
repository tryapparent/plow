import Base
import ../runtime/pair.bend as P
import ../runtime/json.bend as W
import ../critical-path/main.bend as Path
import ../thread-command-links.bend as Link
import ./command-allocation.bend as Allocation
import ./investigation.bend as I

type Entry is Data:
  Entry{spanId: String, outline: String, operation: String}

def attach(visible: Bool, id: String, +outline: String, preview: P.Preview, +entries: List<&2,Entry>) -> List<&2,Entry>:
  +label = P.preview_operation(preview)
  Bool.pick(List<&2,Entry>,Bool.and(visible,Bool.or(W.named(outline),W.named(label))),
    Entry{id,outline,label} <> entries,entries)

def compound(entries: List<&2,Entry>, +out: List<&2,Entry>) -> List<&2,Entry>:
  match entries:
    case []: List.reverse(&2,Entry,out)
    case Entry{_, "", _} <> rest: compound(rest,out)
    case entry <> rest: compound(rest,entry <> out)

def operations(entries: List<&2,Entry>, +out: Map<&2,String>) -> Map<&2,String>:
  match entries:
    case []: out
    case Entry{_,"",_} <> rest: operations(rest,out)
    case Entry{id,_,operation} <> rest: operations(rest,Map.set(&2,String,out,id,operation))

def singles(entries: List<&2,Entry>, +out: Map<&2,String>) -> Map<&2,String>:
  match entries:
    case []: out
    case Entry{id,"",operation} <> rest: singles(rest,Map.set(&2,String,out,id,operation))
    case _ <> rest: singles(rest,out)

def intervals(+entries: List<&2,Entry>, +spans: List<&2,Link.Span>) -> List<&2,Path.Interval>:
  +path = Allocation.allocate(Path.intervals_with_operations(spans,operations(entries,Map.new(&2,String))),[])
  I.annotate(path,I.index(spans,singles(entries,Map.new(&2,String)),Map.new(&2,String)),[])
