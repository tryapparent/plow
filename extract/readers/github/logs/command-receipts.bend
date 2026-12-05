import Base
import ../evidence.bend as E
import ../../../../transform/runtime/json.bend as W
import ./workflow.bend as Input
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as Json
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes

def policy_command(+key: String) -> String:
  match key:
    case "native-source": "Generate native worker policy source"
    case "native-build": "Compile native worker policy"
    case "native-link": "Link native worker policy"
    case "thread-trace": "Compile thread-trace policy"
    case "ci-verifier": "Compile CI verifier policy"
    case "thread-metadata": "Compile thread metadata policy"
    case "cache-stage": "Stage worker policy cache inputs"
    case "cache-identify": "Identify worker policy cache"
    case "cache-cleanup": "Clean up worker policy cache inputs"
    case "artifact-upload": "Upload compiled worker policies"
    case _: Bool.pick(String,String.starts_with(key,"cache-transfer-"),"Transfer worker policy cache","")

def command(wrapper: String, key: String) -> String:
  match wrapper key:
    case "platform/enablement/verify.sh" "platform-self-host": "platform/enablement/self-host/verify.sh --etl"
    case "platform/enablement/verify.sh" "platform-etl": "platform/enablement/verification/etl.sh --etl"
    case "platform/enablement/grafana.sh" "grafana-install": "npm ci --prefix dashboard/access --ignore-scripts"
    case "platform/enablement/grafana.sh" "grafana-access": "dashboard/access/enablement/check.sh"
    case "platform/enablement/grafana.sh" "grafana-trace": "dashboard/enablement/thread-trace-proof.sh"
    case "worker-policies" _: policy_command(key)
    case _ _: ""

def number(value: Maybe<&2,Nat>) -> Nat:
  match value:
    case Some{n}: n
    case _: 0n

def has(found: Set & Bool) -> Bool:
  match found:
    case (_,yes): yes

def append(valid: Bool, entry: Bytes.Bytes & Json.Val, out: List<&1,Bytes.Bytes & Json.Val>) -> List<&1,Bytes.Bytes & Json.Val>:
  match valid:
    case True{}: entry <> out
    case False{}: out

def result(values: List<&2,W.Value>, +wrapper: String, +lo: Nat, +hi: Nat, +seen: Set,
    out: List<&1,Bytes.Bytes & Json.Val>) -> List<&1,Bytes.Bytes & Json.Val>:
  match values:
    case []: out
    case +row <> rest:
      +key = W.field(row,"key")
      +name = command(wrapper,key)
      +a = number(W.clock(row,"start"))
      +b = number(W.clock(row,"end"))
      +status = number(W.clock(row,"status"))
      +valid = Bool.and(W.named(name),Bool.and(Nat.is_le(lo,a),
        Bool.and(Nat.is_lt(a,Nat.min(hi,b)),Bool.and(Nat.is_lt(b,Nat.add(hi,1000n)),Nat.is_le(status,255n)))))
      entry : Bytes.Bytes & Json.Val = (Json.utf8(key),Json.Obj{[
        E.string("name",name),E.clock("start",a),E.clock("end",Nat.min(b,hi)),E.number("status",status)]})
      Bool.pick(List<&1,Bytes.Bytes & Json.Val>,has(Set.has(seen,key)),[],
        result(rest,wrapper,lo,hi,Set.add(seen,key),append(valid,entry,out)))

def field_entries(entries: List<&1,Bytes.Bytes & Json.Val>, fields: List<&1,Bytes.Bytes & Json.Val>) -> List<&1,Bytes.Bytes & Json.Val>:
  match entries:
    case []: fields
    case _: (Json.utf8("scriptCommands"),Json.Obj{entries}) <> fields

def attach(raw: String, wrapper: String, lo: Nat, hi: Nat,
    detail: (String & String) & List<&1,Bytes.Bytes & Json.Val>) -> (String & String) & List<&1,Bytes.Bytes & Json.Val>:
  match detail:
    case (identity,fields):
      (identity,field_entries(result(W.rows(Input.decode(raw)),wrapper,lo,hi,Set.new(),[]),fields))
