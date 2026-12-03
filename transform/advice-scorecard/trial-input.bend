import Base
import ../runtime/json.bend as W
import ./score.bend as S

def zero(value: Maybe<&2,Nat>) -> Nat:
  match value:
    case Some{n}: n
    case None{}: 0n

def nat(doc: W.Value, key: String) -> Nat:
  zero(W.clock(doc,key))

def trial(+doc: W.Value) -> S.Trial:
  S.Trial{W.field(doc,"id"),W.field(doc,"mode"),W.field(doc,"intervention"),nat(doc,"registeredMs"),
    S.TrialWindow{nat(doc,"baselineFromMs"),nat(doc,"baselineToMs")},
    S.TrialWindow{nat(doc,"outcomeFromMs"),nat(doc,"outcomeToMs")},
    nat(doc,"minSamples"),nat(doc,"maxRatioBps")}
