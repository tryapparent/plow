import assert from 'node:assert/strict'

export async function verifySourceReports(dashboard, call, post) {
  const route = dashboard.description?.match(/Source reports targets \(panel (\d+)\)/)
  assert.ok(route, 'The dashboard description identifies the saved Source reports targets')
  const reports = dashboard.panels
    .find(panel => panel.id === Number(route[1]))
  assert.equal(reports.datasource.uid, 'plow-collection-status')
  assert(reports.transformations.some(({ options }) => options.renameByName?.['Value #D'] === 'Records staged'))
  const to = Date.now()
  const healthPayload = JSON.stringify({ from: String(to - 3_600_000), to: String(to), queries: reports.targets })
  const healthPost = { ...post, headers: { ...post.headers, 'content-length': Buffer.byteLength(healthPayload) } }
  let results
  for (let attempt = 0; attempt < 20; attempt++) {
    const response = await call(healthPost, '/app/api/ds/query', healthPayload)
    assert.equal(response.code, 200, response.body.toString())
    results = JSON.parse(response.body).results
    if (results.B.frames.length === 4) break
    await new Promise(resolve => setTimeout(resolve, 500))
  }
  const laneKeys = ref => results[ref].frames.map(frame => {
    const { collector, scope, lane } = frame.schema.fields[1].labels
    assert.ok(collector && scope && lane)
    return JSON.stringify([collector, scope, lane])
  }).sort()
  for (const ref of ['B', 'C', 'D']) assert.deepEqual(laneKeys(ref), laneKeys('A'))
  const samples = (ref, collector = 't3') => Object.fromEntries(results[ref].frames
    .filter(frame => frame.schema.fields[1].labels.collector === collector).map(frame => [
      frame.schema.fields[1].labels.lane, frame.data.values[1][0],
    ]))
  assert.ok(Object.values(samples('A')).every(time => time > to - 3_600_000 && time <= to))
  assert.deepEqual(samples('B'), { backfill: 2, live: 3 })
  assert.equal(samples('C').live, -1)
  assert.deepEqual(samples('D'), { backfill: 0, live: -1 })
  assert.deepEqual(samples('D', 'github'), { backfill: 23, live: 17 })
}
