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

def parent(+label: String) -> String:
  Bool.pick(String,String.starts_with(label,"Investigate · "),"Investigate",label)

def add_detail(+label: String, same: Bool, labels: Map<&2,Count>) -> Map<&2,Count>:
  match same:
    case True{}: labels
    case False{}: increment(Map.get(Count,Count{label,0n},labels,label),label)

def add_label(+label: String, +group: String, labels: Map<&2,Count>) -> Map<&2,Count>:
  add_detail(label,String.eq(label,group),increment(Map.get(Count,Count{group,0n},labels,group),group))

def add(+label: String, votes: Votes) -> Votes:
  match label votes:
    case "" Votes{requests,classified,labels}: Votes{Nat.add(requests,1n),classified,labels}
    case label Votes{requests,classified,labels}:
      Votes{Nat.add(requests,1n),Nat.add(classified,1n),add_label(label,parent(label),labels)}

def majority(rows: List<&2,Count>, +classified: Nat, +wait_tie: Bool) -> String:
  match rows:
    case []: "Mixed"
    case Count{+label,votes} <> rest:
      +doubled = Nat.mul(votes,2n)
      +intent = Bool.not(Bool.or(String.eq(label,"Wait"),String.eq(label,"Mixed")))
      +tie_break = Bool.and(wait_tie,Bool.and(intent,Nat.is_eq(doubled,classified)))
      +wins = Bool.and(String.eq(parent(label),label),Bool.or(Nat.is_gt(doubled,classified),tie_break))
      Bool.pick(String,wins,label,majority(rest,classified,wait_tie))

def investigation(rows: List<&2,Count>, +total: Nat) -> String:
  match rows:
    case []: "Investigate"
    case Count{+label,votes} <> rest:
      +wins = Bool.and(String.starts_with(label,"Investigate · "),Nat.is_gt(Nat.mul(votes,2n),total))
      Bool.pick(String,wins,label,investigation(rest,total))

def refine(label: String, rows: List<&2,Count>, total: Nat) -> String:
  match label:
    case "Investigate": investigation(rows,total)
    case _: label

def choose_detail(found: Map<&2,Count> & Count, classified: Nat, wait_tie: Bool) -> String:
  match found:
    case Tuple{labels,Count{_,total}}:
      +rows = Map.values(&2,Count,labels)
      refine(majority(rows,classified,wait_tie),rows,total)

def choose(found: Map<&2,Count> & Count, +classified: Nat, window: Bool) -> String:
  match found:
    case (labels,Count{_,wait}):
      +wait_tie = Bool.and(window,Nat.is_eq(Nat.mul(wait,2n),classified))
      choose_detail(Map.get(Count,Count{"Investigate",0n},labels,"Investigate"),classified,wait_tie)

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
    case A.Observed{"Investigate","Web search"}: "Investigate · Web & visual research"
    case A.Observed{"Investigate","Image inspection"}: "Investigate · Web & visual research"
    case A.Observed{"Investigate",_}: "Investigate · Code & repository inspection"
    case A.Observed{label,_}: label
    case _: ""

def any_name(+tool: String, candidates: List<&2,String>) -> Bool:
  match candidates:
    case []: False{}
    case candidate <> rest: Bool.or(String.eq(tool,candidate),any_name(tool,rest))

def native(+tool: String) -> String:
  +wait = Bool.or(any_name(tool,["wait","empty_process_poll","sleep"]),
    Bool.or(String.ends_with(tool,"__t3_thread_wait"),String.ends_with(tool,"__task_wait")))
  +plan = any_name(tool,["update_plan","request_user_input","request_user_input_async"])
  +github = Bool.or(String.ends_with(tool,"__pull_request_read"),String.ends_with(tool,"__ci_logs"))
  +runtime = String.ends_with(tool,"__grafana_api_request")
  +deliver = Bool.or(String.ends_with(tool,"__pull_request_merge"),String.ends_with(tool,"__pull_request_create"))
  Bool.pick(String,wait,"Wait",Bool.pick(String,plan,"Plan",Bool.pick(String,github,"Investigate · GitHub & CI inspection",
    Bool.pick(String,runtime,"Investigate · Runtime & logs",Bool.pick(String,String.eq(tool,"web__run"),"Investigate · Web & visual research",
      Bool.pick(String,deliver,"Delivery",Bool.pick(String,String.eq(tool,"send_message_to_user_async"),"Communicate","")))))))

def operation(+tool: String, preview: String) -> String:
  W.prefer(native(tool),activity_label(A.observed(tool,preview)))

def operations(items: List<&2,String>, votes: Votes) -> Votes:
  match items:
    case []: votes
    case name <> rest: operations(rest,add(operation(name,""),votes))

def github_activity(group: String, verb: String) -> String:
  match group verb:
    case "run" "watch": "Wait"
    case "run" "view": "Investigate · GitHub & CI inspection"
    case "run" "list": "Investigate · GitHub & CI inspection"
    case "pr" "view": "Investigate · GitHub & CI inspection"
    case "pr" "list": "Investigate · GitHub & CI inspection"
    case "pr" "checks": "Investigate · GitHub & CI inspection"
    case "pr" "create": "Delivery"
    case "pr" "merge": "Delivery"
    case _ _: ""

def second(args: List<&2,String>) -> String:
  match args:
    case _ <> item <> _: item
    case _: ""

def command_head(program: String, +verb: String, args: List<&2,String>, fallback: String) -> String:
  match program:
    case "gh": github_activity(verb,second(args))
    case "git": Bool.pick(String,String.eq(verb,"ls-files"),"Investigate · Code & repository inspection",fallback)
    case "docker":
      +read_only = Bool.or(String.eq(verb,"inspect"),Bool.or(String.eq(verb,"ps"),String.eq(verb,"logs")))
      Bool.pick(String,read_only,"Investigate · Runtime & logs","")
    case "journalctl": "Investigate · Runtime & logs"
    case "head": "Investigate · Code & repository inspection"
    case "readlink": "Investigate · Code & repository inspection"
    case "stat": "Investigate · Code & repository inspection"
    case "find": "Investigate · Code & repository inspection"
    case "grep": "Investigate · Code & repository inspection"
    case "go": Bool.pick(String,String.eq(verb,"test"),"Verify","")
    case "bun": Bool.pick(String,String.eq(verb,"test"),"Verify","")
    case "pytest": "Verify"
    case "bash": Bool.pick(String,String.eq(verb,"verify.sh"),"Verify","")
    case "apply_patch": "Implement"
    case _: fallback

def command_activity(+program: String, +args: List<&2,String>) -> String:
  +verb = C.first(args)
  +fallback = activity_label(A.command(C.category(program,C.action(program,args))))
  command_head(program,verb,args,fallback)

def command(words: List<&2,String>) -> String:
  match words:
    case program <> args: command_activity(program,args)
    case []: ""

def commands(items: List<&2,W.Value>, votes: Votes) -> Votes:
  match items:
    case []: votes
    case item <> rest: commands(rest,add(command(C.words(W.rows(item),[])),votes))

def invocation(tool: String, +preview: String, facts: W.Value, nested: String, votes: Votes) -> Votes:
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
