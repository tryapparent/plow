// The Grafana panels use DOM chart marks so exact evidence stays keyboard reachable.
const styles = `
  .plow-chart { width:100%; min-width:0; max-height:100%; overflow:auto; padding:2px 6px 6px; }
  .plow-chart * { box-sizing:border-box; }
  .plow-chart a { color:inherit; text-decoration:underline; text-underline-offset:3px; }
  .plow-chart a:focus-visible { outline:2px solid currentColor; outline-offset:2px; }
  .plow-chart p { margin:0; overflow-wrap:anywhere; }
  .plow-chart-row { margin:0 0 9px; }
  .plow-chart-caption { display:flex; flex-wrap:wrap; justify-content:space-between; gap:0 8px; line-height:1.35; }
  .plow-chart-caption > :first-child { overflow-wrap:anywhere; }
  .plow-chart-value { white-space:nowrap; font-variant-numeric:tabular-nums; }
  .plow-chart-context { color:inherit; opacity:.88; font-size:12px; line-height:1.45; }
  .plow-chart-track { height:7px; border-radius:2px; background:rgba(163,179,149,.17); margin:4px 0 2px; }
  .plow-chart-bar { display:block; height:100%; border-radius:2px; background:#A3B395; }
  .plow-chart-recent { background:#80A764; }
  .plow-chart-anomaly { background:#92A5D5; }
  .plow-chart-empty { padding-top:5px; }
`;

const integer = new Intl.NumberFormat('en');
const dollars = new Intl.NumberFormat('en', { style: 'currency', currency: 'USD', maximumFractionDigits: 9 });
const percent = new Intl.NumberFormat('en', { style: 'percent', maximumFractionDigits: 1 });
// Cap the displayed ranks without truncating the saved Viewer and MCP frames.
const rankedRowLimit = 3;
const fromGrafana = frames => frames.flatMap(({ fields, length }) =>
  Array.from({ length }, (_, index) => Object.fromEntries(fields.map(({ name, values }) => [name, values[index]]))));
const measured = value => typeof value === 'number' && Number.isFinite(value) && value >= 0;
const limit = values => Math.max(0, ...values.filter(measured));
const text = (value, fallback = 'Unknown') => value == null || value === '' ? fallback : String(value);

function duration(ms) {
  if (!measured(ms)) return 'Duration unknown';
  if (ms < 1000) return `${integer.format(ms)} ms`;
  const seconds = Math.round(ms / 1000);
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor(seconds / 60) % 60;
  return [hours && `${hours}h`, (hours || minutes) && `${minutes}m`, `${seconds % 60}s`].filter(Boolean).join(' ');
}

function element(tag, label, className) {
  const node = document.createElement(tag);
  if (label != null) node.textContent = label;
  if (className) node.className = className;
  return node;
}

function label(value, href) {
  const node = element(href ? 'a' : 'span', value);
  if (href) node.href = href;
  return node;
}

function localLink(value, dashboard) {
  return typeof value === 'string' && value.startsWith(`d/${dashboard}/`) ? value : null;
}

function threadLink({ _thread, _from, _to }, run) {
  if (!_thread || !measured(_from) || !measured(_to)) return null;
  const params = new URLSearchParams({
    'var-thread': _thread,
    from: String(Math.floor(_from / 1000) * 1000),
    to: String((Math.floor(_to / 1000) + 1) * 1000),
  });
  if (run) params.set('var-run', `${_thread}|${run}`);
  return `d/plow-thread-details/plow-thread-details?${params}`;
}

function mark(parent, { title, value, detail, href, tone }, maximum) {
  const row = element('div', null, 'plow-chart-row');
  const caption = element('div', null, 'plow-chart-caption');
  caption.append(label(title, href), element('span', detail, 'plow-chart-value'));
  row.append(caption);
  if (measured(value)) {
    const track = element('div', null, 'plow-chart-track');
    const bar = element('span', null, `plow-chart-bar ${tone ?? ''}`);
    track.setAttribute('aria-hidden', 'true');
    bar.style.width = `${maximum ? value / maximum * 100 : 0}%`;
    track.append(bar);
    row.append(track);
  }
  parent.append(row);
  return row;
}

function context(parent, content) {
  if (content) parent.append(element('p', content, 'plow-chart-context'));
}

function empty(root, title, detail) {
  root.append(element('p', title, 'plow-chart-empty'));
  context(root, detail);
}

function repeatedOperations(root, rows) {
  const repeated = rows.filter(row => row.PRs >= 2).slice(0, rankedRowLimit);
  const maximum = limit(repeated.map(row => row['Credited time']));
  for (const row of repeated) {
    const value = row['Credited time'];
    const item = mark(root, { title: row.Operation, value, href: threadLink(row), detail: duration(value) }, maximum);
    context(item, `${integer.format(row.PRs)} merged PRs`);
  }
  if (!repeated.length) empty(root, 'No operation with measured time on two selected PRs');
}

function regressions(root, rows, format) {
  const displayed = rows.slice(0, rankedRowLimit);
  const maximum = limit(displayed.map(row => row.Increase));
  for (const row of displayed) {
    const coverage = `${row['Recent PRs']} recent · ${row['Prior PRs']} preceding PRs with complete evidence`;
    if (!measured(row.Increase)) {
      empty(root, row.Operation, coverage);
      continue;
    }
    const before = row['Prior mean'];
    const change = before > 0 ? `+${percent.format(row.Increase / before)}` : 'New';
    const item = mark(root, { title: row.Operation, value: row.Increase, href: threadLink(row),
      detail: change, tone: 'plow-chart-anomaly' }, maximum);
    context(item, `${format(row['Recent mean'])} recent · ${format(before)} preceding per PR`);
    context(item, coverage);
  }
}

function recoveries(root, rows) {
  const maximum = limit(rows.map(row => row.Reruns));
  for (const row of rows) {
    if (!measured(row.Reruns)) {
      empty(root, text(row.Workflow, 'No recurring CI recoveries'));
      continue;
    }
    const item = mark(root, { title: row.Workflow, value: row.Reruns,
      href: localLink(row['Evidence path'], 'plow-ci-verifier'),
      detail: `${integer.format(row.Reruns)} recoveries` }, maximum);
    context(item, `Estimated API spend: ${text(row['Est. spend'])}`);
  }
}

function threads(root, rows) {
  const maximum = limit(rows.map(row => row['Observed duration']));
  for (const row of rows) {
    const thread = row['Thread key'];
    const run = row['Run key'];
    const href = threadLink({ ...row, _thread: thread }, run);
    const value = row['Observed duration'];
    const item = mark(root, { title: `${row.PR} · ${row.Thread}`, value,
      href: href ?? row['PR URL'], detail: measured(value) ? duration(value) : 'Run unavailable' }, maximum);
    context(item, run ? text(row.Status, 'Status unknown') : null);
  }
}

export function renderOverviewChart(root, frames, name) {
  const rows = fromGrafana(frames);
  root.classList.add('plow-chart');
  const style = element('style', styles);
  root.replaceChildren(style);
  if (!rows.length) {
    empty(root, name === 'pr-threads' ? 'No merged PRs in this publication' : 'No publication data');
    return;
  }
  switch (name) {
    case 'operations': repeatedOperations(root, rows); break;
    case 'pr-time': regressions(root, rows, duration); break;
    case 'pr-spend': regressions(root, rows, value => dollars.format(value)); break;
    case 'recoveries': recoveries(root, rows); break;
    case 'pr-threads': threads(root, rows); break;
  }
}
