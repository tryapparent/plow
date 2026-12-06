import { readNativeMergeDispatch, type NativeMergeIdentity } from "../../../extract/harness/codex/source/dispatch/index.ts";
import type { LokiEndpoint } from "../../../extract/loki.ts";
import { transformNativeMergeRecovery } from "../stages.ts";

export async function recoverNativeMergeDispatch(identity: NativeMergeIdentity,
    windowStartMs: number, cutoffMs: number, endpoint: LokiEndpoint) {
  const window = { startNs: String(BigInt(windowStartMs) * 1_000_000n), endNs: String(BigInt(cutoffMs + 1) * 1_000_000n) };
  const result = await readNativeMergeDispatch({ ...window, ...identity }, endpoint)
    .catch(() => ({ evidence: [], partial: true }));
  return transformNativeMergeRecovery({ ...identity, windowStartMs, cutoffMs, ...result });
}
