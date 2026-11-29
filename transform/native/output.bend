import Base
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V

def number(n: Nat) -> V.Json:
  V.JNum{Nat.show(n)}

def optional(-A: Data, encode: A -> V.Json, item: Maybe<&2,A>) -> V.Json:
  match item:
    case None{}: V.JNull{}
    case Some{value}: encode(value)

def cells(~A: Data, ~encode: A -> V.Json, items: List<&2,A>) -> V.Json:
  match items:
    case []: V.JNil{}
    case item <> rest: V.JCons{encode(item),cells(~A,~encode,rest)}

def array(~A: Data, ~encode: A -> V.Json, items: List<&2,A>) -> V.Json:
  V.JArr{cells(~A,~encode,items)}
