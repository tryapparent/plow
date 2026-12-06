// The native plugin only formats time ticks. Its numeric cells use ascending
// scanlines and row indices for evidence links, so reverse only the display scale.
function configurePrAxis(builder, labels, theme) {
  const config = builder.getConfig();
  const axis = config.axes[0];
  const labeledRanks = labels.flatMap((label, index) => label ? [index + 1] : []);
  const firstRank = labeledRanks[0];
  const lastRank = labeledRanks.at(-1);
  const latestCount = 10;
  const hasPreceding = labeledRanks.length > latestCount;

  const widestLabel = (chart, candidates) => {
    chart.ctx.save();
    chart.ctx.font = axis.font;
    const width = candidates.reduce((max, label) =>
      label ? Math.max(max, chart.ctx.measureText(label).width) : max, 0);
    chart.ctx.restore();
    return width;
  };
  // Keep the edge labels centered over real ranks, with space to draw past the
  // cells when the first or last column is narrower than its label.
  const edgePadding = (chart, rank) =>
    Math.max(10, Math.ceil(widestLabel(chart, [labels[rank - 1]]) / 2) + 2);
  config.padding = [
    hasPreceding ? 24 : undefined,
    chart => edgePadding(chart, firstRank),
    undefined,
    chart => edgePadding(chart, lastRank),
  ];

  config.scales.x.dir = -1;
  axis.values = (_chart, ranks) => ranks.map(rank => labels[rank - 1] ?? '');
  // uPlot calls custom splits only after it finds a viable native increment.
  axis.incrs = [1, Math.max(2, lastRank)];
  axis.space = 1;
  axis.splits = chart => {
    if (firstRank === lastRank) return [firstRank];
    const rankSpan = lastRank - firstRank;
    const distance = chart.valToPos(firstRank, 'x') - chart.valToPos(lastRank, 'x');
    const spacing = widestLabel(chart, labels) + 14;
    const ranksPerTick = Math.max(1, Math.ceil(spacing * rankSpan / distance));
    const intervals = Math.max(1, Math.floor(rankSpan / ranksPerTick));
    return Array.from({ length: intervals + 1 }, (_, index) =>
      firstRank + Math.round(index * rankSpan / intervals)).filter(rank => labels[rank - 1]);
  };

  if (!hasPreceding) return builder;
  builder.addHook('init', chart => {
    const key = document.createElement('span');
    Object.assign(key.style, {
      position: 'absolute', top: '0', right: edgePadding(chart, firstRank) + 'px',
      display: 'flex', alignItems: 'center', gap: '6px', pointerEvents: 'none',
      font: axis.font, color: theme.colors.text.secondary,
    });
    const swatch = document.createElement('span');
    swatch.style.cssText = 'width:16px;border-top:1px dashed currentColor';
    key.append(swatch, 'Latest 10 PRs');
    chart.root.append(key);
  });
  builder.addHook('draw', chart => {
    // Merge ranks increase toward the left. Draw past the tenth labeled PR.
    const x = chart.valToPos(labeledRanks[latestCount - 1] + 0.5, 'x', true);
    const { ctx, bbox } = chart;
    const ratio = devicePixelRatio;
    ctx.save();
    ctx.strokeStyle = theme.colors.text.secondary;
    ctx.lineWidth = ratio;
    ctx.setLineDash([3 * ratio, 3 * ratio]);
    ctx.beginPath();
    ctx.moveTo(x, bbox.top);
    ctx.lineTo(x, bbox.top + bbox.height);
    ctx.stroke();
    ctx.restore();
  });
  return builder;
}

export function patchHeatmap(heatmap, { cream, meadow }) {
  const ramps = {
    'Plow Slate': ['#6D7FAA', '#798CB8', '#8598C7', '#92A5D5', '#B6BDDA', '#DBD9DD', cream],
    'Plow Meadow': [meadow, '#7C9E66', '#8FA87E', '#A3B395', '#C2C9AD', '#E0DFC6', cream],
  };
  // uPlot's heatmap keeps its first numeric x range on data updates. Rebuild the
  // two PR charts when their rank count changes, and keep dense cells visible.
  const rankChart = 'F.current=o;const w=';
  const rankGap = 'cellGap:l.cellGap,hideLE:';
  const rankBuilder = 'return(0,Re.Mv)({dataRef:F,';
  const rankDeps = 'selectionMode:l.selectionMode})},[l,a,e.structureRev,Q]';
  for (const marker of [rankChart, rankGap, rankBuilder, rankDeps]) {
    if (heatmap.split(marker).length !== 2) throw new Error('Expected one PR heatmap patch marker.');
  }
  return heatmap
    .replace('const we=[', 'const plowRamps=' + JSON.stringify(ramps) + ';const we=[...Object.keys(plowRamps).map(name=>({name})),')
    .replace('const m=ft[v];', 'const ramp=plowRamps[l.name];const m=ramp?i=>ramp[Math.round(i*(ramp.length-1))]:ft[v];')
    .replace(rankChart, `F.current=o;
      const plowPrLabels=o.series?.fields[0]?.name==="Merge rank" &&
        ["Adjusted time","Estimated spend"].includes(l.rowsFrame?.value)
        ?o.series.fields.find(field=>field.name==="PR")?.values:null;
      const plowRankCount=plowPrLabels?o.heatmap.fields[0].values.length:0;
      const plowDenseRanks=plowRankCount>u/2;
      const w=`)
    .replace(rankGap, 'cellGap:plowDenseRanks?0:l.cellGap,hideLE:')
    .replace(rankBuilder, 'const builder=(0,Re.Mv)({dataRef:F,')
    .replace(rankDeps, 'selectionMode:l.selectionMode});return plowPrLabels?(' + configurePrAxis.toString() +
      ')(builder,plowPrLabels,C):builder},[l,a,e.structureRev,Q,plowPrLabels,plowRankCount,plowDenseRanks]')
    .split('\n//# sourceMappingURL=')[0] + '\n';
}
