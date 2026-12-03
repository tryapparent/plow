import Base
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as Json
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes
import ../evidence.bend as E

type Step is Data:
  Step{number: U32, label: String, status: String, conclusion: String, start: Nat, end: Nat, nativeOutcome: String, nativeElapsed: Nat}

type Job is Data:
  Job{id: String, label: String, status: String, conclusion: String, created: Nat, start: Nat, end: Nat, steps: List<&2,Step>}

def job_label(label: String) -> String:
  match label:
    case "verify": "verify"
    case "extract / extract": "extract"
    case "transform / transform": "transform"
    case "load / load": "load"
    case "dashboard / dashboard": "dashboard"
    case "platform / platform": "platform"
    case "platform / grafana-integration": "grafana-integration"
    case "platform / worker-policies": "worker-policies"
    case "platform / telemetry": "telemetry"
    case "public / verify": "public"
    case "extract": "extract"
    case "transform": "transform"
    case "load": "load"
    case "dashboard": "dashboard"
    case "platform": "platform"
    case "public": "public"
    case _: "Other jobs"

def step_label(label: String) -> String:
  match label:
    case "Run bash extract/enablement/verify.sh": "Extract verification"
    case "Run bash transform/enablement/verify.sh": "Transform verification"
    case "Run bash load/enablement/verify.sh": "Load verification"
    case "Run bash dashboard/enablement/verify.sh": "Dashboard verification"
    case "Run bash platform/enablement/verify.sh": "Platform verification"
    case "Run bash platform/enablement/grafana.sh": "Grafana integration"
    case "Prepare Platform worker policies": "Worker policy preparation"
    case "Run bash platform/enablement/verification/telemetry.sh": "Telemetry verification"
    case "Run bash public/enablement/verify.sh": "Public verification"
    case "Set up job": "Runner setup"
    case "Run npm ci --ignore-scripts": "Install dependencies"
    case "Run npm run hooks:install": "Install repository hooks"
    case "Run if [[ \"$PLOW_VERIFY_BASE\" == 0000000000000000000000000000000000000000 ]]; then": "Repository checks and scope selection"
    case "Run npm run test:hooks": "Hook tests"
    case _: ""

def native_compile_step(job: String, step: String) -> Bool:
  match job step:
    case "platform / platform" "Run bash platform/enablement/verify.sh": True{}
    case "platform / grafana-integration" "Run bash platform/enablement/grafana.sh": True{}
    case "platform / worker-policies" "Prepare Platform worker policies": True{}
    case _ _: False{}

def step_field(known: Bool, label: String, +number: Nat, start: Nat, +finish: Nat, status: String, +outcome: String, native_outcome: String, native_elapsed: Nat,
    rest: List<&1,Bytes.Bytes & Json.Val>) -> List<&1,Bytes.Bytes & Json.Val>:
  match known:
    case False{}: rest
    case True{}:
      +done = E.terminal(status)
      +begin = E.known_clock(Bool.not(String.eq(outcome,"skipped")),start)
      (Json.utf8(Nat.show(number)),Json.Obj{[
        E.string("name",label),E.optional("conclusion",E.source_conclusion(outcome,done)),
        E.clock("startedMs",begin),E.clock("completedMs",E.known_clock(Bool.and(done,E.ordered(begin,finish)),finish)),
        E.optional("nativeCompileOutcome",native_outcome),E.clock("nativeCompileElapsedMs",native_elapsed)
      ]}) <> rest

def steps(items: List<&2,Step>) -> List<&1,Bytes.Bytes & Json.Val>:
  match items:
    case []: []
    case Step{number,label,status,conclusion,start,end,native_outcome,native_elapsed} <> tail:
      +reviewed = step_label(label)
      +key = U32.to_nat(number)
      step_field(Bool.and(E.bounded(reviewed,64n),Nat.is_gt(key,0n)),reviewed,key,start,end,status,conclusion,native_outcome,native_elapsed,steps(tail))

def jobs(items: List<&2,Job>) -> List<&1,Bytes.Bytes & Json.Val>:
  match items:
    case []: []
    case Job{id,label,status,conclusion,created,start,end,items} <> tail:
      (Json.utf8(id),Json.Obj{[
        E.string("name",job_label(label)),E.optional("conclusion",E.source_conclusion(conclusion,E.terminal(status))),
        E.clock("createdMs",created),E.clock("startedMs",start),E.clock("completedMs",end),
        (Json.utf8("steps"),Json.Obj{steps(items)})
      ]}) <> jobs(tail)
