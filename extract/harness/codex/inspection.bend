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

def count(+text: String) -> Bool:
  Bool.and(Nat.is_gt(String.length(text),0n),Bool.and(Nat.is_le(String.length(text),6n),decimal(text)))

def line_range(parts: List<&2,String>) -> Bool:
  match parts:
    case +first <> +last <> []:
      Bool.and(String.starts_with(first,"'"),Bool.and(String.ends_with(last,"p'"),
        Bool.and(count(String.drop(first,1n)),count(String.take(last,Nat.sub(String.length(last),2n))))))
    case _: False{}

def lengths(values: List<&2,String>) -> Bool:
  match values:
    case "-n" <> size <> rest: Bool.and(count(size),paths(rest))
    case _: paths(values)

def segment(words: List<&2,String>) -> Bool:
  match words:
    case "cat" <> first <> rest: Bool.and(path(first),paths(rest))
    case "head" <> rest: lengths(rest)
    case "tail" <> rest: lengths(rest)
    case "nl" <> "-ba" <> argument <> []: path(argument)
    case "sed" <> "-n" <> argument <> rest: Bool.and(line_range(String.split(argument,',')),paths(rest))
    case "rg" <> "-n" <> argument <> first <> rest: Bool.and(pattern(argument),Bool.and(path(first),search_suffix(rest)))
    case _: False{}

def inspected(commands: List<&2,List<&2,String>>) -> Bool:
  match commands:
    case []: True{}
    case command <> rest: Bool.and(segment(command),inspected(rest))

def shell_inspection(commands: List<&2,List<&2,String>>,exact: String) -> String:
  Bool.pick(String,inspected(commands),exact,"")
