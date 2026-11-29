# Measure a dashboard palette

Run the color measurement command from the repository root with Node 22.18 or newer. It accepts named, opaque sRGB swatches and the exact hex colors of their surrounding surface and label text.

```bash
node dashboard/enablement/colors/measure.ts --surface '#392820' --label '#1A130D' \
  'unit=#6D7FAA' 'integration=#828BAF' 'end-to-end=#9196AE' \
  'compile=#A36E9D' 'package=#AE82A5' 'runner=#7C826B' 'registry=#95977F'
```

The JSON report includes each swatch's OKLCH lightness, chroma and hue, plus contrast, hue distance and OKLab distance to the surface. It also includes label-to-fill contrast and the same distances and contrast for every swatch pair. Hue distance uses the shortest angle around the wheel. Achromatic colors report a null hue and hue distance. Use the actual effective fills for marks with opacity. Measure Ink against standalone fills in a separate run by changing `--surface` to `#1A130D`.

The Bend2 implementation reproduces the manual JavaScript calculations from the palette review using sRGB relative luminance and WCAG contrast ratios, Euclidean OKLab distance, and OKLCH hue. The command uses the repository's pinned Bend2 compiler. A first run without an installed bundle or `PLOW_BEND_BUNDLE` fetches the verified compiler inputs. The report gives unrounded numbers at the compiler's floating-point precision. Round for display after checking thresholds. [W3C contrast definition](https://www.w3.org/TR/WCAG22/#dfn-contrast-ratio) · [W3C OKLab and OKLCH conversion](https://www.w3.org/TR/css-color-4/#color-conversion-code)

For the approved treemap, check at least **3:1** between the fill and Wet Earth and **4.5:1** between the Ink label and its tile fill. Use pair distances to see which distinctions rely on labels or group headings. For example, Runner wait and Registry wait satisfy both contrast checks and sit about **0.073** apart in OKLab. Their labels carry the exact cause.

The exploratory Friedrich study used Pillow and NumPy for image sampling. It resized the digital reproductions to fit 300 × 300 pixels, trimmed approximately 2% from each edge, and measured OKLab lightness percentiles. It compared representative actual pixels selected nearest the median OKLab coordinates within the 5th–20th and 80th–95th lightness percentile bands. The CLI measures extracted hex swatches directly. Reproduction pixels describe the available digital images.
