import Base
import ../runtime/classify.bend as C
import ../runtime/json.bend as W
import ../thread-command-links.bend as Link

type WaitTarget is Data:
  WaitTarget{id: String, title: String, repository: String, head: String, poll: String, preview: String}

def last(parts: List<&2,String>) -> String:
  match parts:
    case []: ""
    case part <> []: part
    case _ <> rest: last(rest)

def words(parts: List<&2,String>) -> List<&2,String>:
  match parts:
    case []: []
    case "" <> rest: words(rest)
    case word <> rest: word <> words(rest)

def literal_path(path: String) -> Bool:
  match path:
    case SNil{}: True{}
    case SCon{char,tail}:
      +n = Char.to_u32(char)
      +digit = Bool.and(U32.is_ge(n,48),U32.is_le(n,57))
      +upper = Bool.and(U32.is_ge(n,65),U32.is_le(n,90))
      +lower = Bool.and(U32.is_ge(n,97),U32.is_le(n,122))
      +punctuation = Bool.or(U32.is_eq(n,95),Bool.and(U32.is_ge(n,45),U32.is_le(n,47)))
      Bool.and(Bool.or(Bool.or(digit,upper),Bool.or(lower,punctuation)),literal_path(tail))

def build_script(reversed: List<&2,String>) -> String:
  match reversed:
    case +path <> "bash" <> "--" <> flags:
      +runner = last(flags)
      +valid = Bool.and(String.eq(last(String.split(runner,'/')),"t3-build"),literal_path(runner))
      Bool.pick(String,Bool.and(valid,Bool.and(literal_path(path),String.ends_with(path,".sh"))),
        last(String.split(path,'/')),"")
    case _: ""

def simple_script(parts: List<&2,String>) -> String:
  match parts:
    case "bash" <> +path <> []:
      Bool.pick(String,Bool.and(literal_path(path),String.ends_with(path,".sh")),last(String.split(path,'/')),"")
    case _: ""

def script(+input: String) -> String:
  +parts = words(String.split(last(String.split(input,'&')),' '))
  +safe = Bool.not(Bool.or(String.contains(input,"\""),Bool.or(String.contains(input,"'"),String.contains(input,"\\"))))
  Bool.pick(String,safe,
    String.append(simple_script(words(String.split(input,' '))),build_script(List.reverse(&2,String,parts))),"")

def title(+preview: String) -> String:
  +arguments = Bool.pick(String,String.starts_with(preview,"exec_command: "),String.drop(preview,14n),preview)
  +input = Link.command(arguments)
  +fallback = C.first(String.split(arguments,'\n'))
  +line = C.first(String.split(input,'\n'))
  +short = script(line)
  +available = Bool.and(Bool.not(String.is_empty(fallback)),Bool.not(String.starts_with(fallback,"[")))
  +label = Bool.pick(String,String.is_empty(short),fallback,short)
  Bool.pick(String,available,
    Bool.pick(String,Nat.is_le(String.length(label),44n),label,String.append(String.take(label,43n),"…")),"")

def target_parts(parts: List<&2,String>, id: String, +preview: String) -> WaitTarget:
  match parts:
    case "post-merge" <> repository <> +head <> []: WaitTarget{id,String.append("Post-merge verification · ",String.take(head,12n)),repository,head,"Wait for process output",preview}
    case "command" <> "platform/enablement/git/transport/push.sh" <> []: WaitTarget{id,"Guarded push","","","Wait for process output",preview}
    case "command" <> "dashboard/enablement/verify.sh" <> []: WaitTarget{id,"Dashboard verification","","","Wait for process output",preview}
    case _:
      +command = title(preview)
      +known = W.named(command)
      WaitTarget{id,Bool.pick(String,known,String.append("Wait for ",command),"Waiting for process output"),"","",
        Bool.pick(String,known,String.append("Poll · ",command),"Wait for process output"),preview}
