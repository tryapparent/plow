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
  .plow-chart-empty { padding-top:5px; }
  .plow-operation-increases { padding-inline:12px; }
  .plow-operation-increases > .plow-chart-context:first-of-type { margin-bottom:6px; }
`;

const integer = new Intl.NumberFormat('en');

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

function mark(parent, { title, value, detail, href }, maximum) {
  const row = element('div', null, 'plow-chart-row');
  const caption = element('div', null, 'plow-chart-caption');
  caption.append(label(title, href), element('span', detail, 'plow-chart-value'));
  row.append(caption);
  if (measured(value)) {
    const track = element('div', null, 'plow-chart-track');
    const bar = element('span', null, 'plow-chart-bar');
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

function operationLink(row, spend) {
  if (!row._thread) return null;
  const params = new URLSearchParams({ 'var-thread': row._thread });
  if (spend && measured(row._from) && measured(row._to)) {
    params.set('var-operation', row.Operation);
    params.set('from', row._from);
    params.set('to', row._to);
    return `d/plow-operation-spans/plow-operation-spans?${params}`;
  }
  if (!spend && row._span && measured(row._span_from) && measured(row._span_to)) {
    params.set('viewPanel', 'panel-1');
    params.set('var-span', row._span);
    params.set('from', row._span_from);
    params.set('to', row._span_to);
    return `d/plow-thread-details/plow-thread-details?${params}`;
  }
  return null;
}

const seconds = new Intl.NumberFormat('en', { maximumSignificantDigits: 4 });
const usd = new Intl.NumberFormat('en', { style: 'currency', currency: 'USD', maximumSignificantDigits: 4 });

function operationIncreases(root, rows, spend) {
  root.classList.add('plow-operation-increases');
  const first = rows[0];
  const coverage = `Latest ${first['Latest complete PRs']}/${first['Latest selected PRs']} · Preceding ${first['Preceding complete PRs']}/${first['Preceding selected PRs']}`;
  if (first.Status !== 'Increases') {
    empty(root, first.Status, `Complete PRs · ${coverage}`);
    if (first.Status === 'Comparison unavailable') context(root, 'At least 5 complete PRs are needed in each cohort.');
    return;
  }

  const format = spend ? value => usd.format(value) : value => `${seconds.format(value / 1000)} s`;
  const maximum = first.Increase;
  context(root, `Mean per complete PR · ${coverage}`);
  for (const row of rows.slice(0, 3)) {
    const item = mark(root, { title: row.Operation, value: row.Increase, detail: `+${format(row.Increase)}`,
      href: operationLink(row, spend) }, maximum);
    context(item, `Latest ${format(row['Latest mean'])} · Preceding ${format(row['Preceding mean'])}`);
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
    case 'recoveries': recoveries(root, rows); break;
    case 'pr-threads': threads(root, rows); break;
    case 'pr-time': operationIncreases(root, rows, false); break;
    case 'pr-spend': operationIncreases(root, rows, true); break;
  }
}

const operationInspectorStyles = `
  .plow-operation-inspector { display:flex; flex-wrap:wrap; align-items:center; gap:0 12px; padding:2px 6px; }
  .plow-inspector-coverage { font-size:12px; opacity:.88; }
  .plow-operation-inspector button {
    font:inherit; color:inherit; background:none; border:0; cursor:pointer;
    min-height:24px; padding:0 4px; text-decoration:underline; text-underline-offset:3px;
  }
  .plow-operation-inspector :is(button, a):focus-visible {
    outline:2px solid currentColor; outline-offset:1px;
  }
  .plow-operation-inspector dialog {
    width:min(38rem, calc(100% - 32px)); max-height:calc(100% - 32px);
    padding:20px; color:inherit; background:var(--plow-inspector-background);
    border:1px solid currentColor; border-radius:4px;
  }
  .plow-operation-inspector dialog::backdrop { background:#0009; }
  .plow-operation-inspector header {
    display:flex; flex-wrap:wrap; align-items:center; justify-content:space-between; gap:8px;
    margin-bottom:12px;
  }
  .plow-operation-inspector h2 { margin:0; font-size:1.125rem; }
  .plow-operation-inspector table { width:100%; border-collapse:collapse; }
  .plow-operation-inspector th { text-align:start; font-weight:600; }
  .plow-operation-inspector td { padding-block:6px; vertical-align:top; }
  .plow-operation-inspector td:first-child { padding-inline-end:12px; overflow-wrap:anywhere; }
  .plow-operation-inspector :is(th, td):last-child { text-align:end; }
  .plow-operation-inspector td:last-child { white-space:nowrap; font-variant-numeric:tabular-nums; }
  .plow-operation-inspector a { color:inherit; text-decoration:underline; text-underline-offset:3px; }
`;

const creditedTime = new Intl.NumberFormat('en', { maximumFractionDigits: 9 });
const estimatedCost = new Intl.NumberFormat('en', {
  style: 'currency', currency: 'USD', maximumFractionDigits: 9,
});
const operationTreemaps = new WeakSet();

function inspectAggregateTile(root, time) {
  const grid = root.closest('.react-grid-layout');
  const chart = grid?.querySelector(`[data-viz-panel-key="panel-${time ? 12 : 31}"]`);
  if (!chart || operationTreemaps.has(chart)) return;
  operationTreemaps.add(chart);
  chart.addEventListener('click', event => {
    // The pinned treemap plugin attaches field links to every row. The muted
    // fill identifies the aggregate even when its SVG label cannot fit.
    const tile = event.target.closest('svg > g');
    if (tile?.querySelector(':scope > rect')?.getAttribute('fill') !== '#A39887') return;
    const inspector = grid.querySelector(`[data-viz-panel-key="panel-${time ? 64 : 65}"] .plow-operation-inspector > button`);
    event.stopPropagation();
    inspector?.focus();
    inspector?.click();
  }, true);
}

function operationEvidence(row, time) {
  const { _thread, Operation } = row;
  if (row.Operations || !_thread) return null;
  const [from, to] = time ? [row._span_from, row._span_to] : [row._from, row._to];
  if (!measured(from) || !measured(to) || to <= from) return null;
  const params = new URLSearchParams({ 'var-thread': _thread, from, to });
  if (time) {
    if (!/^[\da-f]{16}$/.test(row._span)) return null;
    params.set('viewPanel', 'panel-1');
    params.set('var-span', row._span);
    return `d/plow-thread-details/plow-thread-details?${params}`;
  }
  params.set('var-operation', Operation);
  return `d/plow-operation-spans/plow-operation-spans?${params}`;
}

function updateInspectorContent(content, next) {
  if (content.firstElementChild?.isEqualNode(next)) return;
  const focused = document.activeElement;
  if (content.contains(focused)) {
    // Target B groups by operation name.
    const match = [...next.querySelectorAll('tbody a')].find(link => link.textContent === focused.textContent);
    if (match) {
      const currentRow = focused.closest('tr');
      const nextRow = match.closest('tr');
      const rows = Array.from(nextRow.parentElement.rows);
      const index = nextRow.sectionRowIndex;
      focused.href = match.href;
      currentRow.cells[1].textContent = nextRow.cells[1].textContent;
      // Keep the focused row connected while its rank changes.
      for (const row of Array.from(currentRow.parentElement.rows)) {
        if (row !== currentRow) row.remove();
      }
      currentRow.before(...rows.slice(0, index));
      currentRow.after(...rows.slice(index + 1));
      return;
    }
    content.closest('dialog').querySelector('header button').focus();
  }
  content.replaceChildren(next);
}

export function renderOperationInspector(root, { state, series }, amountField, coverage) {
  const time = amountField === 'Credited time';
  const metric = time ? 'Credited time' : 'Attributed spend';
  inspectAggregateTile(root, time);
  const rows = fromGrafana(series.filter(frame => frame.refId === 'B'));
  let content = root.querySelector('.plow-inspector-content');
  if (!content) {
    const button = element('button', 'Inspect operations');
    button.type = 'button';
    button.setAttribute('aria-label', `Inspect operations by ${metric.toLowerCase()}`);
    button.setAttribute('aria-haspopup', 'dialog');
    const dialog = element('dialog');
    const header = element('header');
    const title = element('h2', `${metric} by operation`);
    title.id = time ? 'plow-credited-operations' : 'plow-spend-operations';
    dialog.setAttribute('aria-labelledby', title.id);
    const close = element('button', 'Close');
    close.type = 'button';
    close.autofocus = true;
    close.addEventListener('click', () => dialog.close());
    dialog.addEventListener('close', () => button.focus());
    // Grafana's dashboard shortcuts can consume the native dialog dismissal.
    dialog.addEventListener('keydown', event => {
      if (event.key !== 'Escape') return;
      event.stopPropagation();
      event.preventDefault();
      dialog.close();
    });
    button.addEventListener('click', () => {
      dialog.style.setProperty('--plow-inspector-background', getComputedStyle(document.body).backgroundColor);
      dialog.showModal();
    });
    header.append(title, close);
    content = element('div', null, 'plow-inspector-content');
    dialog.append(header, content);
    root.replaceChildren(element('style', operationInspectorStyles), button,
      element('span', null, 'plow-inspector-coverage'), dialog);
  }
  root.querySelector('.plow-inspector-coverage').textContent = `${coverage} · Can use partial evidence`;

  if (state === 'Loading' && content.firstElementChild && content.closest('dialog').open) return;
  if (state === 'Error') {
    updateInspectorContent(content, element('p', 'Operations unavailable. Refresh the dashboard to try again.'));
  } else if (state === 'Loading') {
    updateInspectorContent(content, element('p', 'Loading operations…'));
  } else if (!rows.length) {
    updateInspectorContent(content, element('p', 'No observed operations in this cohort.'));
  } else {
    const table = element('table');
    const headings = table.createTHead().insertRow();
    for (const column of ['Operation', metric]) {
      const cell = element('th', column);
      cell.scope = 'col';
      headings.append(cell);
    }
    const body = table.createTBody();
    for (const row of rows) {
      const item = body.insertRow();
      const operation = item.insertCell();
      const href = operationEvidence(row, time);
      const name = label(row.Operation, href && new URL(href, document.baseURI).href);
      if (href) {
        const action = time ? 'Open an exact contributing span' : 'Browse contributing spans';
        name.setAttribute('aria-label', `${row.Operation} · ${action}`);
      }
      operation.append(name);
      if (row.Operations) operation.append(document.createTextNode(` · ${row.Operations}`));
      const amount = row[amountField];
      item.insertCell().textContent = time ? `${creditedTime.format(amount)} ms` : estimatedCost.format(amount);
    }
    updateInspectorContent(content, table);
  }
}
