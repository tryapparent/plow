// The Grafana panels use DOM chart marks so exact evidence stays keyboard reachable.
const styles = `
  .plow-chart { width:100%; min-width:0; max-height:100%; overflow:auto; padding:2px 6px 6px; }
  .plow-chart * { box-sizing:border-box; }
  .plow-chart a { color:inherit; text-decoration:underline; text-underline-offset:3px; }
  .plow-chart a:focus-visible { outline:2px solid currentColor; outline-offset:2px; }
  .plow-chart p { margin:0; overflow-wrap:anywhere; }
  .plow-chart-health { display:grid; grid-template-columns:repeat(auto-fit,minmax(min(100%,248px),1fr)); gap:12px 26px; }
  .plow-chart-health h3 { font:inherit; font-weight:650; margin:0 0 7px; }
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

function receiptLink(row, isSpend) {
  if (!isSpend) return localLink(row.Receipt, 'plow-wait-receipt');
  const digest = row['Evidence digest'];
  const query = row['Evidence query'];
  if (!/^[a-f0-9]{64}$/.test(digest ?? '') || typeof query !== 'string') return null;
  const bytes = new TextEncoder().encode(query);
  if (bytes.length > 1536) return null;
  const receipt = btoa(String.fromCharCode(...bytes)).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
  return `d/plow-wait-receipt/wait-anomaly-receipt?digest=${digest}&receipt=${receipt}`;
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

function repositoryHealth(root, rows) {
  const group = element('div', null, 'plow-chart-health');
  for (const row of rows) {
    const section = element('section');
    const measure = row.Measure;
    const ms = measure === 'PR cycle time';
    const suffix = ms ? 'average cycle ms' : 'average USD nano';
    const count = ms ? 'timed' : 'priced';
    const total = ms ? 'timed PRs' : 'priced PRs';
    const maximum = limit(['Recent', 'Prior'].map(period => row[`${period} ${suffix}`]));
    section.append(element('h3', measure));
    for (const period of ['Recent', 'Prior']) {
      const observed = row[`${period} merged PRs`];
      const n = row[`${period} ${total}`];
      const metadata = measured(observed) && measured(n) ? `${n}/${observed} ${count}` : null;
      const value = row[`${period} ${suffix}`];
      const displayValue = measured(value) && ms ? duration(value) : text(row[`${period} week`], 'Unavailable');
      const item = mark(section, { title: `${period} week`, value,
        detail: displayValue, tone: period === 'Recent' ? 'plow-chart-recent' : '' }, maximum);
      context(item, metadata);
    }
    context(section, text(row.Comparison, 'Comparison unavailable'));
    group.append(section);
  }
  root.append(group);
}

function repeatedOperations(root, rows) {
  const repeated = rows.filter(row => row.Spans > 1).slice(0, rankedRowLimit);
  const maximum = limit(repeated.map(row => row['Credited time']));
  for (const row of repeated) {
    const value = row['Credited time'];
    const href = `d/plow-operation-spans/operation-spans?var-operation=${encodeURIComponent(row.Operation)}&from=${row._from}&to=${row._to}`;
    const item = mark(root, { title: row.Operation, value, href, detail: duration(value) }, maximum);
    context(item, `${integer.format(row.Spans)} spans`);
  }
  if (!repeated.length) empty(root, 'No repeated operations in the published window');
}

function regressions(root, rows, isSpend) {
  const measure = isSpend ? 'Observed' : 'Added time';
  const displayed = rows.slice(0, rankedRowLimit);
  const maximum = limit(displayed.map(row => row[measure]));
  for (const row of displayed) {
    const value = row[measure];
    if (!measured(value)) {
      empty(root, text(row.Activity, 'No recent regression data'), isSpend ? row.Category : null);
      continue;
    }
    const item = mark(root, { title: row.Activity, value, href: receiptLink(row, isSpend),
      detail: isSpend ? dollars.format(value) : `+${duration(value)}`, tone: 'plow-chart-anomaly' }, maximum);
    const recent = row['Recent samples'];
    const prior = row['Prior samples'];
    context(item, measured(recent) && measured(prior) ? `${recent} recent · ${prior} prior observations` : null);
    const recentMean = row[isSpend ? 'Recent cost per occurrence' : 'Recent per occurrence'];
    const priorMean = row[isSpend ? 'Prior cost per occurrence' : 'Prior per occurrence'];
    const format = isSpend ? amount => dollars.format(amount) : duration;
    if (measured(recentMean) && measured(priorMean)) {
      context(item, `Per occurrence: ${format(recentMean)} recent · ${format(priorMean)} prior`);
    }
    if (isSpend && measured(row.Increase)) context(item, `+${percent.format(row.Increase)} over prior average`);
    if (!isSpend && row['Commit lead'] && /^https:\/\/github\.com\//.test(row['Commit URL'] ?? '')) {
      const lead = element('p', null, 'plow-chart-context');
      lead.append('Commit lead ', label(row['Commit lead'], row['Commit URL']));
      item.append(lead);
    }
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
      href: localLink(row['Evidence path'], 'plow-ci-recovery-evidence'),
      detail: `${integer.format(row.Reruns)} recoveries` }, maximum);
    context(item, `Estimated API spend: ${text(row['Est. spend'])}`);
  }
}

function threads(root, rows) {
  const maximum = limit(rows.map(row => row['Observed duration']));
  for (const row of rows) {
    const thread = row['Thread key'];
    const run = row['Run key'];
    const params = new URLSearchParams({ 'var-thread': thread, 'var-run': `${thread}|${run}`, from: 'now-48h', to: 'now' });
    const href = `d/plow-thread-details/plow-thread-details?${params}`;
    const value = row['Observed duration'];
    const item = mark(root, { title: row.Thread, value, href, detail: duration(value) }, maximum);
    context(item, text(row.Status, 'Status unknown'));
  }
}

export function renderOverviewChart(root, frames, name) {
  const rows = fromGrafana(frames);
  root.classList.add('plow-chart');
  const style = element('style', styles);
  root.replaceChildren(style);
  if (!rows.length) {
    empty(root, name === 'threads' ? 'No observed threads in the two-hour window' : 'No publication data');
    return;
  }
  switch (name) {
    case 'health': repositoryHealth(root, rows); break;
    case 'operations': repeatedOperations(root, rows); break;
    case 'runtime': regressions(root, rows, false); break;
    case 'spend': regressions(root, rows, true); break;
    case 'recoveries': recoveries(root, rows); break;
    case 'threads': threads(root, rows); break;
  }
}
