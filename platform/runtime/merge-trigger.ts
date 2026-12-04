import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import * as restate from "@restatedev/restate-sdk";
import { transformMergeTrigger, type MergeTriggerScan } from "./stages.ts";

type State = { cutoffMs: number; seen: MergeTriggerScan["samples"]; remainder: string[] };
type Target = { repository: string; enabledAtMs: number; url: string };
type Batch = { repository: string; enabledAtMs: number; pullRequests: string[]; sendBeforeMs: number; passedPlantGate?: true };

export function mergeTriggerTargets(): Target[] {
  const path = process.env.PLOW_MERGE_TRIGGER_FILE;
  if (!path) return [];
  let value: string;
  try { value = readFileSync(path, "utf8"); }
  catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return [];
    throw Error("Unable to read the merge trigger configuration");
  }
  try {
    const config = JSON.parse(value) as Target | Target[];
    const targets = Array.isArray(config) ? config : [config];
    const repositories = new Set<string>();
    for (const { repository, enabledAtMs, url } of targets) {
      const endpoint = new URL(url);
      if (typeof repository !== "string" || !/^[a-z0-9_.-]+\/[a-z0-9_.-]+$/.test(repository) ||
          repositories.has(repository) || !Number.isSafeInteger(enabledAtMs) || enabledAtMs <= 0 ||
          endpoint.protocol !== "https:" || endpoint.username || endpoint.password) throw Error();
      repositories.add(repository);
    }
    return targets;
  } catch {
    throw Error("Invalid merge trigger configuration");
  }
}

export const mergeTrigger = restate.object({
  name: "PlowMergeTrigger",
  handlers: {
    async observe(ctx: restate.ObjectContext, request: MergeTriggerScan) {
      const { repository, enabledAtMs, start, cutoff } = request;
      const previous = await ctx.get<State>("merges");
      if (cutoff <= (previous?.cutoffMs ?? enabledAtMs)) return;
      if (start > (previous?.cutoffMs ?? enabledAtMs)) {
        throw new restate.TerminalError("Merge coverage gap exceeds the publication window");
      }

      const { seen, remainder, batches } = await ctx.run("batch-merged-pull-requests", () =>
        transformMergeTrigger(request, { seen: previous?.seen ?? [], remainder: previous?.remainder ?? [] }));
      ctx.set("merges", { cutoffMs: cutoff, seen, remainder });

      const sendBeforeMs = await ctx.date.now() + 24 * 60 * 60 * 1000;
      // Older observations may have journaled batches before the score gate existed.
      if (request.scoreCovered !== true) return;
      for (const pullRequests of batches) {
        const batchId = createHash("sha256").update(JSON.stringify([repository, enabledAtMs, pullRequests])).digest("hex");
        ctx.objectSendClient(mergeBatch, batchId).deliver({ repository, enabledAtMs, pullRequests, sendBeforeMs, passedPlantGate: true });
      }
    },
  },
});

export const mergeBatch = restate.object({
  name: "PlowMergeBatch",
  handlers: {
    async deliver(ctx: restate.ObjectContext, batch: Batch) {
      if (batch.passedPlantGate !== true) return;
      if (await ctx.get("receipt")) return;
      const receipt = await ctx.run("send-t3-webhook", async () => {
        if (Date.now() >= batch.sendBeforeMs) {
          // T3's replay keys expire. Stop retrying well inside that window.
          throw new restate.TerminalError("T3 webhook delivery window expired");
        }
        const target = mergeTriggerTargets().find(({ repository, enabledAtMs }) =>
          repository === batch.repository && enabledAtMs === batch.enabledAtMs);
        if (!target) {
          throw Error("Merge trigger destination unavailable");
        }
        let response: Response;
        try {
          response = await fetch(target.url, {
            method: "POST",
            headers: { "content-type": "application/json" },
            body: JSON.stringify({ repository: batch.repository, batchId: ctx.key, pullRequests: batch.pullRequests.join(", ") }),
            redirect: "error", signal: AbortSignal.timeout(10_000),
          });
        } catch {
          throw Error("T3 webhook request failed");
        }
        // T3 Connect can strip the server's outcome header. In that case the
        // delivery ID confirms relay admission only.
        const outcome = response.headers.get("x-t3-hook-outcome") ?? "admitted";
        const result = await response.json().catch(() => null);
        if (response.status !== 202 || !["accepted", "duplicate", "admitted"].includes(outcome) ||
            typeof result?.deliveryId !== "string") {
          throw Error(`T3 webhook did not accept the batch (HTTP ${response.status})`);
        }
        return { outcome, deliveryId: result.deliveryId as string };
      }, { initialRetryInterval: 30_000, maxRetryInterval: 30 * 60 * 1000, maxRetryDuration: 24 * 60 * 60 * 1000 });
      ctx.set("receipt", receipt);
    },
  },
});
