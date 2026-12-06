const statPanelKeys = ['panel-60', 'panel-61', 'panel-62', 'panel-63'];
const statPanelSelector = statPanelKeys.map(key => `[data-viz-panel-key="${key}"]`).join(',');
const phaseStyles = `
  :is(${statPanelSelector}) .uplot {
    transform: scaleY(.6); transform-origin: bottom;
  }
  :is(${statPanelSelector}) div:has(> [data-plow-phase-change]) {
    transform: translateY(-15px);
  }
  [data-plow-phase-change] {
    order: 2; font-weight: 650; font-variant-numeric: tabular-nums;
    padding: 1px 6px; border: 1px solid color-mix(in srgb, currentColor 50%, transparent);
    border-radius: 4px;
  }
  [data-plow-phase-change="increase"] { color: #ff8f89; }
  [data-plow-phase-change="decrease"] { color: #acd59c; }
  [data-plow-phase-change="unavailable"] { visibility: hidden; }
`;

// Grafana's native Stat stacks the series name above its value and draws the
// sparkline behind both. Reserve room for the line below the cohort change.
export function stylePrPhaseStats(heading, selectedPreceding) {
  const grid = heading.closest('.react-grid-layout');
  if (!grid) return;

  function updateKey() {
    const key = heading.querySelector('[data-plow-phase-baseline]');
    if (!key) return;
    const preceding = selectedPreceding();
    const baseline = preceding === 'all' ? 'all preceding PRs'
      : /^\d+$/.test(preceding) ? `preceding ${preceding}`
      : 'selected preceding PRs';
    const label = `Latest 10 vs ${baseline}`;
    if (key.textContent !== label) key.textContent = label;
  }

  updateKey();
  if (heading.querySelector('style[data-plow-phase]')) return;
  const style = document.createElement('style');
  style.dataset.plowPhase = '';
  style.textContent = phaseStyles;
  heading.append(style);

  function update() {
    updateKey();
    for (const panel of grid.querySelectorAll(statPanelSelector)) {
      const stack = panel.querySelector('div[style*="flex-flow: column wrap"]');
      const name = stack?.firstElementChild;
      if (!name || !stack.children[1]) continue;
      const change = name.textContent.trim();
      const direction = change === 'Change unavailable' ? 'unavailable'
        : /^[+][0-9]+%$/.test(change) ? 'increase'
        : /^−[0-9]+%$/.test(change) ? 'decrease'
        : change === '0%' ? 'unchanged' : null;
      if (direction) name.dataset.plowPhaseChange = direction;
      else if (name.hasAttribute('data-plow-phase-change')) delete name.dataset.plowPhaseChange;
    }
  }
  const observer = new MutationObserver(() => {
    if (style.isConnected) update();
    else observer.disconnect();
  });
  observer.observe(grid, { childList: true, subtree: true, characterData: true });
  update();
}
