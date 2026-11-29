import { mkdtempSync, rmSync } from "node:fs";
import { parseArgs } from "node:util";
import { buildPolicy, loadPolicy } from "../../../platform/enablement/bend/compiler.ts";

type Color = {
  lightness: number;
  a: number;
  b: number;
  chroma: number;
  hue: number;
  luminance: number;
  has_hue: boolean;
};

type Comparison = {
  contrast: number;
  distance: number;
  hue_distance: number;
  has_hue: boolean;
};

type PaletteMetrics = {
  measure(red: number, green: number, blue: number): Color;
  compare(first: Color, second: Color): Comparison;
};

const usage = "Usage: node dashboard/enablement/colors/measure.ts --surface HEX --label HEX NAME=HEX [NAME=HEX ...]";

function hexColor(value: string): string {
  if (!/^#?[a-f0-9]{6}$/i.test(value)) {
    throw new Error(`Expected six sRGB hex digits, received '${value}'.`);
  }
  return value.replace(/^#/, "").toUpperCase();
}

async function main() {
  const { values, positionals } = parseArgs({
    options: {
      surface: { type: "string" },
      label: { type: "string" },
      help: { type: "boolean" },
    },
    allowPositionals: true,
  });
  if (values.help) {
    console.log(usage);
    return;
  }
  if (!values.surface || !values.label || positionals.length === 0) throw new Error(usage);
  const surface = hexColor(values.surface);
  const label = hexColor(values.label);
  const seen = new Set<string>();
  const swatches = positionals.map((argument) => {
    const parts = argument.split("=");
    if (parts.length !== 2 || !parts[0].trim()) throw new Error(`Expected NAME=HEX, received '${argument}'.`);
    const name = parts[0].trim();
    if (seen.has(name)) throw new Error(`Repeated color name '${name}'.`);
    seen.add(name);
    return { name, hex: hexColor(parts[1]) };
  });

  const scratch = mkdtempSync("/tmp/apparent-dev-plow-colors-");
  try {
    const compiled = await buildPolicy(scratch, new URL("./metrics.bend", import.meta.url), "metrics.mjs");
    const { measure, compare } = await loadPolicy<PaletteMetrics>(compiled);
    const metrics = (hex: string) => measure(
      Number.parseInt(hex.slice(0, 2), 16),
      Number.parseInt(hex.slice(2, 4), 16),
      Number.parseInt(hex.slice(4, 6), 16),
    );
    const surfaceMetrics = metrics(surface);
    const labelMetrics = metrics(label);
    const palette = swatches.map((swatch) => ({ ...swatch, metrics: metrics(swatch.hex) }));
    const report = {
      surface: `#${surface}`,
      label: `#${label}`,
      colors: palette.map(({ name, hex, metrics }) => {
        const comparison = compare(metrics, surfaceMetrics);
        return {
          name,
          hex: `#${hex}`,
          oklch: { lightness: metrics.lightness, chroma: metrics.chroma, hue: metrics.has_hue ? metrics.hue : null },
          surfaceContrast: comparison.contrast,
          labelContrast: compare(metrics, labelMetrics).contrast,
          surfaceHueDistance: comparison.has_hue ? comparison.hue_distance : null,
          surfaceDeltaE: comparison.distance,
        };
      }),
      pairs: palette.flatMap(({ name, metrics }, i) => palette.slice(i + 1).map((other) => {
        const comparison = compare(metrics, other.metrics);
        return {
          colors: [name, other.name],
          contrast: comparison.contrast,
          deltaE: comparison.distance,
          hueDistance: comparison.has_hue ? comparison.hue_distance : null,
        };
      })),
    };
    console.log(JSON.stringify(report, null, 2));
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

try {
  await main();
} catch (error) {
  console.error(error instanceof Error ? error.message : error);
  process.exitCode = 1;
}
