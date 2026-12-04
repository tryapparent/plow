// Presentation of the published Grafana frames. The cohort, coverage, and timing
// decisions come from the saved targets. DOM links keep the evidence keyboard reachable.
const style = `
.ci-visual { overflow:auto; width:100%; height:100%; min-width:0; padding:4px 8px; }
.ci-visual * { box-sizing:border-box; }
.ci-visual p { margin:0; overflow-wrap:anywhere; }
.ci-visual a { color:inherit; text-decoration:underline; text-underline-offset:3px; }
.ci-visual a:focus-visible { outline:2px solid currentColor; outline-offset:2px; }
.ci-visual .ci-card { border:1px solid currentColor; border-color:color-mix(in srgb,currentColor 19%,transparent); border-radius:4px; padding:9px 10px; }
.ci-visual .ci-cards { display:grid; grid-template-columns:repeat(auto-fit,minmax(min(100%,220px),1fr)); gap:8px; }
.ci-visual .ci-card h3 { margin:0 0 4px; font:inherit; font-weight:650; overflow-wrap:anywhere; }
.ci-visual .ci-note { font-size:12px; line-height:1.55; opacity:.87; }
.ci-visual .ci-row { margin:0 0 9px; }
.ci-visual .ci-caption { display:flex; flex-wrap:wrap; justify-content:space-between; gap:0 12px; }
.ci-visual .ci-caption > :first-child { overflow-wrap:anywhere; min-width:0; }
.ci-visual .ci-amount { white-space:nowrap; font-variant-numeric:tabular-nums; }
.ci-visual .ci-track { display:flex; min-height:7px; background:rgba(163,179,149,.17); margin:4px 0 2px; border-radius:2px; }
.ci-visual .ci-mark { background:#A3B395; }
.ci-visual .ci-mark + .ci-mark { background:#92A5D5; }
.ci-visual .ci-actions { display:flex; flex-wrap:wrap; gap:4px 12px; margin-top:5px; }
.ci-visual .ci-status { display:inline-block; padding:1px 5px; border:1px solid currentColor; border-radius:4px; margin-bottom:5px; }
.ci-visual .ci-batches { display:grid; gap:5px; margin-top:10px; }
.ci-visual .ci-batches .ci-track { min-height:15px; }
.ci-visual summary { cursor:pointer; padding:8px 0; }
`;

const show = (value, fallback = 'Unknown') => value == null || value === '' ? fallback : String(value);
const number = value => value == null || value === '' || !Number.isFinite(Number(value)) || Number(value) < 0
  ? null : Number(value);
const seconds = value => value == null ? 'Duration unknown' : `${new Intl.NumberFormat('en', { maximumFractionDigits: 3 }).format(value)} s`;
const exactRun = (run, attempt) => /^[0-9]+$/.test(run) && /^[0-9]+$/.test(String(attempt))
  ? `d/plow-ci-verifier/ci-cd?viewPanel=panel-13&var-run=${run}&var-attempt=${attempt}` : null;

function add(parent, tag, content, className) {
  const element = document.createElement(tag);
  if (className) element.className = className;
  if (content != null) element.textContent = content;
  parent.append(element);
  return element;
}

function safeLink(url) {
  return typeof url === 'string' && /^(?:d\/plow-(?:thread-details|wait-receipt|ci-verifier)\/|https:\/\/github\.com\/)/.test(url)
    ? url : null;
}

function link(parent, text, url) {
  const href = safeLink(url);
  const el = add(parent, href ? 'a' : 'span', text);
  if (href) el.href = href;
}

function note(parent, text) {
  if (text) add(parent, 'p', text, 'ci-note');
}

function actions(parent, entries) {
  const allowed = entries.filter(([,url]) => safeLink(url));
  if (!allowed.length) return;
  const container = add(parent, 'div', null, 'ci-actions');
  for (const [title, url] of allowed) link(container, title, url);
}

function chart(root, items, format = String) {
  const maximum = Math.max(0, ...items.map(item => item.measures.reduce((sum, measure) => sum + (measure ?? 0), 0)));
  for (const {title, measures, href, detail} of items) {
    const row = add(root, 'div', null, 'ci-row');
    const caption = add(row, 'div', null, 'ci-caption');
    link(caption, title, href);
    add(caption, 'span', measures.map(format).join(' · '), 'ci-amount');
    if (measures.some(value => value != null)) {
      const track = add(row, 'div', null, 'ci-track');
      track.setAttribute('aria-hidden', 'true');
      for (const value of measures) {
        const bar = add(track, 'span', null, 'ci-mark');
        bar.style.width = `${maximum ? (value ?? 0) / maximum * 100 : 0}%`;
      }
    }
    note(row, detail);
  }
}

function cards(root, items) {
  const grid = add(root, 'div', null, 'ci-cards');
  for (const {title, status, details = [], links = []} of items) {
    const card = add(grid, 'section', null, 'ci-card');
    add(card, 'h3', title);
    if (status) add(card, 'p', status, 'ci-status');
    for (const detail of details) note(card, detail);
    actions(card, links);
  }
}

function facts(root, rows, labelField, valueField) {
  cards(root, rows.map(row => ({title:show(row[labelField]),details:[show(row[valueField])]})));
}

function attempts(root, rows) {
  note(root, 'Latest 10 attempts. Open a run to see its source clocks.');
  chart(root, rows.slice(0,10).map(row => ({
    title:`Run ${row['CI run']} · attempt ${row.Attempt}`,
    measures:[number(row['Step (s)'])], href:exactRun(row['CI run'],row.Attempt),
    detail:`${row.Cohort === 'In trend' ? 'Measured first attempt' : show(row.Cohort)} · ${show(row['Run created (UTC)'])} UTC`,
  })), seconds);
}

