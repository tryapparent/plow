// The native plugin only formats time ticks. Its numeric cells use ascending
// scanlines and row indices for evidence links, so reverse only the display scale.
function configurePrAxis(builder, dataRef, theme) {
  const config = builder.getConfig();
  const axis = config.axes[0];
  const prLabels = () => dataRef.current.series.fields.find(field => field.name === 'PR').values;

  config.scales.x.dir = -1;
  axis.values = (_chart, ranks) => ranks.map(rank => prLabels()[rank - 1] ?? '');
  // Let uPlot select the smallest integer step that fits the current width.
  axis.incrs = Array.from({ length: prLabels().length }, (_, index) => index + 1);
  if (prLabels().length === 2 && prLabels()[1] == null) axis.splits = () => [1];
  // Fit actual PR labels in the native font as the chart narrows or the cohort changes.
  axis.space = chart => {
    chart.ctx.save();
    chart.ctx.font = axis.font;
    const width = prLabels().reduce((max, label) =>
      label ? Math.max(max, chart.ctx.measureText(label).width) : max, 0);
    chart.ctx.restore();
    return width + 14;
  };
  builder.addHook('draw', chart => {
    // Merge rank 1 is newest, so the latest ten are to the right of rank 10.5.
    const boundary = 10.5;
    if (prLabels().length <= 10 || chart.scales.x.max <= boundary) return;
    const x = chart.valToPos(boundary, 'x', true);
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
      const plowPrAxis=o.series?.fields[0]?.name==="Merge rank" &&
        o.series.fields.some(field=>field.name==="PR") &&
        ["Adjusted time","Estimated spend"].includes(l.rowsFrame?.value);
      const plowRankCount=plowPrAxis?o.heatmap.fields[0].values.length:0;
      const plowDenseRanks=plowRankCount>u/2;
      const w=`)
    .replace(rankGap, 'cellGap:plowDenseRanks?0:l.cellGap,hideLE:')
    .replace(rankBuilder, 'const builder=(0,Re.Mv)({dataRef:F,')
    .replace(rankDeps, 'selectionMode:l.selectionMode});return plowPrAxis?(' + configurePrAxis.toString() +
      ')(builder,F,C):builder},[l,a,e.structureRev,Q,plowPrAxis,plowRankCount,plowDenseRanks]')
    .split('\n//# sourceMappingURL=')[0] + '\n';
}
