# Themes

| name | use |
|---|---|
| `publication_bw` | grayscale print: roles differ by grey level and line style (dashed confounders, double-bordered adjusted nodes), never by hue |
| `okabe_ito` (default) | the Okabe–Ito colourblind-safe palette: exposure blue, outcome vermillion, confounder orange (dashed), adjusted bluish-green (double border), latent reddish-purple, observed sky blue, constant yellow |
| `academic_blue` | restrained navy/blue journal look |
| `dark_slate` | dark background with Okabe–Ito accents |

Choose with `theme NAME` in the diagram, `--theme=NAME` on the CLI (wins), or `RenderOptions.themeName`.
Per node overrides: `fill`, `stroke`, `text`, `dashed`, `double`. A `Theme` is a plain object; build your own by
starting from `themeByName(...)` and changing fields, then call `layoutGraph` and `paintGraph` directly.
