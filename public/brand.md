# Plow brand guide

Open the [visual brand guide](brand/) for examples and downloadable wordmarks.

## Identity

**Name** · Plow in prose. Use **plow** for the lowercase wordmark.

**Tagline** · Know your ground.

**Brand idea** · Good code starts with good ground. The codebase, verification, CI/CD, and tools shape what coding agents can do.

**Audience** · Engineering teams using coding agents who want to ship faster and spend less time worrying about where work is getting stuck.

**Voice** · Calm, observant, and grounded in the work. Use concrete words like *work*, *checks*, *release*, and *wait*. Use the farming metaphor for the brand thought and describe what Plow sees in plain English.

## Wordmark and type

- Set **plow** and display headlines in **Young Serif Regular (400)**. Use the lowercase wordmark on its own with clear space of roughly one lowercase letter around it. Use Ink on White or Original Cream on Wet Earth. On The Long Field, use Ink on light crops and Original Cream on dark crops. The landing page uses Ink on its lightened desktop and phone crops. Transparent wordmarks are supplied in [Ink](assets/plow-ink.png) and [Original Cream](assets/plow-cream.png).
- Use **Young Serif Regular (400)** for main copy, including the intro at 17–23 px on the landing page. Use **Source Serif 4 Regular (400)** with optical sizing at 12–14 px for labels, timestamps, and controls.
- At a 1,440 px composition width, use roughly 86 px for the hero, 58 px for dashboard headlines, and 42 px for the wordmark. At a 375 px width, use 34 px for the hero, 32 px for dashboard headlines, and 24 px for the wordmark.

## Color

| Color | Hex | Role |
| --- | --- | --- |
| Wet Earth | `#392820` | Dark supporting surfaces |
| Ink | `#1A130D` | Text on light and accent fills, dark dashboard canvas and cards |
| White | `#FFFFFF` | Main light background |
| Meadow | `#6A934F` | Primary accent and action fill |
| Original Cream | `#FFF4DF` | Warm text and accents on Wet Earth |

Ink labels reach 5.16:1 on Meadow. Meadow reaches 3.56:1 on White, 3.26:1 on Original Cream, and 3.94:1 on Wet Earth for graphical accents. Original Cream reaches 12.85:1 on Wet Earth and 1.09:1 on White. Use Ink or Wet Earth where a meaningful edge needs contrast on a light surface. Plow chart component choices are open.

Plow supports the dark dashboard theme. Use Ink for the canvas, dashboard cards, and top and side navigation. Use Original Cream for text and Meadow for primary actions.

### Baltic Light dashboard palette

Use Ink (`#1A130D`) for the treemap card and Wet Earth (`#392820`) for the Tests, Builds, and Other waits group backgrounds.

| Data role | Color | Hex |
| --- | --- | --- |
| Provider run | Meadow | `#6A934F` |
| Tests | Slate Blue | `#92A5D5` |
| Builds | Muted Orchid | `#C685C6` |
| Other operations and system waits | Pale Sage | `#A3B395` |
| Waiting on a person | Golden Wheat | `#D1C66B` |

Use the family colors for summaries. Use the quieter shades below for treemap subtypes. Meadow and Golden Wheat are single fills for provider activity and waits on a person.

| Treemap group | Subtype | Hex |
| --- | --- | --- |
| Tests | Unit | `#6D7FAA` |
| Tests | Integration | `#828BAF` |
| Tests | End-to-end | `#9196AE` |
| Builds | Compile | `#A36E9D` |
| Builds | Package | `#AE82A5` |
| Other waits | Runner wait | `#7C826B` |
| Other waits | Registry wait | `#95977F` |

Use the same operation color for local commands and CI jobs. Keep the queued or running phase and the exact operation or wait cause in the label or details. Use Ink for tile labels and Original Cream for group headings.

### Line charts

Draw line charts without dots or point markers. Show isolated measurements in the chart’s data view or details.

### Percentile charts

Use solid lines for percentiles and the three Slate Blue shades in ascending order. Use `#6D7FAA` for p50, `#828BAF` for p90, and `#9196AE` for p95. Shade from zero to the lowest line and between successive percentiles. Leave gaps where no measurement exists.

When showing counts alongside percentiles, draw muted Pale Sage (`#A3B395`) bars behind the shaded bands. Align bars and lines to the same dates, label the count axis separately on the right, and show both measures in the tooltip.

### Confirmed failures

Keep the operation's category color on its tile. Use a **Failed** label with an Original Cream fill (`#FFF4DF`), Ink text and outline (`#1A130D`), and an inset Signal Red side rule (`#C52D20`). Ink text reaches 16.85:1 against Original Cream, and Signal Red reaches 5.11:1 against it.

### Missing evidence

For a bounded evidence gap, draw an empty tile with a dashed Original Cream outline (`#FFF4DF`). Keep the interior transparent and place **? Evidence gap** outside the outline. When the clocks needed to place the gap are missing, show **Missing clocks** in the coverage note and leave the gap unplaced.

## Artwork

**The Long Field** opens the page. Give the sky and fields most of the frame. Keep the horizon low and the plow team small enough that the landscape sets the scale. Leave a quiet cloud area for the headline. Use **Wet Iron** to show the blade turning soil and **The Plowman’s Hands** for a supporting close-up.

- Study Friedrich’s low horizons, reflective water, and layers of atmosphere. Give the nearest forms more detail. Let the far field and clouds soften into the horizon.
- Prove the brushwork in a small crop first. Use distinct marks for wheat and soil, with thinner, quieter paint in the sky. Keep the plowman, implement, and horse visually connected.
- Let wheat gold lead when it suits the light. Grade existing colors locally, with Ink in the furrow and Original Cream where the light catches. Use the core palette as guidance and measure Golden Wheat independently when comparing grades.
- Review the painting at full size and in the actual desktop and phone crops. Keep the working group readable and check text contrast over the art. Use the [Plow artwork skill](enablement/artwork/SKILL.md) for reference study, grading, and review.

## Stable page layout

At a given viewport size, keep the page frame and surrounding regions in place during pointer and keyboard interactions. A control should change the content it acts on without shifting unrelated headings, controls, or panels.

- Within a panel, users can scroll, filter, sort, expand, or collapse its content. Let results reflow inside that panel. When a filter removes a row, remove its space as well.
- Use a stable container for lists, results, and feedback that change independently of the page. Use internal scrolling or pagination when content exceeds it, and reserve scrollbar space where a scrollbar can appear.
- A disclosure can open or close intentionally within the region it belongs to. If that would push unrelated regions around, give it a reserved area or a dedicated panel.
- At each supported breakpoint, check the bounds of the affected container and its surroundings across pointer and keyboard interactions. Also check that the content inside the container updates as expected.

## Homepage copy

> **Unblock your agents**
>
> Plow shows what to fix first to save your coding agents time and tokens.

**Primary action** · See what to fix. Lead with one list of time and spend bottlenecks, then show separate breakdowns and the thread timeline. Explain how a daily coding agent run can act on the top finding. Use Wet Iron and a contact action in the footer.

See the [landing-page reference](index.html) and the artwork and font licenses in [assets](assets/).

## Hosting

The landing page is at `/` and the visual guide is at `/brand/`. Both use local artwork and font assets. The landing dashboard illustrates findings and their supporting data in HTML. See the [public site delivery guide](enablement/README.md) for packaging, Compose and verification.
