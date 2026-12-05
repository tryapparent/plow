import type { Evidence } from "../../../extract/loki.ts";

type Receipt = Pick<Evidence, "reference" | "record">;
type RunObservation = [observedMs: unknown, revisionMs: unknown];
type PackedReceipt = Receipt & { runObservations?: RunObservation[] };

// Encode the repeated wire body once. Bend2 still reads every clock pair
// and resolves revisions and disputes at the publication cutoff.
export function packCycleRunReceipts(receipts: Receipt[]): PackedReceipt[] {
  const runs = new Map<string, PackedReceipt>();
  const packed: PackedReceipt[] = [];
  for (const receipt of receipts) {
    if (receipt.reference.labels.plow_source !== "t3_history" || receipt.record.kind !== "t3_activity_run") {
      packed.push(receipt);
      continue;
    }
    const { observedMs, revisionMs, ...body } = receipt.record;
    const key = JSON.stringify(body);
    const first = runs.get(key);
    if (first) {
      (first.runObservations ??= []).push([observedMs, revisionMs]);
    } else {
      const entry = { ...receipt };
      runs.set(key, entry);
      packed.push(entry);
    }
  }
  return packed;
}
