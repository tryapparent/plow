import assert from "node:assert/strict";

export function verifyLargeDeviations({ base, baseline, recentAction, contextReceipt, run, transform }) {
  const large = contextReceipt("ff", 3, 900000, "gpt-6.2-astra");
  large.record.sessionId = "session-a";
  large.record.last.cached_input_tokens = 0;
  large.record.cumulative.total_tokens += 750;
  const largeReport = run([...baseline, recentAction, large], base+100-86400000);
  const largeAnomaly = largeReport.summary.anomalies[0];
  assert.equal(largeReport.samples.at(-1).status, "estimated");
  assert.equal(largeAnomaly.observed, 14401500000);
  assert.equal(largeAnomaly.baseline, 310000);
  assert.equal(largeAnomaly.deviationBasisPoints, Math.floor((14401500000 - 310000) * 10000 / 310000));
  const operationReport = transform({
    mode:"transform-operation-spend", traceCutoffMs:base+100, spendCutoffMs:base+100, partial:false,
    evidence:Array.from({length:60}, (_, i) => ({
      operation:"fixture operation", thread:"fixture", span:String(i), start:base+i,
      amount:i < 50 ? 310000 : 14401500000,
    })),
  });
  assert.deepEqual(operationReport.outliers, [{
    operation:"fixture operation", recentTotal:144015000000, priorTotal:15500000,
    increaseBps:Number((144015000000n * 5n - 15500000n) * 10000n / 15500000n),
  }]);
}
