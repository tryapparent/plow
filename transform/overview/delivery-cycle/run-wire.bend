import Base
import ../../activity-spans.bend as S
import ../../runtime/json.bend as W
import ../activity-input.bend as Input

def admitted(values: List<&2,W.Value>, +cutoff: Nat) -> Bool:
  match values:
    case []: False{}
    case W.ArrayValue{[seen,_]} <> rest:
      Bool.or(Nat.is_le(Input.value(W.nat(seen)),cutoff),admitted(rest,cutoff))
    case _ <> rest: admitted(rest,cutoff)

def observed_by(+row: W.Value, observations: List<&2,W.Value>, +cutoff: Nat) -> Bool:
  Bool.or(Nat.is_le(Input.clock(row,"observedMs"),cutoff),admitted(observations,cutoff))

def restamp(run: S.Evidence, seen: Nat, revision: Nat) -> S.Evidence:
  match run:
    case S.Evidence{source,kind,id,thread,key,session,group,status,stamp,_,_,first,start,end,repo,attempt,sha,job,tool,facts}:
      S.Evidence{source,kind,id,thread,key,session,group,status,stamp,seen,revision,first,start,end,repo,attempt,sha,job,tool,facts}

def append(observations: List<&2,W.Value>, +run: S.Evidence, out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match observations:
    case []: out
    case W.ArrayValue{[seen,revision]} <> rest:
      append(rest,run,restamp(run,Input.value(W.nat(seen)),Input.value(W.nat(revision))) <> out)
    case _ <> rest: append(rest,run,out)
