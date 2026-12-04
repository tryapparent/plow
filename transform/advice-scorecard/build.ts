import { buildPolicies } from "../../platform/enablement/bend/compiler.ts";

const directory = process.argv[2];
if (!directory || process.argv.length !== 3) {
  throw Error("Usage: node transform/advice-scorecard/build.ts EXISTING_OUTPUT_DIRECTORY");
}
await buildPolicies(directory, [
  [new URL("./main.bend", import.meta.url), "advice-scorecard"],
  [new URL("./session-report.bend", import.meta.url), "session-advice-scorecard"],
  [new URL("./git-envelope.bend", import.meta.url), "git-envelope-scorecard"],
  [new URL("./run-timeline/main.bend", import.meta.url), "run-timeline-scorecard"],
  [new URL("./inspection-batch/main.bend", import.meta.url), "inspection-batch-scorecard"],
  [new URL("./spend-envelope/main.bend", import.meta.url), "spend-envelope-scorecard"],
  [new URL("./portfolio/main.bend", import.meta.url), "prediction-portfolio"],
], undefined, true);
