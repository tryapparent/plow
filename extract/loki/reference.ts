import { createHash } from "node:crypto";

export type Reference = { version: 1; labels: Record<string, string>; timestampNs: string; lineSha256: string };

export const sources = new Set(["codex_history", "t3", "t3_history", "t3_file_actions", "github_history", "claude_code_history", "antigravity_history", "pi_history"]);
export const threadObservations = new Set(["t3_thread_observation", "codex_thread_observation"]);

const maxTimestampNs = 9_223_372_036_854_775_807n;

export function object(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

export function timestamp(value: unknown): value is string {
  return typeof value === "string" && /^(0|[1-9][0-9]{0,18})$/.test(value) && BigInt(value) <= maxTimestampNs;
}

export function labels(value: unknown): value is Record<string, string> {
  return object(value) && typeof value.plow_source === "string" && (sources.has(value.plow_source) || threadObservations.has(value.plow_source)) &&
    Object.keys(value).length <= 20 && Object.entries(value).every(([key, item]) =>
      /^[A-Za-z_][A-Za-z0-9_]{0,127}$/.test(key) && typeof item === "string" && item.length <= 2048);
}

export function sha256(value: string) {
  return createHash("sha256").update(value).digest("hex");
}

export function referenceKey(reference: Reference) {
  return sha256(JSON.stringify([reference.version, Object.keys(reference.labels).sort().map(key => [key, reference.labels[key]]),
    reference.timestampNs, reference.lineSha256]));
}

export function validReference(reference: unknown, includeThreadObservations = false): reference is Reference {
  return object(reference) && Object.keys(reference).length === 4 && reference.version === 1 && labels(reference.labels) &&
    (includeThreadObservations || !threadObservations.has(reference.labels.plow_source)) &&
    timestamp(reference.timestampNs) && typeof reference.lineSha256 === "string" && /^[a-f0-9]{64}$/.test(reference.lineSha256);
}
