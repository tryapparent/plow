import Base
import ./activity-spans.bend as S

def lane(record: S.Evidence, +lo: Nat, +hi: Nat, +tail: List<&2,S.Thread>) -> List<&2,S.Thread>:
  match record:
    case S.Evidence{_,"github_actions_job",_,_,run,_,_,+status,_,_,_,created,+start,end,repo,attempt,_,job}:
      +id = String.concat(["Job ",job," · ",repo," #",run,"/",attempt])
      +execute = Bool.pick(String,Bool.or(String.eq(status,"failure"),String.eq(status,"timed_out")),"Job failed","Job execution")
      +spans = S.clip(S.span(created,start,"CI","Job queue","",S.span(start,end,"CI",execute,"",[])),lo,hi)
      Bool.pick(List<&2,S.Thread>,Nat.is_gt(List.length(&2,S.Span,spans),0n),S.Thread{id,spans} <> tail,tail)
    case _: tail

def lanes(rows: List<&2,S.Evidence>, +from: Nat,+to: Nat, result: List<&2,S.Thread>) -> List<&2,S.Thread>:
  match rows:
    case []: List.reverse(&2,S.Thread,result)
    case head <> rest: lanes(rest,from,to,lane(head,from,to,result))

def timeline(rows: List<&2,S.Evidence>, from: Nat,to: Nat) -> List<&2,S.Thread>:
  lanes(rows,from,to,[])
