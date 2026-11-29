import Base
import ../../readers/project.bend as P

def private(+value: String) -> Bool:
  P.has_marker(String.to_lower(value),["..","/.","secret","token","password","credential","auth","api_key","ghp_","gho_","github_pat_","sk-","xoxb-","xoxp-","pem"])

def path(+value: String) -> Bool:
  +source = Bool.or(String.starts_with(value,"extract/"),Bool.or(String.starts_with(value,"platform/"),
    Bool.or(String.starts_with(value,"transform/"),Bool.or(String.starts_with(value,"dashboard/"),
      Bool.or(String.starts_with(value,"load/"),String.starts_with(value,"public/"))))))
  Bool.and(source,Bool.not(private(value)))

def paths(values: List<&2,String>) -> Bool:
  match values:
    case []: True{}
    case value <> rest: Bool.and(path(value),paths(rest))

def search_suffix(values: List<&2,String>) -> Bool:
  match values:
    case +flag <> +glob <> []:
      Bool.or(Bool.and(String.eq(flag,"--glob"),String.eq(glob,"'*.ts'")),Bool.and(path(flag),path(glob)))
    case value <> []: path(value)
    case []: True{}
    case _: paths(values)

def pattern(+value: String) -> Bool:
  Bool.and(String.starts_with(value,"'"),Bool.and(String.ends_with(value,"'"),
    Bool.and(String.contains(value,"|"),Bool.and(Nat.is_le(String.length(value),96n),Bool.not(private(value))))))

def decimal(text: String) -> Bool:
  match text:
    case SNil{}: True{}
    case SCon{c,tail}:
      +n = Char.to_u32(c)
      Bool.and(Bool.and(U32.is_ge(n,48),U32.is_le(n,57)),decimal(tail))

def line_range(parts: List<&2,String>) -> Bool:
  match parts:
    case +first <> +last <> []:
      Bool.and(String.starts_with(first,"'"),Bool.and(String.ends_with(last,"p'"),
        Bool.and(decimal(String.drop(first,1n)),decimal(String.take(last,Nat.sub(String.length(last),2n))))))
    case _: False{}

def inspection(+program: String,+flag: String,+argument: String,rest: List<&2,String>) -> Bool:
  match rest:
    case []:
      Bool.or(Bool.and(String.eq(program,"nl"),Bool.and(String.eq(flag,"-ba"),path(argument))),
        Bool.and(String.eq(program,"sed"),Bool.and(String.eq(flag,"-n"),line_range(String.split(argument,',')))))
    case first <> tail:
      Bool.and(String.eq(program,"rg"),Bool.and(String.eq(flag,"-n"),
        Bool.and(pattern(argument),Bool.and(path(first),search_suffix(tail)))))

def segment(words: List<&2,String>) -> Bool:
  match words:
    case program <> flag <> argument <> rest: inspection(program,flag,argument,rest)
    case _: False{}

def inspected(commands: List<&2,List<&2,String>>) -> Bool:
  match commands:
    case []: True{}
    case command <> rest: Bool.and(segment(command),inspected(rest))

def shell_inspection(commands: List<&2,List<&2,String>>,exact: String) -> String:
  Bool.pick(String,inspected(commands),exact,"")
