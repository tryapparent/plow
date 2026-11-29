import assert from 'node:assert/strict'

export async function verifySourceReports(dashboard, call, post) {
  const reports = dashboard.panels
    .find(panel => panel.datasource?.uid === 'plow-collection-status')
  assert(reports.transformations.some(({ options }) => options.renameByName?.['Value #D'] === 'Records staged'))
  const queries = reports.targets.map(query => ({ ...query, expr: query.expr.replace('$__range', '1h') }))
  const healthPayload = JSON.stringify({ from: 'now-1h', to: 'now', queries })
  const healthPost = { ...post, headers: { ...post.headers, 'content-length': Buffer.byteLength(healthPayload) } }
  let results
  for (let attempt = 0; attempt < 20; attempt++) {
    const response = await call(healthPost, '/app/api/ds/query', healthPayload)
    assert.equal(response.code, 200, response.body.toString())
    results = JSON.parse(response.body).results
    if (results.B.frames.length === 4) break
    await new Promise(resolve => setTimeout(resolve, 500))
  }
  const samples = (ref, collector = 't3') => Object.fromEntries(results[ref].frames
    .filter(frame => frame.schema.fields[1].labels.collector === collector).map(frame => [
      frame.schema.fields[1].labels.lane, frame.data.values[1][0],
    ]))
  assert.deepEqual(samples('B'), { backfill: 2, live: 3 })
  assert.equal(samples('C').live, -1)
  assert.deepEqual(samples('D'), { backfill: 0, live: -1 })
  assert.deepEqual(samples('D', 'github'), { backfill: 23, live: 17 })
}
