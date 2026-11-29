import Base
import ./project.bend as P
import ./history.bend as H
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as J
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes

def nullable(key: String,+text: String) -> Bytes.Bytes & J.Val:
  (J.utf8(key),Bool.pick(J.Val,String.is_empty(text),J.Null{},J.Str{J.utf8(text)}))

def flag(key: String,+value: String) -> Bytes.Bytes & J.Val:
  (J.utf8(key),Bool.pick(J.Val,String.eq(value,"true"),J.Flag{True{}},
    Bool.pick(J.Val,String.eq(value,"false"),J.Flag{False{}},J.Null{})))

def clock_field(key: String,parsed: Maybe<&2,Nat>) -> Bytes.Bytes & J.Val:
  match parsed:
    case Some{at}: P.clock_field(key,at)
    case None{}: (J.utf8(key),J.Null{})

def clock(key: String,value: String) -> Bytes.Bytes & J.Val:
  clock_field(key,P.clock(value))

def observed_value(parsed: Maybe<&2,Nat>) -> Nat:
  match parsed:
    case Some{at}: at
    case None{}: 0n

def known(+value: String, values: List<&2,String>) -> String:
  Bool.pick(String,List.contains(~String,~String.eq,values,value),value,"")

def has_marker(+lower: String,markers: List<&2,String>) -> Bool:
  match markers:
    case []: False{}
    case marker <> rest: Bool.or(String.contains(lower,marker),has_marker(lower,rest))

def title(+value: String) -> String:
  +lower = String.to_lower(value)
  +blocked = Bool.or(String.starts_with(lower,"sk-"),has_marker(lower,
    ["bearer ","authorization:","password","secret=","token=","api_key","api-key"," sk-","sk-ant-","sk-proj-","ghp_","gho_","github_pat_","-----begin "]))
  Bool.pick(String,Bool.and(Nat.is_le(String.length(value),256n),Bool.not(blocked)),value,"")

def project(+scope: String,+id: String, name: String, status: String, +seen: String,
    revision: String, session_updated: String, +turn_id: String, turn_state: String, requested: String,
    started: String, completed: String, approvals: String, input: String, liveness: String,
    archived: String, settled: String, override: String) -> String:
  +at = observed_value(P.clock(seen))
  +key = String.concat([scope,":",id])
  +id_valid = Bool.and(P.token(scope),H.stock_id(id))
  row : J.Val = J.Obj{[P.text_field("kind","t3_thread_observation"),P.clock_field("schemaVersion",1n),
    P.text_field("eventId",String.concat([key,":shell:",seen])),P.text_field("threadKey",key),P.text_field("threadId",id),
    nullable("title",title(name)),nullable("status",known(status,["idle","starting","running","ready","interrupted","stopped","error"])),
    P.clock_field("observedMs",at),P.clock_field("timestampMs",at),clock("sourceRevisionMs",revision),
    clock("sessionUpdatedMs",session_updated),nullable("turnId",Bool.pick(String,H.stock_id(turn_id),turn_id,"")),
    nullable("turnState",known(turn_state,["running","interrupted","completed","error"])),
    clock("turnRequestedMs",requested),clock("turnStartedMs",started),clock("turnCompletedMs",completed),
    flag("hasPendingApprovals",approvals),flag("hasPendingUserInput",input),
    nullable("backgroundLiveness",known(liveness,["working","monitoring"])),clock("archivedAtMs",archived),
    clock("settledAtMs",settled),nullable("settledOverride",known(override,["settled","active"]))]}
  Bool.pick(String,Bool.and(id_valid,Nat.is_gt(at,0n)),P.render(row),"")
