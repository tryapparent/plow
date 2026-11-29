import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { pathToFileURL } from "node:url";

type List<T> = { $: "Nil" } | { $: "Con"; head: T; tail: List<T> };
function object(value: unknown, field: string): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw Error(`Expected an object for ${field}`);
  }
  return value as Record<string, unknown>;
}

function array<T, R>(list: List<T>, encode: (item: T) => R): R[] {
  const values: R[] = [];
  for (let row = list; row.$ === "Con"; row = row.tail) values.push(encode(row.head));
  return values;
}

function nat(value: unknown): number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0 ? value : 0;
}

type CompileMode = "--compile-transform" | "--compile-overview";

async function compile(directory: string, mode: CompileMode) {
  const { buildPolicies } = await import("../../tooling/bend.ts");
  switch (mode) {
    case "--compile-overview":
      return buildPolicies(directory, [[new URL("../overview/overview-v1.bend", import.meta.url), "overview-v1.mjs"]]);
    case "--compile-transform":
      return buildPolicies(directory, [[new URL("../runtime/transform-v1.bend", import.meta.url), "transform-v1.mjs"]]);
  }
}

function bendList<T>(values: T[]): List<T> {
  return values.reduceRight<List<T>>((tail, head) => ({ $: "Con", head, tail }), { $: "Nil" });
}

function wire(value: unknown, depth = 0): object {
  if (value === null || depth > 32) return { $: "NullValue" };
  if (typeof value === "string") return { $: "StringValue", text: value };
  if (typeof value === "number") return { $: "NumericValue", number: String(value) };
  if (typeof value === "boolean") return { $: "BoolValue", value };
  if (Array.isArray(value)) return { $: "ArrayValue", items: bendList(value.map(item => wire(item, depth + 1))) };
  return { $: "ObjectValue", fields: bendList(Object.entries(value as object).map(([key, item]) =>
    ({ $: "Field", key, value: wire(item, depth + 1) }))) };
}

async function etl(request: Record<string, unknown>, module: string, entry: "transform_v1" | "overview_v1") {
  if (!Array.isArray(request.evidence)) throw Error("Expected an evidence array");
  const { default: policy } = await import(pathToFileURL(module).href);
  const rows = bendList(request.evidence.map(row => ({ $: "InputRow", encoded: JSON.stringify(row), value: wire(row) })));
  const report = policy[entry](String(nat(request.cutoffMs)), request.partial === true, rows);
  if (report.$ === "Rejected") throw Error("Invalid Transform cutoff");
  process.stdout.write(JSON.stringify(report, serialize) + "\n");
}

function serialize(key: string, value: any) {
  if (key === "$") return undefined;
  if (typeof value === "bigint") return JSON.rawJSON(String(value));
  if (value?.$ === "Decimal") return JSON.rawJSON(value.number);
  if (value?.$ === "None") return null;
  if (value?.$ === "Some") return serialize(key, value.value);
  if (value?.$ === "Con" || value?.$ === "Nil") return array(value, row => row);
  return value;
}

async function main() {
  const [mode, directory, ...extra] = process.argv.slice(2);
  if ((mode === "--compile-transform" || mode === "--compile-overview") && directory && !extra.length) {
    await compile(directory, mode);
    return;
  }
  if (mode !== undefined) throw Error("Expected --compile-transform DIRECTORY, --compile-overview DIRECTORY or a JSON request on stdin");
  const request = object(JSON.parse(readFileSync(0, "utf8")), "request");
  if (request.mode !== "transform-v1" && request.mode !== "transform-overview-v1") {
    throw Error("Expected transform-v1 or transform-overview-v1 mode");
  }
  const overview = request.mode === "transform-overview-v1";
  const configured = overview ? process.env.PLOW_OVERVIEW_MODULE : process.env.PLOW_TRANSFORM_MODULE;
  const scratch = configured ? undefined : mkdtempSync("/tmp/apparent-dev-plow-policy-");
  try {
    const compileMode = overview ? "--compile-overview" : "--compile-transform";
    const module = scratch ? (await compile(scratch, compileMode))[0] : configured!;
    await etl(request, module, overview ? "overview_v1" : "transform_v1");
  } finally {
    if (scratch) rmSync(scratch, { recursive: true, force: true });
  }
}

try {
  await main();
} catch (error) {
  process.stderr.write(`${error instanceof Error ? error.message : String(error)}\n`);
  process.exitCode = 1;
}