function clocks(root, rows) {
  const measured = rows.filter(row => number(row['Elapsed (s)']) != null || row['Source status'] === 'Unknown' && row['Clock (UTC)'] == null);
  if (measured.length) {
    note(root, 'Intervals may overlap. The last completed job gives a lower bound on attempt completion.');
    chart(root, measured.map(row => ({
      title:`${row.Evidence} · ${row['Clock or interval']}`,
      measures:[number(row['Elapsed (s)'])],
    })),seconds);
  }
  const grouped = Map.groupBy(rows.filter(row => !measured.includes(row)), row => row.Evidence);
  cards(root, [...grouped].map(([title,items]) => ({
    title,
    details:items.map(row => {
      const observed = row['Clock (UTC)'] ?? row['Source status'];
      return observed ? `${row['Clock or interval']} · ${observed}` : row['Clock or interval'];
    }),
  })));
}

function verification(root, rows) {
  const row = rows[0];
  cards(root, [{ title: row['CI run'] ? `Run ${row['CI run']} · attempt ${row.Attempt}` : row.Status,
    details: row['CI run'] ? [`Job ${show(row.Job)} · step ${show(row.Step)} · revision ${show(row.Revision)}`,
      `Collected ${show(row['Collected (UTC)'])} UTC`, `Cutoff ${show(row.Cutoff)} UTC`] : [],
    links:[['Verify source receipt',row['Receipt path']],['Open GitHub attempt',row['GitHub path']],['Open GitHub job',row['Job path']]],
  }]);
}

function coverage(root, rows) {
  const counts = rows.filter(row => ['Observed usage receipts','Priced usage receipts','Matched requests','Priced matches'].includes(row.Evidence));
  note(root, 'Retained counts and exact Plow counts share one scale. Priced usage is a subset of observed usage.');
  chart(root, counts.flatMap(row => ['Retained population','Exact Plow'].map(scope => ({
    title:`${row.Evidence} · ${scope}`, measures:[number(row[scope])],
  }))), value => show(value));
  const more = add(root, 'details');
  add(more,'summary','Coverage and publication details');
  cards(more, rows.filter(row => !counts.includes(row)).map(row => ({
    title:row.Evidence,
    details:[`Retained population: ${show(row['Retained population'])}`,`Exact Plow: ${show(row['Exact Plow'])}`],
  })));
}

const render = {
  attempts, clocks, verification, coverage,
  batches: (root,rows) => {
    note(root, 'Newest first. Each bar is the median measured verifier duration for its batch.');
    chart(add(root,'div',null,'ci-batches'), rows.map(row => ({
      title:row.Batch,measures:[number(row['Median (s)'])],
    })),value => value == null ? 'No measured duration' : seconds(value));
  },
  batchCoverage: (root,rows) => {
    note(root, 'Measured and without measurement, in that order. A full batch contains ten retained first attempts.');
    chart(add(root,'div',null,'ci-batches'),rows.map(row => ({
      title:row.Batch,measures:[number(row.Measured),number(row['Without measurement'])],
    })));
  },
  publication: (root, rows) => facts(root,rows,'Evidence','Value'),
  workflow: (root, rows) => facts(root,rows,'Field','Value'),
  window: (root, rows) => cards(root, rows.map(row => ({title:show(row.Evidence),
    details:[`Window start: ${show(row['Window start'])}`,`Through: ${show(row.Through)}`]}))),
  recoveries: (root, rows) => cards(root, rows.map(row => ({
    title:row.Attempt == null ? show(row.Run) : `Run ${row.Run} · attempt ${row.Attempt}`,status:row.Outcome,
    details:row['Last job completed (UTC)'] ? [`Last job completed ${row['Last job completed (UTC)']} UTC`] : [],
  }))),
  jobs: (root, rows) => cards(root, rows.map(row => ({
    title:show(row['Job or step'],row.Result), status:row['Job or step'] ? row.Result : null,
    details:row['Run / attempt'] ? [`Run / attempt ${row['Run / attempt']}`,`GitHub end: ${show(row['GitHub end (UTC)'])}`] : [],
    links:[['Verify receipt',row.Receipt]],
  }))),
  requests: (root, rows) => cards(root, rows.map(row => ({
    title:row.Run === 'No matches' ? row.Run : `Run ${row.Run} · attempts ${show(row.Attempts)}`,
    details:row.Run === 'No matches' ? [] : [`Estimated API cost: ${show(row['Estimated API cost'])}`,`Lookup ${show(row['Lookup (UTC)'])} UTC`],
    links:[['Verify usage',row['Usage receipt']],['Verify lookup',row['Action receipt']]],
  }))),
  revisits: (root, rows) => chart(root, rows.map(row => ({
    title:row.File, measures:[number(row.Rereads)], detail:`${row.Threads} threads · ${row.Runs} runs`,
    href:'d/plow-thread-details/plow-thread-details?' + new URLSearchParams({
      viewPanel:'panel-1','var-thread':row['Thread key'],'var-run':row['Run selection'],from:String(row.From),to:String(row.To),
    }),
  })), value => `${show(value)} rereads`),
};

export function renderCiChart(root, frames, name) {
  const rows = frames.flatMap(({ fields, length }) =>
    Array.from({ length }, (_, index) => Object.fromEntries(fields.map(({name,values}) => [name,values[index]]))));
  root.replaceChildren();
  add(root, 'style', style);
  const panel = add(root, 'section', null, 'ci-visual');
  if (rows.length === 0) note(panel, 'No evidence available for this selection.');
  else render[name](panel,rows);
}
