import Base
import ../runtime/classify.bend as C

type Activity is Data:
  NoAction{}
  TurnMismatch{}
  AmbiguousTurn{}
  Unclassified{}
  Observed{category: String, activity: String}
  Mixed{}

def revision() -> String:
  "codex-observed-actions-v6"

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
    case "Wait for process output": Observed{"Wait","Wait for process output"}
    case _: Unclassified{}

def classified(label: C.CodexLabel) -> Activity:
  match label:
    case C.CodexLabel{_,classification}: command(classification)

def observed(+tool: String, +preview: String) -> Activity:
  +leaf = C.tool_leaf(tool)
  +wrapped_patch = Bool.and(String.eq(leaf,"exec"),String.eq(preview,"apply_patch (arguments omitted)"))
  +wait = String.eq(leaf,"wait")
  Bool.pick(Activity,wrapped_patch,command("File editing"),
    Bool.pick(Activity,wait,Observed{"Wait","Wait for tool result"},classified(C.codex_call(tool,preview))))

def merge(previous: Activity, current: Activity) -> Activity:
  match previous current:
    case NoAction{} one: one
    case one NoAction{}: one
    case Unclassified{} Unclassified{}: Unclassified{}
    case Observed{+one,+a} Observed{other,b}:
      Bool.pick(Activity,String.eq(one,other),Observed{one,Bool.pick(String,String.eq(a,b),a,"")},Mixed{})
    case _ _: Mixed{}
