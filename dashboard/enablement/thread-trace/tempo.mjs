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
def mode($parent; $status):
  [$spans[] | select(.parentSpanId == $parent and attribute("plow.source") == "transform"
    and attribute("plow.source.status") == $status and (.name | endswith(" · estimated")))];
(first($spans[] | select(.name == "Agent run" and any(.attributes[]; .value.stringValue == "fixture:fixture-run"))).spanId) as $run | (one("CI attempt 2").spanId) as $attempt |
(one("CI job · Test and build").spanId) as $job | one("CI step 2") as $step |
[$spans[] | select(attribute("plow.source") == "t3_history" and
  (attribute("plow.evidence.id") | (. // "") | startswith("command-")))] as $commands |
call("call-local").spanId as $codex |
call("call-digest").spanId as $digest_call |
call("command-conditional").spanId as $conditional |
([.batches[].resource.attributes[] | select(.key == "service.name").value.stringValue] | sort == ["Codex","GitHub Actions","T3","Transform"])
and ($commands | length == 9)
and (call("command-linked") | .name == "Command execution · Rust test" and .parentSpanId == $codex and timing(14000; 19000)
  and attribute("plow.command.classification") == "Rust test"
  and attribute("plow.tool.name") == "cargo" and attribute("plow.tool.input") == $linked_input)
and (call("command-a") | .parentSpanId == $run and .name == "Command execution"
  and timing(14000; 55000) and (attribute("plow.tool.input") | contains("nl -ba extract/alloy/config.txt | sed -n")))
and (call("command-b") | .parentSpanId == $run and timing(20000; 48000) and attribute("plow.tool.input") == null)
and (call("command-ambiguous") | .name == "Command execution · Rust build"
  and .parentSpanId == $run and timing(38000; 42000) and attribute("plow.tool.input") == "cargo build")
and (call("command-digest") | .name == "Command execution · Rust check"
  and .parentSpanId == $digest_call and timing(48000; 56000) and attribute("plow.tool.name") == "cargo" and attribute("plow.tool.input") == "cargo check")
and (call("call-digest") | timing(46000; 51000) and attribute("plow.tool.input") == null)
and (call("command-digest-second") | .parentSpanId == $digest_call and timing(49000; 50000)
  and .name == "Command execution · Rust build" and attribute("plow.tool.input") == "cargo build")
and (mode(call("command-sequential").spanId; "estimated_sequential_even_split") | length == 2
  and any(attribute("plow.command.classification") == "Rust test" and timing(16000; 20000) and attribute("plow.tool.name") == "cargo" and attribute("plow.tool.input") == "cargo test")
  and any(timing(20000; 24000) and attribute("plow.tool.name") == "cargo" and attribute("plow.tool.input") == "cargo build"))
and (mode(call("command-parallel").spanId; "estimated_parallel") | length == 2
  and all(timing(25000; 29000) and attribute("plow.command.classification") == "File inspection")
  and any(attribute("plow.tool.name") == "rg" and attribute("plow.tool.input") == "rg -n foo extract/a.ts")
  and any(attribute("plow.tool.name") == "sed" and attribute("plow.tool.input") == $pipeline_tail))
and (call("command-conditional") | .parentSpanId == $run and timing(57000; 61000)
  and attribute("plow.tool.input") == "git status && git diff")
and all($spans[]; .parentSpanId != $conditional)
and ([$spans[] | select(attribute("plow.source") == "codex_history")] | length == 8 and all(.parentSpanId == $run))
and (call("call-local") | attribute("plow.command.classification") == "Rust test" and .name == "Rust test" and timing(12000; 30000)
  and attribute("plow.tool.name") == "exec_command" and attribute("plow.tool.input") == "cargo test")
and (call("call-wait") | .name == "Wait for process output" and timing(32000; 32513)
  and attribute("plow.tool.name") == "exec" and attribute("plow.tool.input") == "write_stdin (empty input)")
and (call("call-named") | .name == "fixture_tool" and attribute("plow.tool.name") == "fixture_tool"
  and attribute("plow.tool.input") == null)
and (call("call-legacy") | attribute("plow.command.classification") == null and .name == "Codex tool call" and attribute("plow.tool.name") == null
  and attribute("plow.tool.input") == null)
and one("CI job · Test and build").parentSpanId == $attempt and $step.parentSpanId == $job
and ($step | .name == "CI step 2 · Rust build" and attribute("plow.command.classification") == "Rust build")
and ($step.startTimeUnixNano | tonumber) == (($start+31000)*1000000)
and ($step.endTimeUnixNano | tonumber) == (($start+60000)*1000000)
and (one("Agent run ended").startTimeUnixNano == one("Agent run ended").endTimeUnixNano)
and ([$spans[] | select(.name == "Human input")] | length == 2 and all(.startTimeUnixNano == .endTimeUnixNano))
and (one("Idle until human input").startTimeUnixNano | tonumber) == (($start+70000)*1000000)
and (one("Idle until human input").endTimeUnixNano | tonumber) == (($start+76000)*1000000)
and (one("Idle until T3 notification").endTimeUnixNano | tonumber) == (($start+85000)*1000000)
and (one("Between runs · trigger unknown").endTimeUnixNano | tonumber) == (($start+96000)*1000000)
and ($step.attributes | any(.key == "plow.source.url" and (.value.stringValue | endswith("/job/733#step:2:1"))))
and (one("Thread ").attributes | any(.key == "plow.evidence.unknown_timing" and .value.stringValue == "1"))
and (one("Thread ").attributes | any(.key == "plow.ci.partial" and .value.stringValue == "true"))
and one("CI step 4").parentSpanId == (first($spans[] | select(.name | endswith("#735"))).spanId)
and ($spans | all(.name | test("CI step [35]|CI attempt 1|734|#81|#92|#93") | not))
`;
const result = spawnSync("jq", ["-e", "--argjson", "start", start,
  "--arg", "linked_input", '/bin/bash -lc "cargo test"',
  "--arg", "pipeline_tail", "sed -n '1,2p'", expression, traceFile], { stdio: "inherit" });
if (result.error) throw result.error;
process.exitCode = result.status ?? 1;
