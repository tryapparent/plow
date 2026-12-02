import Base

type Target is Data:
  Target{id: String, updated: Nat, replayRetry: Bool}

def newer(a: Target,b: Target) -> Bool:
  match a b:
    case Target{x,+u,_} Target{y,+v,_}:
      Bool.or(Nat.is_gt(u,v),Bool.and(Nat.is_eq(u,v),String.is_lt(x,y)))

def inventory(items: List<&2,Target>) -> List<&2,Target>:
  List.sort(~Target,~newer,items)

def reserve_replay_retries(items: List<&2,Target>, +remaining: Nat,
    +reserved: List<&2,Target>, +ordinary: List<&2,Target>) -> List<&2,Target>:
  match items remaining:
    case [] _:
      List.append(&2,Target,List.reverse(&2,Target,reserved),List.reverse(&2,Target,ordinary))
    case Target{+id,+updated,True{}} <> rest 1n+n:
      reserve_replay_retries(rest,n,Target{id,updated,True{}} <> reserved,ordinary)
    case item <> rest remaining:
      reserve_replay_retries(rest,remaining,reserved,item <> ordinary)

def backfill_inventory(items: List<&2,Target>) -> List<&2,Target>:
  reserve_replay_retries(inventory(items),4n,[],[])
