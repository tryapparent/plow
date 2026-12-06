import Base
import ../../spend/report.bend as Usage
import ../../spend/report/claims.bend as Claims
import ../../spend/report/provider-usage.bend as Provider

def remember(found: Map<&2,List<&2,Provider.QuietWindow>> & List<&2,Provider.QuietWindow>, session: String,
    window: Provider.QuietWindow) -> Map<&2,List<&2,Provider.QuietWindow>>:
  match found:
    case (table,prior): Map.set(&2,List<&2,Provider.QuietWindow>,table,session,window <> prior)

def add(+table: Map<&2,List<&2,Provider.QuietWindow>>, +session: String, found: Maybe<&2,Provider.QuietWindow>) -> Map<&2,List<&2,Provider.QuietWindow>>:
  match found:
    case Some{window}: remember(Map.get(List<&2,Provider.QuietWindow>,[],table,session),session,window)
    case None{}: table

def index(rows: List<&2,Usage.Sample>, +providers: Map<&2,Claims.Slot>, table: Map<&2,List<&2,Provider.QuietWindow>>) -> Map<&2,List<&2,Provider.QuietWindow>>:
  match rows:
    case []: table
    case Usage.Sample{+session,at,_,ref,decision,_,_,Usage.Usage{_,tokens,total},_,_} <> rest:
      index(rest,providers,add(table,session,Provider.quiet_window(providers,session,at,ref,decision,total,tokens)))

def covers(rows: List<&2,Provider.QuietWindow>, +lo: Nat, +hi: Nat) -> Bool:
  match rows:
    case []: False{}
    case Provider.QuietWindow{from,to} <> rest:
      Bool.or(Bool.and(Nat.is_lt(from,lo),Nat.is_le(hi,to)),covers(rest,lo,hi))

def contained(found: Map<&2,List<&2,Provider.QuietWindow>> & List<&2,Provider.QuietWindow>, lo: Nat, hi: Nat) -> Bool:
  match found:
    case (_,rows): covers(rows,lo,hi)

# The paired ledgers permit an idle interval only after the earlier receipt
# and through the next native charge clock, exclusive of the charge itself.
def covered(table: Map<&2,List<&2,Provider.QuietWindow>>, session: String, lo: Nat, hi: Nat) -> Bool:
  contained(Map.get(List<&2,Provider.QuietWindow>,[],table,session),lo,hi)
