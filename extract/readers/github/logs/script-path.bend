import Base
import ../evidence.bend as E

def part(value: String) -> Bool:
  E.safe_atom(value,128n,"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-.")

def prepend(+head: String, tail: Maybe<&2,String>) -> Maybe<&2,String>:
  match tail:
    case Some{""}: Bool.pick(Maybe<&2,String>,part(head),Some{head},None{})
    case Some{suffix}: Bool.pick(Maybe<&2,String>,part(head),Some{String.concat([head,"/",suffix])},None{})
    case None{}: None{}

def clean(parts: List<&2,String>) -> Maybe<&2,String>:
  match parts:
    case []: Some{""}
    case "." <> rest: clean(rest)
    case ".." <> _: None{}
    case +head <> rest:
      prepend(head,clean(rest))

def sensitive(+value: String, markers: List<&2,String>) -> Bool:
  match markers:
    case []: False{}
    case marker <> rest: Bool.or(String.contains(value,marker),sensitive(value,rest))

def resolved(value: Maybe<&2,String>) -> String:
  match value:
    case Some{path}: path
    case None{}: ""

def join_path(+working: String, +script: String) -> String:
  +full = String.concat([working,"/",script])
  +relative = Bool.not(Bool.or(String.starts_with(working,"/"),String.starts_with(script,"/")))
  +safe = Bool.and(relative,Bool.and(Nat.is_le(String.length(full),240n),Bool.and(String.contains(script,"/"),
    Bool.and(String.ends_with(script,".sh"),Bool.not(String.starts_with(script,"-"))))))
  +hidden = String.to_lower(full)
  +blocked = sensitive(hidden,
    ["ghp_","gho_","ghu_","ghs_","ghr_","github_pat_","sk-proj-","sk-ant-","xoxb-","xoxp-","akia","password","credential"])
  resolved(Bool.pick(Maybe<&2,String>,Bool.and(safe,Bool.not(blocked)),clean(String.split(full,'/')),None{}))

type Invocation is Data:
  Invocation{program: String, path: String, args: String}

def command(working: String, words: List<&2,String>) -> Invocation:
  match words:
    case "bash" <> script <> []: Invocation{"bash",join_path(working,script),""}
    case "sh" <> script <> []: Invocation{"sh",join_path(working,script),""}
    case "bash" <> script <> "--etl" <> []: Invocation{"bash",join_path(working,script)," --etl"}
    case +script <> []: Invocation{"",join_path(working,script),""}
    case _: Invocation{"","",""}

def has_path(value: Invocation) -> Bool:
  match value:
    case Invocation{_,path,_}: Bool.not(String.is_empty(path))

def candidate(script: String) -> Bool:
  has_path(command(".",String.split(script,' ')))

def input(program: String, path: String, args: String) -> String:
  match program:
    case "": String.concat(["./",path,args])
    case _: String.concat([program," ",path,args])
