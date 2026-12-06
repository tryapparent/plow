// The signed treemap plugin's setup alert also renders for a successful empty
// result. Grafana's Dashboard datasource supplies the query state to the
// inspector. Use it to change only the displayed alert in the saved grid.
const treemaps = new WeakSet();
const emptyStates = new WeakMap();

export function enhanceOperationTreemap(root, time, empty) {
  const grid = root.closest('.react-grid-layout');
  if (!grid) return;
  const selector = `[data-viz-panel-key="panel-${time ? 12 : 31}"]`;
  const chart = grid.querySelector(selector);
  if (chart && !treemaps.has(chart)) {
    treemaps.add(chart);
    chart.addEventListener('click', event => {
      // The pinned plugin attaches field links to every row. The muted fill
      // identifies Other even when its SVG label cannot fit.
      const tile = event.target.closest('svg > g');
      if (tile?.querySelector(':scope > rect')?.getAttribute('fill') !== '#A39887') return;
      const inspector = grid.querySelector(`[data-viz-panel-key="panel-${time ? 64 : 65}"] .plow-operation-inspector > button`);
      event.stopPropagation();
      inspector?.focus();
      inspector?.click();
    }, true);
  }

  if (!empty) {
    emptyStates.get(root)?.();
    return;
  }
  if (emptyStates.has(root)) return;
  const message = document.createElement('p');
  message.className = 'plow-operation-empty';
  message.textContent = 'No operations recorded';
  let alert;

  function restore() {
    if (alert) alert.hidden = false;
    message.remove();
    alert = undefined;
  }

  function stop() {
    observer.disconnect();
    restore();
    emptyStates.delete(root);
  }

  function sync() {
    if (!root.isConnected) {
      stop();
      return;
    }
    const params = new URLSearchParams(location.search);
    const panel = grid.querySelector(selector);
    const preserveNative = params.has('editPanel') || params.has('edit') ||
      panel?.querySelector('[data-testid="data-testid Panel status error"]');
    const setup = preserveNative ? null : panel?.querySelector(
      '[data-testid="data-testid panel content"] [role="status"] [data-testid="data-testid Alert info"]',
    );
    const match = setup?.textContent.trimStart().startsWith('Configure your query') &&
      setup.querySelector('a');
    if (match && setup === alert && message.isConnected) return;
    restore();
    if (match) {
      alert = setup;
      alert.before(message);
      alert.hidden = true;
    }
  }

  // The visualization and inspector are independent React panels. Either can
  // finish first, and Grafana can remount the alert following a refresh.
  const observer = new MutationObserver(sync);
  observer.observe(grid, { childList: true, subtree: true, characterData: true,
    attributes: true, attributeFilter: ['data-testid'] });
  emptyStates.set(root, stop);
  sync();
}
