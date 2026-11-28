import { discover, referenceKey, type LokiEndpoint, type Reference, type Window } from "./loki.ts";

async function submit(origin: string, reference: Reference, deadline: AbortSignal) {
  const url = new URL("/PlowEtl/source/send", origin);
  if (!/^https?:$/.test(url.protocol)) throw Error("Expected an HTTP Restate origin");
  const response = await fetch(url, {
    method: "POST", body: JSON.stringify(reference),
    headers: { "Content-Type": "application/json", "Idempotency-Key": referenceKey(reference) },
    redirect: "error", signal: AbortSignal.any([deadline, AbortSignal.timeout(10_000)]),
  });
  await response.body?.cancel();
  if (!response.ok) throw Error("Restate admission failed with HTTP " + response.status);
}

export async function handoff(input: Window, loki: LokiEndpoint, restateOrigin: string) {
  const { references, partial } = await discover(input, loki);
  const deadline = AbortSignal.timeout(60_000);
  let submitted = 0;
  const admission = async (offset: number) => {
    for (let i = offset; i < references.length && !deadline.aborted; i += 4) {
      const accepted = await submit(restateOrigin, references[i], deadline).then(() => true, () => false);
      if (accepted) submitted++;
    }
  };
  await Promise.all([0, 1, 2, 3].map(admission));
  return { submitted, failures: references.length - submitted, partial };
}

if (import.meta.main) {
  const [startNs, endNs] = process.argv.slice(2);
  const { PLOW_LOKI_ORIGIN: origin, PLOW_LOKI_TENANT: tenant, PLOW_RESTATE_INGRESS: restate } = process.env;
  if (!startNs || !endNs || process.argv.length !== 4 || !origin || !tenant || !restate) {
    console.error("Set PLOW_LOKI_ORIGIN, PLOW_LOKI_TENANT and PLOW_RESTATE_INGRESS. Run node extract/handoff.ts START_NS END_NS.");
    process.exitCode = 1;
  } else {
    try {
      const result = await handoff({ startNs, endNs }, { origin, tenant }, restate);
      console.log(JSON.stringify(result));
      if (result.partial || result.failures) process.exitCode = 1;
    } catch (error) {
      console.error(error instanceof Error ? error.message : "Extract handoff failed");
      process.exitCode = 1;
    }
  }
}
