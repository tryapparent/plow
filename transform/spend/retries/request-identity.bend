import Base
import ../../runtime/json.bend as W
import ../report.bend as S

type RequestSlot is Data:
  MissingRequest{}
  UniqueRequest{}
  AmbiguousRequest{}

type RequestIndex is Data:
  RequestIndex{slots: Map<&2,RequestSlot>, ambiguous: Nat}

def track_request(found: Map<&2,RequestSlot> & RequestSlot, key: String, ambiguous: Nat) -> RequestIndex:
  match found:
    case (slots,MissingRequest{}): RequestIndex{Map.set(&2,RequestSlot,slots,key,UniqueRequest{}),ambiguous}
    case (slots,UniqueRequest{}): RequestIndex{Map.set(&2,RequestSlot,slots,key,AmbiguousRequest{}),Nat.add(ambiguous,1n)}
    case (slots,AmbiguousRequest{}): RequestIndex{slots,ambiguous}

def index_requests(rows: List<&2,S.Sample>, index: RequestIndex) -> RequestIndex:
  match rows index:
    case [] index: index
    case S.Sample{session,_,event,_,_,_,_,_,_,_} <> rest RequestIndex{slots,ambiguous}:
      +key = W.key(session,event)
      index_requests(rest,track_request(Map.get(RequestSlot,MissingRequest{},slots,key),key,ambiguous))

def build(rows: List<&2,S.Sample>) -> RequestIndex:
  index_requests(rows,RequestIndex{Map.new(&2,RequestSlot),0n})
