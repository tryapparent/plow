import Base
import ../evidence.bend as E
import ../../../../transform/runtime/json.bend as W
import ../../../../transform/native/input.bend as Input
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V

def document(value: Maybe<&2,V.Json>) -> W.Value:
  match value:
    case Some{doc}: Input.wire(14n,doc)
    case None{}: W.NullValue{}

def decode(raw: String) -> W.Value:
  document(J.parse(raw))

def missing(value: W.Value) -> Bool:
  match value:
    case W.NullValue{}: True{}
    case _: False{}

def field_or(value: W.Value, fallback: String) -> String:
  match value:
    case W.NullValue{}: fallback
    case W.StringValue{text}: text
    case _: ""

def jobs(value: W.Value) -> List<&2,W.Field>:
  match value:
    case W.ObjectValue{fields}: fields
    case _: []

def named_jobs(fields: List<&2,W.Field>, +name: String, +out: List<&2,W.Value>) -> List<&2,W.Value>:
  match fields:
    case []: out
    case W.Field{id,+job} <> rest:
      +match_name = String.eq(name,field_or(W.at(job,"name"),id))
      named_jobs(rest,name,Bool.pick(List<&2,W.Value>,match_name,job <> out,out))

def single(values: List<&2,W.Value>) -> W.Value:
  match values:
    case [value]: value
    case _: W.NullValue{}

def named_job(root: W.Value, name: String) -> W.Value:
  single(named_jobs(jobs(W.at(root,"jobs")),name,[]))

def called_file(raw: String, name: String) -> String:
  W.field(named_job(decode(raw),name),"uses")

def default_directory(value: W.Value, fallback: String) -> String:
  field_or(W.at(W.at(W.at(value,"defaults"),"run"),"working-directory"),fallback)

def checked_config(fields: List<&2,W.Field>) -> Bool:
  match fields:
    case []: True{}
    case W.Field{+key,_} <> rest:
      Bool.and(Bool.or(String.eq(key,"fetch-depth"),String.eq(key,"persist-credentials")),checked_config(rest))

def checkout_ref(+uses: String) -> Bool:
  +name : String = "actions/checkout@"
  Bool.and(String.starts_with(uses,name),E.safe_atom(String.drop(uses,String.length(name)),40n,"0123456789abcdefv"))

def config_ok(value: W.Value) -> Bool:
  match value:
    case W.NullValue{}: True{}
    case W.ObjectValue{fields}: checked_config(fields)
    case _: False{}

def observed(values: List<&2,String>, +label: String, +found: Bool) -> Bool:
  match values:
    case []: found
    case value <> rest:
      +same = String.eq(value,label)
      Bool.pick(Bool,Bool.and(same,found),False{},observed(rest,label,Bool.or(same,found)))

def checked(+step: W.Value, names: List<&2,String>) -> Bool:
  +uses = W.field(step,"uses")
  +label = field_or(W.at(step,"name"),String.append("Run ",uses))
  Bool.and(checkout_ref(uses),Bool.and(config_ok(W.at(step,"with")),observed(names,label,False{})))

def prior_checkout(steps: List<&2,W.Value>, +found: List<&2,W.Value>, +script: String,
    +label: String, +cwd: String, +result: List<&2,String>, +observations: List<&2,String>) -> List<&2,String>:
  match steps:
    case []: result
    case +step <> rest:
      +uses = W.field(step,"uses")
      +matches = Bool.and(String.eq(W.field(step,"run"),script),String.eq(field_or(W.at(step,"name"),String.append("Run ",script)),label))
      +working = field_or(W.at(step,"working-directory"),cwd)
      +verified = checked(single(found),observations)
      +out = Bool.pick(List<&2,String>,matches,Bool.pick(String,verified,working,"") <> result,result)
      +checkouts = Bool.pick(List<&2,W.Value>,String.starts_with(uses,"actions/checkout@"),step <> found,found)
      prior_checkout(rest,checkouts,script,label,cwd,out,observations)

def strings(values: List<&2,W.Value>) -> List<&2,String>:
  match values:
    case []: []
    case value <> rest: W.text(value) <> strings(rest)

def directory_result(values: List<&2,String>) -> String:
  match values:
    case [value]: value
    case _: ""

def directory_for(+root: W.Value, name: String, script: String, label: String, successful: List<&2,String>) -> String:
  +job = named_job(root,name)
  +working = default_directory(job,default_directory(root,"."))
  +eligible = Bool.and(missing(W.at(job,"container")),missing(W.at(job,"strategy")))
  directory_result(Bool.pick(List<&2,String>,eligible,prior_checkout(W.rows(W.at(job,"steps")),[],script,label,working,[],successful),[]))

def directory(root: String, name: String, script: String, label: String, successful: String) -> String:
  directory_for(decode(root),name,script,label,strings(W.rows(decode(successful))))
