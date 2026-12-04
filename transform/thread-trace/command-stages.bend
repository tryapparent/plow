import Base
import ../runtime/pair.bend as P
import ../runtime/json.bend as W
import ../critical-path/main.bend as Path
import ../thread-command-links.bend as Link
import ./command-allocation.bend as Allocation

type Entry is Data:
  Entry{spanId: String, outline: String, operation: String}

def attach(visible: Bool, id: String, +outline: String, preview: P.Preview, +entries: List<&2,Entry>) -> List<&2,Entry>:
  Bool.pick(List<&2,Entry>,Bool.and(visible,W.named(outline)),
    Entry{id,outline,P.preview_operation(preview)} <> entries,entries)

def operations(entries: List<&2,Entry>, +out: Map<&2,String>) -> Map<&2,String>:
  match entries:
    case []: out
    case Entry{id,_,operation} <> rest: operations(rest,Map.set(&2,String,out,id,operation))

def intervals(entries: List<&2,Entry>, spans: List<&2,Link.Span>) -> List<&2,Path.Interval>:
  Allocation.allocate(Path.intervals_with_operations(spans,operations(entries,Map.new(&2,String))),[])
