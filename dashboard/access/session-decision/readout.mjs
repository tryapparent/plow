import { readFileSync } from 'node:fs'

const template = readFileSync(new URL('./query.sql', import.meta.url), 'utf8')
const maximumWindow = 48 * 60 * 60 * 1000
const threadKey = /^[a-zA-Z0-9._:%-]{1,256}$/
const repositoryKey = /^[a-zA-Z0-9._-]+\/[a-zA-Z0-9._-]+$/

export function sessionQuery(params) {
  const threads = params.getAll('thread')
  const repository = params.get('repository')
  const comparison = params.get('preceding')
  const preceding = comparison ?? '50'
  const start = params.get('from')
  const end = params.get('to')
  const from = Number(start)
  const to = Number(end)
  if (params.size !== threads.length + 2 + Number(repository !== null) + Number(comparison !== null) ||
      (comparison !== null && (repository === null || !['50', '100', '500', 'all'].includes(comparison))) ||
      threads.length === 0 || threads.length > 4 || new Set(threads).size !== threads.length ||
      threads.some(thread => !threadKey.test(thread)) ||
      (repository !== null && (repository.length > 140 || !repositoryKey.test(repository))) ||
      !/^\d{13}$/.test(start ?? '') || !/^\d{13}$/.test(end ?? '') ||
      to <= from || to - from > maximumWindow) return null

  // Validated keys exclude SQL quoting and Grafana interpolation characters.
  return {
    from, to, repository: repository?.toLowerCase() ?? null, threads,
    sql: template.replace('__FROM__', start).replace('__TO__', end)
      .replace('__REPOSITORY__', repository === null ? 'NULL' : "'" + repository.toLowerCase() + "'")
      .replace('__PRECEDING__', "'" + preceding + "'")
      .replace('__THREADS__', threads.map(thread => "('" + thread + "')").join(', ')),
  }
}

const list = rows => rows.reduceRight((tail, head) => ({ $: 'Con', head, tail }), { $: 'Nil' })
function array(rows) {
  const values = []
  for (let node = rows; node.$ === 'Con'; node = node.tail) values.push(node.head)
  return values
}

function waterfall(thread, from, to) {
  const params = new URLSearchParams({ 'var-thread': thread, from: String(from), to: String(to) })
  return 'https://plow.tryapparent.com/app/d/plow-thread-details/thread-details?' + params
}

export function sessionReadout(policy, request, evidence) {
  const { from, to, repository, threads } = request
  const { trace, sessions, slice_limit_reached, run_limit_reached, repository_score } = evidence
  const publication = {
    $: 'Trace', start: trace?.window_start_ms ?? 0, cutoff: trace?.cutoff_ms ?? 0,
    partial: trace?.partial !== false, ci_partial: trace?.ci_partial !== false,
    diagnostics: trace?.diagnostics_available === true, conflicts: trace?.revision_conflicts ?? 0,
    capped: slice_limit_reached || run_limit_reached,
  }
  const inputs = sessions.map(session => ({
    $: 'Session',
    scope: session.scope_status,
    unknown: session.unknown_timing_in_trace ?? 0,
    bounded_gaps: session.timing_gap_windows != null,
    gaps: list((session.timing_gap_windows ?? []).map(gap => ({
      $: 'GapWindow', start: gap.fromMs, end: gap.toMs,
    }))),
    runs: list((session.runs ?? []).map(run => ({
      $: 'Run', status: run.status, start: run.start_ms, end: run.end_ms,
    }))),
    delivered: Boolean(session.merges?.length),
    slices: list((session.slices ?? []).map(slice => ({
      $: 'Slice', kind: slice.classification, start: slice.start_ms, end: slice.end_ms, pull: slice.pull ?? '',
    }))),
  }))
  const basisPoints = value => Number.isInteger(value) && value >= 0 && value <= 10000
  const score = basisPoints(repository_score?.plant_bps) && basisPoints(repository_score?.quality_bps)
    ? { $: 'Some', value: { $: 'Score', plant: repository_score.plant_bps, quality: repository_score.quality_bps } }
    : { $: 'None' }
  const { $: _readout, decision: { $: _decision, ...decision }, pull_urls, complete, ...summary } =
    policy.decide(list(inputs), from, to, publication, threads.length, score)
  return {
    ...decision, ...summary, from_ms: from, to_ms: to, repository, requested_sessions: threads.length,
    repository_score,
    coverage: { trace, complete, slice_limit_reached, run_limit_reached },
    pr_wait_receipts: array(pull_urls),
    sessions: sessions.map(({ slices: _slices, timing_gap_windows: _windows, merges, thread_key, ...session }) => ({
      thread_key, ...session,
      waterfall_url: session.runs ? waterfall(thread_key, from, to) : null,
      merges: (merges ?? []).map(merge => ({
        ...merge, url: 'https://github.com/' + merge.repository + '/pull/' + merge.pr_number,
      })),
    })),
  }
}
