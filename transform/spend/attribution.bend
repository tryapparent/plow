import Base
import ../runtime/classify.bend as C

type Activity is Data:
  NoAction{}
  Unclassified{}
  Observed{category: String}
  Mixed{}

def revision() -> String:
  "codex-observed-actions-v1"

def command(label: String) -> Activity:
  match label:
    case "File editing": Observed{"Implement"}
    case "File inspection": Observed{"Investigate"}
    case "Image inspection": Observed{"Investigate"}
    case "Web search": Observed{"Investigate"}
    case "Git inspection": Observed{"Investigate"}
    case "Rust build": Observed{"Verify"}
    case "Rust check": Observed{"Verify"}
    case "Rust test": Observed{"Verify"}
    case "Rust lint": Observed{"Verify"}
    case "JavaScript test": Observed{"Verify"}
    case "Shell check": Observed{"Verify"}
    case "Git push": Observed{"Delivery"}
    case "Git commit": Observed{"Delivery"}
    case _: Unclassified{}

def classified(label: C.CodexLabel) -> Activity:
  match label:
    case C.CodexLabel{_,classification}: command(classification)

def observed(tool: String, preview: String) -> Activity:
  classified(C.codex_call(tool,preview))

def merge(previous: Activity, current: Activity) -> Activity:
  match previous current:
    case NoAction{} one: one
    case one NoAction{}: one
    case Unclassified{} Unclassified{}: Unclassified{}
    case Observed{+one} Observed{other}:
      Bool.pick(Activity,String.eq(one,other),Observed{one},Mixed{})
    case _ _: Mixed{}
