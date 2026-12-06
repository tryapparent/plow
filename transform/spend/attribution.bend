import Base
import ../runtime/classify.bend as C

type Activity is Data:
  NoAction{}
  ModelResponse{at: Nat}
  ProviderRequest{}
  ContextCompaction{}
  TurnMismatch{}
  AmbiguousTurn{}
  Unclassified{}
  Observed{category: String, activity: String}
  Mixed{}

def revision() -> String:
  "codex-scoped-five-minute-v2"

def command(label: String) -> Activity:
  match label:
    case "File editing": Observed{"Implement","File editing"}
    case "File inspection": Observed{"Investigate","File inspection"}
    case "Image inspection": Observed{"Investigate","Image inspection"}
    case "Web search": Observed{"Investigate","Web search"}
    case "Git inspection": Observed{"Investigate","Git inspection"}
    case "Rust build": Observed{"Verify","Rust build"}
    case "Rust check": Observed{"Verify","Rust check"}
    case "Rust test": Observed{"Verify","Rust test"}
    case "Rust lint": Observed{"Verify","Rust lint"}
    case "JavaScript test": Observed{"Verify","JavaScript test"}
    case "Shell check": Observed{"Verify","Shell check"}
    case "Git push": Observed{"Delivery","Git push"}
    case "Git commit": Observed{"Delivery","Git commit"}
    case _: Unclassified{}

def wait_kind(name: String, result_wait: Bool, process_wait: Bool) -> Activity:
  match result_wait process_wait:
    case True{} _: Observed{"Wait","Wait for tool result"}
    case _ True{}: Observed{"Wait","Wait for process output"}
    case _ _: command(name)

def classified(label: C.CodexLabel) -> Activity:
  match label:
    case C.CodexLabel{+name,+classification}:
      wait_kind(classification,Bool.or(String.eq(name,"wait"),String.eq(name,"functions.wait")),
        String.eq(classification,"Wait for process output"))

def observed(+tool: String, +preview: String) -> Activity:
  +wrapped_patch = Bool.and(String.eq(C.tool_leaf(tool),"exec"),String.eq(preview,"apply_patch (arguments omitted)"))
  Bool.pick(Activity,wrapped_patch,command("File editing"),classified(C.codex_call(tool,preview)))

def merge(previous: Activity, current: Activity) -> Activity:
  match previous current:
    case NoAction{} one: one
    case one NoAction{}: one
    case Unclassified{} Unclassified{}: Unclassified{}
    case Observed{+one,+a} Observed{other,b}:
      Bool.pick(Activity,String.eq(one,other),Observed{one,Bool.pick(String,String.eq(a,b),a,"")},Mixed{})
    case _ _: Mixed{}
