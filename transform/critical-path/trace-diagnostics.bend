import Base
import ../thread-trace.bend as Trace
import ../activity-spans.bend as S
import ../runtime/file-reads.bend as Reads
import ../runtime/repository-revisits.bend as Revisit

type Gap is Data:
  Gap{source: String, reason: String, fromMs: Nat, toMs: Nat}

type State is Data:
  State{available: Bool, reverseGaps: List<&2,Gap>}

type Diagnostics is Data:
  Diagnostics{inputAvailable: Bool, inputGaps: List<&2,Gap>, revisionConflicts: Nat}

type Report is Data:
  Report{publication: Trace.Publication, diagnostics: Diagnostics, fileReads: List<&2,Reads.ThreadReads>, repositoryRevisits: List<&2,Revisit.Revisit>}

def start() -> State:
  State{True{},[]}

def accept(state: State, batch: Maybe<&2,List<&2,Gap>>) -> State:
  match state batch:
    case State{available,prior} Some{gaps}: State{available,S.reverse_onto(~Gap,gaps,prior)}
    case State{_,prior} None{}: State{False{},prior}

def finish(+publication: Trace.Publication, state: State, conflicts: Nat) -> Report:
  match state:
    case State{available,reversed}:
      +reads = Reads.publication(publication)
      Report{publication,Diagnostics{available,List.reverse(&2,Gap,reversed),conflicts},reads,Revisit.report(publication,reads)}
