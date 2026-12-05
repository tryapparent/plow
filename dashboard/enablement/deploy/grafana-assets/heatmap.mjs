export function patchHeatmap(heatmap, { cream, meadow }) {
  const ramps = {
    'Plow Slate': ['#6D7FAA', '#798CB8', '#8598C7', '#92A5D5', '#B6BDDA', '#DBD9DD', cream],
    'Plow Meadow': [meadow, '#7C9E66', '#8FA87E', '#A3B395', '#C2C9AD', '#E0DFC6', cream],
  };
  // uPlot's heatmap keeps its first numeric x range on data updates. Rebuild the
  // two PR charts when their rank count changes, and keep dense cells visible.
  const rankChart = 'F.current=o;const w=';
  const rankGap = 'cellGap:l.cellGap,hideLE:';
  const rankDeps = '[l,a,e.structureRev,Q]';
  for (const marker of [rankChart, rankGap, rankDeps]) {
    if (heatmap.split(marker).length !== 2) throw new Error('Expected one PR heatmap patch marker.');
  }
  return heatmap
    .replace('const we=[', 'const plowRamps=' + JSON.stringify(ramps) + ';const we=[...Object.keys(plowRamps).map(name=>({name})),')
    .replace('const m=ft[v];', 'const ramp=plowRamps[l.name];const m=ramp?i=>ramp[Math.round(i*(ramp.length-1))]:ft[v];')
    .replace(rankChart, 'F.current=o;const plowRankCount=["Adjusted time","Estimated spend"].includes(l.rowsFrame?.value)?o.heatmap.fields[0].values.length:0;const plowDenseRanks=plowRankCount>u/2;const w=')
    .replace(rankGap, 'cellGap:plowDenseRanks?0:l.cellGap,hideLE:')
    .replace(rankDeps, '[l,a,e.structureRev,Q,plowRankCount,plowDenseRanks]')
    .split('\n//# sourceMappingURL=')[0] + '\n';
}
