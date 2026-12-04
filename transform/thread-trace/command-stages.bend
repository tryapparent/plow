import Base
import ../runtime/pair.bend as P
import ../runtime/json.bend as W

type Entry is Data:
  Entry{spanId: String, outline: String, operation: String}

def attach(visible: Bool, id: String, +outline: String, preview: P.Preview, +entries: List<&2,Entry>) -> List<&2,Entry>:
  Bool.pick(List<&2,Entry>,Bool.and(visible,W.named(outline)),
    Entry{id,outline,P.preview_operation(preview)} <> entries,entries)

def operations(entries: List<&2,Entry>, +out: Map<&2,String>) -> Map<&2,String>:
  match entries:
    case []: out
    case Entry{id,_,operation} <> rest: operations(rest,Map.set(&2,String,out,id,operation))
