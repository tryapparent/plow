import Base
import ../runtime/json.bend as W
import ./attribution.bend as A
import ../runtime/classify.bend as C

type Count is Data:
  Count{label: String, votes: Nat}

type Votes is Data:
  Votes{requests: Nat, classified: Nat, labels: Map<&2,Count>}

def empty() -> Votes:
  Votes{0n,0n,Map.new(&2,Count)}

def increment(found: Map<&2,Count> & Count, +label: String) -> Map<&2,Count>:
  match found:
    case (labels,Count{_,votes}): Map.set(&2,Count,labels,label,Count{label,Nat.add(votes,1n)})

def add(+label: String, votes: Votes) -> Votes:
  match label votes:
    case "" Votes{requests,classified,labels}: Votes{Nat.add(requests,1n),classified,labels}
    case label Votes{requests,classified,labels}:
      Votes{Nat.add(requests,1n),Nat.add(classified,1n),increment(Map.get(Count,Count{label,0n},labels,label),label)}

def majority(rows: List<&2,Count>, +classified: Nat, +wait_tie: Bool) -> String:
  match rows:
    case []: "Mixed"
    case Count{+label,votes} <> rest:
      +doubled = Nat.mul(votes,2n)
      +intent = Bool.not(Bool.or(String.eq(label,"Wait"),String.eq(label,"Mixed")))
      +tie_break = Bool.and(wait_tie,Bool.and(intent,Nat.is_eq(doubled,classified)))
      Bool.pick(String,Bool.or(Nat.is_gt(doubled,classified),tie_break),label,majority(rest,classified,wait_tie))

def choose(found: Map<&2,Count> & Count, +classified: Nat, window: Bool) -> String:
  match found:
    case (labels,Count{_,wait}):
      +wait_tie = Bool.and(window,Nat.is_eq(Nat.mul(wait,2n),classified))
      majority(Map.values(&2,Count,labels),classified,wait_tie)

def winner(votes: Votes, +window: Bool) -> String:
  match votes:
    case Votes{_,0n,_}: ""
    case Votes{requests,+classified,labels}:
      +sparse = Bool.and(window,Nat.is_lt(Nat.mul(classified,3n),requests))
      Bool.pick(String,sparse,"",choose(Map.get(Count,Count{"Wait",0n},labels,"Wait"),classified,window))

def key(session: String, at: Nat) -> String:
  W.key(session,Nat.show(Nat.div(at,300000n)))

def activity_label(activity: A.Activity) -> String:
  match activity:
    case A.Observed{label,_}: label
    case _: ""

def native(+tool: String) -> String:
  match tool:
    case "wait": "Wait"
    case "empty_process_poll": "Wait"
    case "sleep": "Wait"
    case "update_plan": "Plan"
    case "request_user_input": "Plan"
    case "request_user_input_async": "Plan"
    case "send_message_to_user_async": "Communicate"
    case "web__run": "Investigate"
    case _:
      +operation = String.ends_with(tool,"__pull_request_read")
      +inspect = Bool.or(operation,Bool.or(String.ends_with(tool,"__grafana_api_request"),String.ends_with(tool,"__ci_logs")))
      +deliver = Bool.or(String.ends_with(tool,"__pull_request_merge"),String.ends_with(tool,"__pull_request_create"))
      +wait = Bool.or(String.ends_with(tool,"__t3_thread_wait"),String.ends_with(tool,"__task_wait"))
      Bool.pick(String,inspect,"Investigate",Bool.pick(String,deliver,"Delivery",Bool.pick(String,wait,"Wait","")))

def operation(+tool: String, preview: String) -> String:
  W.prefer(native(tool),activity_label(A.observed(tool,preview)))

def operations(items: List<&2,String>, votes: Votes) -> Votes:
  match items:
    case []: votes
    case name <> rest: operations(rest,add(operation(name,""),votes))

def command(words: List<&2,String>) -> String:
  match words:
    case "git" <> "ls-files" <> _: "Investigate"
    case "gh" <> "run" <> "watch" <> _: "Wait"
    case "gh" <> "pr" <> "create" <> _: "Delivery"
    case "gh" <> "pr" <> "merge" <> _: "Delivery"
    case "gh" <> "pr" <> "view" <> _: "Investigate"
    case "gh" <> "pr" <> "list" <> _: "Investigate"
    case "gh" <> "pr" <> "checks" <> _: "Investigate"
    case "gh" <> "run" <> "view" <> _: "Investigate"
    case "gh" <> "run" <> "list" <> _: "Investigate"
    case "docker" <> "inspect" <> _: "Investigate"
    case "docker" <> "ps" <> _: "Investigate"
    case "docker" <> "logs" <> _: "Investigate"
    case "journalctl" <> _: "Investigate"
    case "head" <> _: "Investigate"
    case "readlink" <> _: "Investigate"
    case "stat" <> _: "Investigate"
    case "find" <> _: "Investigate"
    case "grep" <> _: "Investigate"
    case "go" <> "test" <> _: "Verify"
    case "bun" <> "test" <> _: "Verify"
    case "pytest" <> _: "Verify"
    case "bash" <> "verify.sh" <> _: "Verify"
    case "apply_patch" <> _: "Implement"
    case "t3-build" <> "go" <> "test" <> _: "Verify"
    case program <> args: activity_label(A.command(C.category(program,C.action(program,args))))
    case []: ""

def commands(items: List<&2,W.Value>, votes: Votes) -> Votes:
  match items:
    case []: votes
    case item <> rest: commands(rest,add(command(C.words(W.rows(item),[])),votes))

def invocation(tool: String, preview: String, facts: W.Value, nested: String, votes: Votes) -> Votes:
  match facts nested:
    case W.ArrayValue{[]} "":
      +marker = Bool.or(String.starts_with(preview,"write_stdin ("),String.eq(preview,"apply_patch (arguments omitted)"))
      add(operation(tool,Bool.pick(String,marker,preview,"")),votes)
    case W.ArrayValue{items} nested: commands(items,operations(String.split(nested,','),votes))
    case _ "": add(operation(tool,preview),votes)
    case _ nested: operations(String.split(nested,','),votes)

def observe(+record: W.Value, votes: Votes) -> Votes:
  invocation(W.field(record,"toolName"),W.field(record,"toolInput"),W.at(record,"spendCommands"),
    W.field(record,"nestedOperations"),votes)
