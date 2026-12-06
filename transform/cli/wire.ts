export type List<T> = { $: "Nil" } | { $: "Con"; head: T; tail: List<T> };

export function bendList<T>(values: T[]): List<T> {
  return values.reduceRight<List<T>>((tail, head) => ({ $: "Con", head, tail }), { $: "Nil" });
}

export function wire(value: unknown, depth = 0): object {
  if (value === null || depth > 32) return { $: "NullValue" };
  if (typeof value === "string") return { $: "StringValue", text: value };
  if (typeof value === "number") return { $: "NumericValue", number: String(value) };
  if (typeof value === "boolean") return { $: "BoolValue", value };
  if (Array.isArray(value)) return { $: "ArrayValue", items: bendList(value.map(item => wire(item, depth + 1))) };
  return { $: "ObjectValue", fields: bendList(Object.entries(value as object).map(([key, item]) =>
    ({ $: "Field", key, value: wire(item, depth + 1) }))) };
}
