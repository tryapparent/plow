FROM golang:1.26.5-bookworm@sha256:53eeac89074db483fdf0ab3be1df32bf6e47562263d2d0d6baa7f26acb4957dd AS plugin
WORKDIR /src
COPY dashboard/datasource/go.mod dashboard/datasource/go.sum ./
RUN go mod download
COPY dashboard/datasource/*.go ./
ARG GOMAXPROCS=2
RUN CGO_ENABLED=0 go test -mod=readonly -trimpath ./...
RUN CGO_ENABLED=0 go build -mod=readonly -trimpath -o "/out/gpx_plow_thread_trace_linux_$(go env GOARCH)" .

FROM caddy:2.10-alpine@sha256:4c6e91c6ed0e2fa03efd5b44747b625fec79bc9cd06ac5235a779726618e530d AS brand
ADD --checksum=sha256:ed6f7e8b07fa6bc6922c3e6a41948408833bb0c60a2a867579437048718dc5d5 https://grafana.com/api/plugins/marcusolsson-dynamictext-panel/versions/6.3.1/download /tmp/business-text.zip
ADD --checksum=sha256:eda36c920aa7ce98e52abe75274ba1774d6e9157382f925bf60c41b58cec7e55 https://grafana.com/api/plugins/marcusolsson-treemap-panel/versions/2.1.1/download /tmp/treemap.zip
RUN unzip -q /tmp/business-text.zip -d /plugins
RUN unzip -q /tmp/treemap.zip -d /plugins
COPY public/assets/youngserif.woff2 public/assets/youngserif-ofl.txt public/assets/field.jpg /brand/
FROM grafana/mcp-grafana:2.3.0@sha256:c27248b5919d09d64ea273ca1b128b32902c6796f6e2dfcd11849d4f1363f9ed AS grafana-mcp-upstream

FROM node:22.23.0-bookworm-slim@sha256:d9f850096136edbc402debdd8729579a288aac64574ada0ff4db26b6ae58b0b2 AS node-base

FROM node-base AS session-decision
WORKDIR /src
COPY platform/enablement/bend/compiler.ts ./compiler.ts
COPY transform/thread-trace/session-decision.bend ./decision.bend
RUN node --disable-warning=ExperimentalWarning --experimental-transform-types --input-type=module -e \
  'import { buildPolicy } from "./compiler.ts"; await buildPolicy("/src", new URL("./decision.bend", import.meta.url), "decision.mjs");'

FROM node-base AS grafana-mcp
COPY --from=grafana-mcp-upstream /app/mcp-grafana /usr/local/bin/mcp-grafana
COPY dashboard/access/gateway.mjs /opt/plow/gateway.mjs
COPY dashboard/access/repository-readout/query.sql /opt/plow/repository-readout/query.sql
COPY dashboard/access/session-decision/query.sql dashboard/access/session-decision/readout.mjs /opt/plow/session-decision/
COPY --from=session-decision /src/decision.mjs /opt/plow/session-decision/decision.mjs
ENTRYPOINT ["node", "/opt/plow/gateway.mjs", "mcp"]

FROM grafana/grafana:12.3.0-ubuntu@sha256:cee936306135e1925ab21dffa16f8a411535d16ab086bef2309339a8e74d62df
COPY --from=node-base /usr/local/bin/node /usr/local/bin/node
COPY --from=plugin /out/ /opt/plow/plugins/plow-thread-trace-datasource/
COPY dashboard/datasource/frontend/plugin.json dashboard/datasource/frontend/module.js /opt/plow/plugins/plow-thread-trace-datasource/
COPY public/assets/plow-cream.png /usr/share/grafana/public/build/plow-cream.png
COPY --from=brand /plugins/ /opt/plow/plugins/
COPY --from=brand /brand/ /usr/share/grafana/public/build/plow-brand/
COPY dashboard/overview-charts.js /usr/share/grafana/public/build/plow-brand/overview-charts.js
COPY dashboard/ci-charts.js /usr/share/grafana/public/build/plow-brand/ci-charts.js
COPY dashboard/dashboards/ /opt/plow/etl-dashboards/
COPY dashboard/enablement/deploy/dashboards.yaml /opt/plow/provisioning/dashboards/plow-etl.yaml
COPY dashboard/enablement/deploy/postgres.yaml /opt/plow/provisioning/datasources/plow-etl.yaml
COPY dashboard/enablement/deploy/collection-status.yaml /opt/plow/provisioning/datasources/status.yaml
COPY dashboard/enablement/deploy/retired-datasources.yaml /opt/plow/provisioning/datasources/retired.yaml
COPY dashboard/enablement/deploy/thread-trace.yaml /opt/plow/provisioning/datasources/thread-trace.yaml
ENV GF_PATHS_PLUGINS=/opt/plow/plugins \
    GF_SECURITY_DATA_SOURCE_PROXY_WHITELIST=tempo:3200

USER root
RUN node --input-type=module <<'JS'
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync, unlinkSync } from 'node:fs';

const build = '/usr/share/grafana/public/build';
const manifestPath = build + '/assets-manifest.json';
const original = '5923.b9c876b4bf528d8511cb.js';
const asset = readFileSync(build + '/' + original, 'utf8');
const hash = (algorithm, data, encoding = 'hex') => createHash(algorithm).update(data).digest(encoding);
if (hash('sha256', asset) !== '64f28eb77a28d4ba3e16a84dd62b2bd5e8dbcba95a302058af169b81aaf7cbe9') {
  throw new Error('Grafana theme bundle changed. Recheck the Plow theme patch.');
}

const cream = '#FFF4DF';
const ink = '#1A130D';
const meadow = '#6A934F';
const focus = '#B6CE91';
const theme = {
  name: 'Plow',
  colors: {
    mode: 'dark',
    background: { canvas: ink, primary: ink, secondary: '#292521', elevated: '#322D28' },
    text: { primary: cream, secondary: '#E1CDB8', disabled: '#B9A18B', link: focus, maxContrast: '#FFFFFF' },
    border: { weak: '#FFF4DF26', medium: '#FFF4DF40', strong: '#FFF4DF66' },
    primary: {
      main: meadow, shade: '#80A764', text: focus, border: focus, contrastText: ink,
      transparent: '#6A934F33', borderTransparent: '#B6CE9166',
    },
    action: { hover: '#FFF4DF1F', selected: '#6A934F33', selectedBorder: focus, focus: '#B6CE914D' },
    gradients: {
      brandHorizontal: 'linear-gradient(270deg, #6A934F 0%, #B6CE91 100%)',
      brandVertical: 'linear-gradient(0deg, #6A934F 0%, #B6CE91 100%)',
    },
  },
};
const definition = /s=\{name:"Debug",.*?\},M=\{name:"Desert bloom"/g;
if ([...asset.matchAll(definition)].length !== 1) {
  throw new Error('Expected one Grafana Debug theme definition.');
}
const profileFilter = 'filter(u=>u.isExtra?y.includes(u.id):!0)';
if (asset.split(profileFilter).length !== 2) {
  throw new Error('Expected one Grafana theme picker filter.');
}
const themeLookup = '(M.getIfExists(y)??M.get("dark")).build()';
if (asset.split(themeLookup).length !== 2) {
  throw new Error('Expected one Grafana theme lookup.');
}
const themeBuilder = 'build:()=>(0,e.a)(c),isExtra:!0';
if (asset.split(themeBuilder).length !== 2) {
  throw new Error('Expected one Grafana experimental theme builder.');
}
const patched = asset.replace(definition, 's=' + JSON.stringify(theme) + ',M={name:"Desert bloom"')
  .replace(themeBuilder, 'build:()=>{const theme=(0,e.a)(c);if(y==="debug"){theme.components.panel.background=' + JSON.stringify(ink) + ';theme.components.panel.padding=1.5;theme.components.panel.headerHeight=4.5}return theme},isExtra:!0')
  .replace(profileFilter, 'filter(u=>u.id==="debug"||u.id==="dark")')
  .replace(themeLookup, '(M.getIfExists(y==="dark"?"dark":"debug")??M.get("dark")).build()')
  .split('\n//# sourceMappingURL=')[0] + '\n';
const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'));
const integrity = (algorithm, source) => algorithm + '-' + hash(algorithm, source, 'base64');
const assetName = (name, source) => name.split('.')[0] + '.' + hash('sha256', source).slice(0, 20) + '.js';
function replaceEntrypoint(name, source, manifestKey = name) {
  const replacement = assetName(name, source);
  const oldSource = 'public/build/' + name;
  const newSource = 'public/build/' + replacement;
  if (manifest[manifestKey]?.src !== oldSource ||
      !manifest.entrypoints.app.assets.js.includes(oldSource) ||
      !manifest.entrypoints.swagger.assets.js.includes(oldSource)) {
    throw new Error('Grafana asset manifest no longer matches ' + name);
  }
  const hashes = ['sha384', 'sha512'].map(algorithm => integrity(algorithm, source));
  const entry = { src: newSource, integrity: Array.isArray(manifest[manifestKey].integrity) ? hashes : hashes.join(' ') };
  delete manifest[manifestKey];
  manifest[manifestKey === name ? replacement : manifestKey] = entry;
  for (const entrypoint of Object.values(manifest.entrypoints)) {
    entrypoint.assets.js = entrypoint.assets.js.map(src => src === oldSource ? newSource : src);
  }
  writeFileSync(build + '/' + replacement, source);
  unlinkSync(build + '/' + name);
}
replaceEntrypoint(original, patched);

// Extend the pinned native heatmap palette and its lazy chunk integrity entry.
const heatmapName = 'heatmapPanel.7834b997bc573eddba88.js';
const heatmap = readFileSync(build + '/' + heatmapName, 'utf8');
const runtimeName = 'runtime.a37cc2f12a959f33871a.js';
let runtime = readFileSync(build + '/' + runtimeName, 'utf8');
if (hash('sha256', heatmap) !== '4aefd09ab71e88e9d9a71c75994b28bbaca5d50e801dfabf0030556d55ffda9c' ||
    hash('sha256', runtime) !== 'dcd8fdd4048724b85ad9c57d385fa21904e6f485294727221de13b73376eff39') {
  throw new Error('Grafana heatmap or runtime bundle changed. Recheck the Plow palettes.');
}
const ramps = {
  'Plow Slate': ['#6D7FAA', '#798CB8', '#8598C7', '#92A5D5', '#B6BDDA', '#DBD9DD', cream],
  'Plow Meadow': [meadow, '#7C9E66', '#8FA87E', '#A3B395', '#C2C9AD', '#E0DFC6', cream],
};
const patchedHeatmap = heatmap
  .replace('const we=[', 'const plowRamps=' + JSON.stringify(ramps) + ';const we=[...Object.keys(plowRamps).map(name=>({name})),')
  .replace('const m=ft[v];', 'const ramp=plowRamps[l.name];const m=ramp?i=>ramp[Math.round(i*(ramp.length-1))]:ft[v];')
  .split('\n//# sourceMappingURL=')[0] + '\n';
function replaceLazyChunk(name, original, patched) {
  const replacement = assetName(name, patched);
  const oldChunk = name.split('.')[1];
  const oldIntegrity = integrity('sha384', original);
  if (!runtime.includes(oldChunk) || !runtime.includes(oldIntegrity)) {
    throw new Error('Grafana runtime no longer matches ' + name);
  }
  runtime = runtime.replace(oldChunk, replacement.split('.')[1])
    .replace(oldIntegrity, integrity('sha384', patched));
  writeFileSync(build + '/' + replacement, patched);
  unlinkSync(build + '/' + name);
}
replaceLazyChunk(heatmapName, heatmap, patchedHeatmap);

// Grafana 12.3's XY chart labels an empty cohort "Err".
const xyName = 'xychart.cb20af67a6c495ba6ccd.js';
const xy = readFileSync(build + '/' + xyName, 'utf8');
const emptyLabel = 'F=s==null||y.length===0?"Err":""';
const xTick = 'formatValue:s?void 0:(u,p)=>(0,ye.cN)(c.display(u,p))';
const linePoint = 'if(ke&&ct.lineTo(Ye,Xe),jt)';
if (hash('sha256', xy) !== 'da835ff1148077467d8f3c8f2db5e6c2f02d7864002a4dc88bd38e83e9a6efd9' ||
    xy.split(emptyLabel).length !== 2 || xy.split(xTick).length !== 2) {
  throw new Error('Grafana XY chart changed. Recheck its empty state and merge order ticks.');
}
const patchedXY = xy
  .replace(emptyLabel, 'F=s==null||y.length===0?(e.data.series.every(frame=>frame.length===0)?"No data":"Err"):""')
  // The axis generates fractional ticks for a single point. Merge positions are integers.
  .replace(xTick, 'formatValue:s?void 0:(u,p)=>c.name==="Merge order"&&!Number.isInteger(u)?"":(0,ye.cN)(c.display(u,p))')
  // Keep PR evidence hit targets on lines drawn without markers.
  .replace(linePoint, 'if(ke){ct.lineTo(Ye,Xe);if(!jt&&re.x.field.name==="Merge order")u.each(i,v,_,Ye-5,Xe-5,10,10)}if(jt)')
  .replace('r.w/Be.A.pxRatio:0,fill:', 'e[p-1]?.x.field.name==="Merge order"?0:r.w/Be.A.pxRatio:0,fill:')
  .split('\n//# sourceMappingURL=')[0] + '\n';
replaceLazyChunk(xyName, xy, patchedXY);
replaceEntrypoint(runtimeName, runtime.split('\n//# sourceMappingURL=')[0] + '\n', 'runtime.js');
writeFileSync(manifestPath, JSON.stringify(manifest, null, 2) + '\n');

const indexPath = '/usr/share/grafana/public/views/index.html';
const index = readFileSync(indexPath, 'utf8');
const boot = '      window.grafanaBootData = {';
if (index.split(boot).length !== 2) {
  throw new Error('Expected one Grafana dashboard bootstrap.');
}
writeFileSync(indexPath, index.replace(boot, `      {
        const url = new URL(window.location.href);
        const ci = new URL('d/plow-ci-verifier/ci-cd', document.baseURI);
        const previousCiPanels = {
          'plow-ci-verifier-clock': { default: 12, 2: 12, 3: 13 },
          'plow-ci-recovery-evidence': { default: 24, 1: 21, 2: 22, 3: 23, 4: 24 },
          'plow-ci-investigation-coverage': { default: 31, 1: 31 },
          'plow-ci-file-revisits': { default: 42, 1: 41, 2: 42 },
        };
        const dashboardPrefix = new URL('d/', document.baseURI).pathname;
        const ciUid = url.pathname.startsWith(dashboardPrefix)
          ? url.pathname.slice(dashboardPrefix.length).split('/')[0] : '';
        if (Object.hasOwn(previousCiPanels, ciUid)) {
          const panels = previousCiPanels[ciUid];
          const focused = url.searchParams.get('viewPanel')?.replace(/^panel-/, '');
          const panel = focused && Object.hasOwn(panels, focused) ? panels[focused] : panels.default;
          url.pathname = ci.pathname;
          url.searchParams.set('viewPanel', 'panel-' + panel);
          window.history.replaceState(window.history.state, '', url);
        }
        const dashboard = new URL('d/plow-time-tokens/plow', document.baseURI);
        if (url.pathname === dashboard.pathname && url.searchParams.get('viewPanel') === 'panel-13' &&
            (url.searchParams.get('from') !== 'now-2h' || url.searchParams.get('to') !== 'now')) {
          url.searchParams.set('from', 'now-2h');
          url.searchParams.set('to', 'now');
          window.history.replaceState(window.history.state, '', url);
        }
      }
${boot}`));
JS
USER 472
