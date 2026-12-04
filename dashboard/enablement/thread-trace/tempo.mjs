import { spawnSync } from "node:child_process";

const [start, traceFile] = process.argv.slice(2);
const expression = String.raw`
[.batches[].scopeSpans[].spans[]] as $spans |
def one($prefix): first($spans[] | select(.name | startswith($prefix)));
def attribute($key): first(.attributes[]? | select(.key == $key) | .value.stringValue) // null;
def call($id): first($spans[] | select(attribute("plow.evidence.id") == $id and attribute("plow.source") != "transform"));
def timing($requested; $completed):
  (.startTimeUnixNano | tonumber) == (($start+$requested)*1000000)
  and (.endTimeUnixNano | tonumber) == (($start+$completed)*1000000);
(first($spans[] | select(.name == "Agent run" and any(.attributes[]; .value.stringValue == "fixture:fixture-run"))).spanId) as $run | (one("CI attempt 2").spanId) as $attempt |
(one("CI job · Test and build").spanId) as $job | one("CI step 2") as $step |
call("call-digest") as $exec |
([.batches[].resource.attributes[] | select(.key == "service.name").value.stringValue] | sort == ["Codex","GitHub Actions","T3","Transform"])
and all($spans[]; (attribute("plow.evidence.id") // "" | startswith("command-") | not)
  and attribute("plow.evidence.id") != "t3-function-call")
and ([$spans[] | select(attribute("plow.evidence.id") == "call-digest")] | length == 1)
and all($spans[]; .parentSpanId != $exec.spanId)
and all($spans[]; .name != "T3 admission wait" and attribute("plow.activity.classification") != "admission_wait")
and ($exec | .name == "Shell command · preview unavailable" and timing(46000; 46037)
  and attribute("plow.tool.name") == "exec" and attribute("plow.tool.input") == "Wrapper details: Shell command · preview unavailable"
  and attribute("plow.command.classification") == null)
and all($spans[]; (attribute("plow.evidence.id") // "" | endswith("-clock") | not))
and ([$spans[] | select(attribute("plow.source") == "codex_history")] | length == 9 and all(.parentSpanId == $run))
and (call("call-local") | attribute("plow.command.classification") == "Rust test" and .name == "Rust test" and timing(12000; 30000)
  and attribute("plow.tool.name") == "exec_command" and attribute("plow.tool.input") == "cargo test")
and (call("call-max-preview") | timing(36000; 36031) and (attribute("plow.tool.input") | length == 1038))
and (call("call-mismatch") | timing(11000; 31000) and attribute("plow.tool.input") == null)
and (call("call-wait") | .name == "Wait for process output" and timing(32000; 32513)
  and attribute("plow.tool.name") == "exec" and attribute("plow.tool.input") == "write_stdin (empty input)"
  and attribute("plow.activity.classification") == "process_wait" and attribute("plow.command.classification") == null
  and attribute("plow.timing.basis") == "Codex request to result. Process runtime is unknown."
  and (attribute("plow.evidence.query") | fromjson | .queries[0].datasource.uid) == "plow-source-evidence")
and ([$spans[] | select(attribute("plow.evidence.query") != null) | attribute("plow.evidence.id")] | sort == ["call-named","call-wait"])
and (call("call-named") | .name == "fixture_tool" and attribute("plow.tool.name") == "fixture_tool"
  and timing(33000; 34000) and attribute("plow.activity.classification") == "tool_call"
  and attribute("plow.timing.basis") == "Elapsed time from Codex tool request to result."
  and attribute("plow.tool.input") == null)
and (call("call-legacy/opaque") | attribute("plow.command.classification") == null and .name == "Codex tool call" and attribute("plow.tool.name") == null
  and attribute("plow.tool.input") == null and attribute("plow.evidence.query") == null
  and timing(35000; 36000) and attribute("plow.timing.basis") == "Elapsed time from Codex tool request to result.")
and one("CI job · Test and build").parentSpanId == $attempt and $step.parentSpanId == $job
and ($step | .name == "CI step 2 · Rust build" and attribute("plow.command.classification") == "Rust build")
and (one("Build and test") as $named | $named.parentSpanId == $job
  and ($named | timing(61000; 81000)
    and attribute("plow.tool.input") == "cargo build; cargo test | cat"
    and attribute("plow.source.status") == "success"
    and attribute("plow.github.step.number") == "6"
    and attribute("plow.timing.method") == "github_step_clock")
  and ([ $spans[] | select(.parentSpanId == $named.spanId) ] | length) == 3
  and (one("Rust build · estimated") | timing(61000; 71000)
    and attribute("plow.timing.method") == "estimated_sequential_even_split"
    and attribute("plow.command.classification") == "Rust build"
    and attribute("plow.tool.input") == "cargo build")
  and (one("Rust test · estimated") | timing(71000; 81000)
    and attribute("plow.timing.method") == "estimated_parallel_in_even_split"
    and attribute("plow.command.classification") == "Rust test"
    and attribute("plow.github.step.number") == "6"
    and attribute("plow.source.status") == null)
  and (one("File inspection · estimated") | timing(71000; 81000)
    and attribute("plow.tool.name") == "cat"))
and ($step.startTimeUnixNano | tonumber) == (($start+31000)*1000000)
and ($step.endTimeUnixNano | tonumber) == (($start+60000)*1000000)
and (one("Agent run ended").startTimeUnixNano == one("Agent run ended").endTimeUnixNano)
and ([$spans[] | select(.name == "Human input")] | length == 2 and all(.startTimeUnixNano == .endTimeUnixNano))
and (one("Idle until human input").startTimeUnixNano | tonumber) == (($start+70000)*1000000)
and (one("Idle until human input").endTimeUnixNano | tonumber) == (($start+76000)*1000000)
and (one("Idle until T3 notification").endTimeUnixNano | tonumber) == (($start+85000)*1000000)
and (one("Between runs · trigger unknown").endTimeUnixNano | tonumber) == (($start+96000)*1000000)
and ($step.attributes | any(.key == "plow.source.url" and (.value.stringValue | endswith("/job/733#step:2:1"))))
and (one("Thread ").attributes | any(.key == "plow.evidence.unknown_timing" and .value.stringValue == "2"))
and (one("Thread ").attributes | any(.key == "plow.ci.partial" and .value.stringValue == "true"))
and one("CI step 4").parentSpanId == (first($spans[] | select(.name | endswith("#735"))).spanId)
and ($spans | all(.name | test("CI step [35]|CI attempt 1|734|#81|#92|#93") | not))
and (one("Idle until human input") |
  attribute("plow.activity.classification") == "human_wait" and attribute("plow.command.classification") == null)
and (call("call-local") | attribute("plow.activity.classification") == "command_execution"
  and attribute("plow.command.classification") == "Rust test")
and (first($spans[] | select(.name == "Agent run")) | attribute("plow.activity.classification") == "model_call")
and (one("Thread activity") | attribute("plow.activity.classification") == null)
`;
const result = spawnSync("jq", ["-e", "--argjson", "start", start,
  expression, traceFile], { stdio: "inherit" });
if (result.error) throw result.error;
process.exitCode = result.status ?? 1;
