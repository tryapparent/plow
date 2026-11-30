---
name: plow-artwork
description: Develop, critique, color-grade, and prepare Plow artwork for the public site. Use for new landscape art or revisions to brushwork, lighting, composition, or the art palette.
---

# Plow artwork

Read [the brand guide](../../brand.md#artwork) and inspect the current artwork in its intended slot. Identify the user-approved image or crop and record what must carry forward. Work on a separate candidate until the user asks to install it.

## Compose from references

- Inspect the paintings themselves, including details at the scale you are borrowing. Name what each reference supplies. [The Grosse Gehege](https://gehege.cdfriedrich.de/en/) gives Plow a low floodplain, river recession, and atmospheric scale. [Meadows near Greifswald](https://cdfriedrich.de/en/chronicle/wiesen-bei-greifswald/) shows small figures in a large landscape. [Drifting Clouds](https://cdfriedrich.de/en/chronicle/ziehende-wolken/) and [Cloudy Evening Sky](https://cdfriedrich.de/en/chronicle/abendlicher-wolkenhimmel/) show how cloud layers differ in edge, detail, and value and how light can break between them.
- Compare the candidate with the actual landing asset, at matching display sizes. Keep the landscape dominant, the plow team small, and the horizon low. Use the 38.2% and 61.8% guides to inspect balance and eye path. Keep the furrow behind the blade, the driver behind the plow, and the harness visibly connecting the horse to the implement.
- Reserve quiet sky for type. If the sun is hidden, show the same light in the cloud rim, water and field. Give nearby clouds more detail and contrast. Let separate lower cloud layers fade toward the horizon.

## Establish brushwork

- Resolve the style in a small representative crop before applying it across the canvas. Inspect at hero size and at native pixels. Use fine, distinct wheat marks in groups, short angular marks on soil, quieter glazes in the open sky, and reserved details near the viewer. Distinguish painterly soft edges from global blur and varied marks from an all-over texture.
- Use a single coherent repaint when the figures and ground need the same paint handling. If separate crops are needed, keep the driver, blade, harness, and horse together. Register and color-match overlapping margins. For a hard join, route it through quiet ground away from silhouettes. Inspect the join at native scale. A texture-only blend can discard the improved silhouette or carry color across misaligned edges. Reject a patch when it reads as a photo insert.

## Grade and measure

- Use a deterministic masked grade for color-only changes. Save the approved pre-grade original and render candidates side by side at the same scale. Keep a reproducible record of the source, masks, target hex values and parameters. Use the five current core colors from the brand guide. Measure Golden Wheat separately when relevant. Let the landscape keep natural blue, violet, and gold.
- Give each accent a place in the scene. Use Ink in the deepest furrow folds, Wet Earth in the surrounding soil, Original Cream in selective lit edges and reflections, and White only for occasional glints when wanted. Preserve the preferred field palette. If the user asks for more Golden Wheat, grade the existing sunlit wheat locally and verify the image-wide share does not drop against the agreed baseline.
- To compare grades, measure the share of every image pixel within 0.06 and 0.10 Euclidean OKLab units. Assign each pixel to its nearest eligible core swatch once. An independently measured Golden Wheat share may overlap a core share. Report the method, baseline and denominator. If a hue looks right but scores low, check lightness and chroma separately. A hue/chroma plot and a lightness plot can show why.

## Review and deliver

- Score composition, color harmony, value and contrast, brushwork, edges and focus, atmospheric depth, light and weather, narrative clarity, Friedrich influence, and landing-page suitability. Use 0 for a criterion that works against the image, 5 for inconsistent execution, 8 for polished work with minor caveats, and 10 for fully resolved work. Apply the thresholds the user sets for the candidate.
- When asked for blind review, give a fresh reviewer only the candidate, visual references, rubric, actual mockups and relevant composition guide. Withhold earlier scores and versions. Iterate on specific below-target findings and score the exact candidate again when verification of the revision is required.
- Present both the clean artwork and labeled comparisons. When asked to install an approved painting, update both the landing page and brand guide against one tracked asset. Render both at desktop and narrow widths. Inspect headline contrast, keyboard focus, crop, and the readability and scale of the plowing action. Verify packaging and production delivery through the public site's normal workflow.
- When replacing `public/assets/field.jpg`, update the `v` query parameter on both public image links to the first 12 characters of the JPEG's SHA-256. Verify the URL the pages actually request so a cached prior image cannot pass release verification.
