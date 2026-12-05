import Base
import ./cohorts.bend as C
import ./plant.bend as P
import ../delivery-spend.bend as S

type Sample is Data:
  Sample{repository: String, prNumber: String, rank: Nat, start: Maybe<&2,Nat>,
    openToMerge: Maybe<&2,Nat>, mergeGap: Maybe<&2,Nat>}

def starts(targets: List<&2,S.Target>, out: Map<&2,Nat>) -> Map<&2,Nat>:
  match targets:
    case []: out
    case S.Target{key,_,start,_,_,_} <> rest: starts(rest,Map.set(&2,Nat,out,key,start))

def duration(opened: Maybe<&2,Nat>, +merged: Nat) -> Maybe<&2,Nat>:
  match opened:
    case Some{+at}: Bool.pick(Maybe<&2,Nat>,Nat.is_le(at,merged),Some{Nat.sub(merged,at)},None{})
    case None{}: None{}

def previous(rows: List<&2,C.Cycle>) -> Maybe<&2,Nat>:
  match rows:
    case []: None{}
    case C.Cycle{_,_,_,merged,_,_,_,_,_,_,_,_,_} <> _: Some{merged}

def bound(found: Map<&2,Nat> & Nat) -> Maybe<&2,Nat>:
  match found:
    case (_,0n): None{}
    case (_,at): Some{at}

def rank(rows: List<&2,C.Cycle>, +position: Nat, +windows: Map<&2,Nat>) -> List<&2,Sample>:
  match rows:
    case []: []
    case C.Cycle{+repo,+pr,opened,+merged,_,_,_,_,_,_,_,_,_} <> +rest:
      Sample{repo,pr,position,bound(Map.get(Nat,0n,windows,P.key(repo,pr))),
        duration(opened,merged),duration(previous(rest),merged)} <> rank(rest,Nat.add(position,1n),windows)

def ordered(groups: List<&2,P.Group>, +windows: Map<&2,Nat>) -> List<&2,Sample>:
  match groups:
    case []: []
    case P.Group{_,rows} <> rest:
      List.append(&2,Sample,rank(List.sort(~C.Cycle,~C.newer,rows),1n,windows),ordered(rest,windows))

def report(+rows: List<&2,C.Cycle>) -> List<&2,Sample>:
  ordered(Map.values(&2,P.Group,P.group(rows,False{},Map.new(&2,P.Group))),
    starts(P.targets(rows),Map.new(&2,Nat)))
