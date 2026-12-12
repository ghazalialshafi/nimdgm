# Third-party components

nimdgm bundles or derives from the following. Please check each project for its authoritative license text.

| Component | Where | Use | License |
|---|---|---|---|
| **DejaVu Sans** | `fonts/DejaVuSans.ttf` | default text font | DejaVu Fonts License (Bitstream Vera licence with public-domain DejaVu changes) — <https://dejavu-fonts.github.io/License.html> |
| **Noto Color Emoji** | `fonts/NotoColorEmoji-Regular.ttf` | colour emoji glyphs (OpenType-SVG) | SIL Open Font License 1.1 — text in `fonts/OFL-NotoColorEmoji.txt` |
| **nanosvg** (Nim port, `nanosvg-nim`) | `src/engine/purevg/nanosvg.nim` | SVG parsing (paths, transforms, styles, gradients) for emoji and pictures | Nim port is the project author's own work |
| **dagre_nim** | `dagre_nim/` | graph layout (a Nim port of dagre) by Ghazali | MIT |

If you redistribute nimdgm, ship the font licences next to the fonts.

## Test-time oracle (not part of nimdgm)
`tools/causal_oracle/setup.sh` clones **dagitty** (github.com/jtextor/dagitty, GPL-2) and installs **networkx** (BSD-3) so the
causal algorithms can be fuzzed against them. Nothing from either project is copied or redistributed; `tests/data/causal_golden.json`
contains only the *answers* those implementations computed for randomly generated graphs.

Likewise `tools/sem_oracle/` uses **R / lavaan** (GPL >= 2) as a test oracle for the SEM analysis; nothing of lavaan is copied or
redistributed, and `tests/data/sem_golden.json` holds only the numbers (df, rank deficiency) it computed for random model strings.

## Fonts in `fonts/`
| file | origin | licence |
|---|---|---|
| `DejaVuSans.ttf`, `DejaVuSans-Bold.ttf`, `DejaVuSerif*.ttf` | DejaVu fonts (Bitstream Vera derivative) | Bitstream Vera licence + public-domain DejaVu changes; text in `LICENSE-DejaVu.txt` |
| `DejaVuMathTeXGyre.ttf` | DejaVu Math TeX Gyre (from the `fonts-dejavu-extra` package) | The Debian copyright file shipped as `LICENSE-DejaVu-extra.txt` states the Bitstream Vera licence; the font also incorporates TeX Gyre glyph designs (GUST Font License). **Verify the upstream licence of this file before redistributing the repository.** |
| `NotoColorEmoji-Regular.ttf` | Noto Color Emoji | SIL OFL 1.1 |
