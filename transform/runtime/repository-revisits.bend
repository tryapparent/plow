import Base
import ./file-reads.bend as Reads
import ./json.bend as W

type Revisit is Data:
  Revisit{repository: String, path: String, threads: Nat, runs: Nat, rereads: Nat,
    threadKey: String, run: String, from: Nat, to: Nat}

def literal_repository_path(+path: String) -> String:
  +relative = Bool.not(String.starts_with(path,"/"))
  +contained = Bool.not(List.contains(~String,~String.eq,String.split(path,'/'),".."))
  Bool.pick(String,Bool.and(relative,contained),path,"")

def before(+start: Nat, +end: Nat, +thread: String, run: String, +other_start: Nat, +other_end: Nat,
    other_thread: String, other_run: String) -> Bool:
  +tie = Bool.and(Nat.is_eq(start,other_start),Nat.is_eq(end,other_end))
  Bool.or(Nat.is_lt(start,other_start),Bool.or(Bool.and(Nat.is_eq(start,other_start),Nat.is_lt(end,other_end)),
    Bool.and(tie,String.is_lt(W.key(thread,run),W.key(other_thread,other_run)))))

def combine(a: Revisit, b: Revisit) -> Revisit:
  match a b:
    case Revisit{repository,path,threads,runs,reads,+thread,+run,+from,+to}
         Revisit{_,_,other_threads,other_runs,other_reads,+other_thread,+other_run,+other_from,+other_to}:
      +later = before(from,to,thread,run,other_from,other_to,other_thread,other_run)
      Revisit{repository,path,Nat.add(threads,other_threads),Nat.add(runs,other_runs),Nat.add(reads,other_reads),
        Bool.pick(String,later,other_thread,thread),Bool.pick(String,later,other_run,run),
        Bool.pick(Nat,later,other_from,from),Bool.pick(Nat,later,other_to,to)}

def insert(found: Map<&2,Revisit> & Revisit, key: String, row: Revisit) -> Map<&2,Revisit>:
  match found:
    case (table,prior): Map.set(&2,Revisit,table,key,combine(prior,row))

def add(table: Map<&2,Revisit>, +row: Revisit) -> Map<&2,Revisit>:
  match row:
    case Revisit{+repo,+path,_,_,_,_,_,_,_}:
      +key = W.key(repo,path)
      insert(Map.get(Revisit,Revisit{repo,path,0n,0n,0n,"","",0n,0n},table,key),key,row)

def collect(reads: List<&2,Reads.ReadTotal>, +repository: String, +thread: String, +table: Map<&2,Revisit>) -> Map<&2,Revisit>:
  match reads:
    case []: table
    case Reads.ReadTotal{run,file,count,from,to} <> tail:
      +path = literal_repository_path(file)
      +next = Bool.pick(Map<&2,Revisit>,W.named(path),
        add(table,Revisit{repository,path,0n,1n,Nat.sub(count,1n),thread,run,from,to}),table)
      collect(tail,repository,thread,next)

def add_threads(rows: List<&2,Revisit>, +table: Map<&2,Revisit>) -> Map<&2,Revisit>:
  match rows:
    case []: table
    case Revisit{repo,path,_,runs,rereads,thread,run,from,to} <> tail:
      add_threads(tail,add(table,Revisit{repo,path,1n,runs,rereads,thread,run,from,to}))

def grouped(rows: List<&2,Reads.ThreadReads>, +table: Map<&2,Revisit>) -> Map<&2,Revisit>:
  match rows:
    case []: table
    case Reads.ThreadReads{_,"",_} <> rest: grouped(rest,table)
    case Reads.ThreadReads{thread,repo,reads} <> rest:
      +per_thread = collect(reads,repo,thread,Map.new(&2,Revisit))
      grouped(rest,add_threads(Map.values(&2,Revisit,per_thread),table))

def recurring(rows: List<&2,Revisit>) -> List<&2,Revisit>:
  match rows:
    case []: []
    case Revisit{_,_,1n,_,_,_,_,_,_} <> tail: recurring(tail)
    case row <> tail: row <> recurring(tail)

def report(rows: List<&2,Reads.ThreadReads>) -> List<&2,Revisit>:
  recurring(Map.values(&2,Revisit,grouped(rows,Map.new(&2,Revisit))))
