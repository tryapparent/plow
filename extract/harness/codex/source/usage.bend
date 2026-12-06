import Base
import ../../../readers/project.bend as P
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as J
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes

type UsageCounter is Data:
  UsageCounter{key: String, value: String}

def field(key: String, value: Maybe<&2,Nat>, rest: List<&1,Bytes.Bytes & J.Val>) -> List<&1,Bytes.Bytes & J.Val>:
  match value:
    case Some{number}: P.clock_field(key,number) <> rest
    case None{}: rest

def fields(counters: List<&2,UsageCounter>) -> List<&1,Bytes.Bytes & J.Val>:
  match counters:
    case []: []
    case UsageCounter{key,value} <> rest:
      field(key,Nat.read(value),fields(rest))

def value(counters: List<&2,UsageCounter>, +name: String) -> String:
  match counters:
    case []: ""
    case UsageCounter{key,amount} <> rest:
      Bool.pick(String,String.eq(key,name),amount,value(rest,name))

def same(a: List<&2,UsageCounter>, b: List<&2,UsageCounter>) -> Bool:
  match a:
    case []: Nat.is_eq(List.length(&2,UsageCounter,b),0n)
    case UsageCounter{key,value} <> left:
      match b:
        case []: False{}
        case UsageCounter{other,amount} <> right:
          Bool.and(String.eq(key,other),Bool.and(String.eq(value,amount),same(left,right)))
