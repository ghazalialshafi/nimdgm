# Math in labels

Any label (node title, subtitle, metric, card row, edge label, group title, legend, diagram title, badge) may contain
inline LaTeX between `$...$`. Plain text and math share one baseline. `\$` is a literal dollar sign; a lone `$` is just a dollar.

```
node s "Sigmoid" subtitle="$\sigma(z) = \frac{1}{1 + e^{-z}}$"
node L "Loss" shape=card row="$\mathcal{L}(w)$|$-\frac{1}{n}\sum_{i=1}^{n} y_i \log \hat{y}_i$"
x -> z "$\times W$"
```
Inside `$...$` the DSL keeps every backslash (so `\nabla`, `\neq`, `\nu` are not mistaken for `\n`); outside math `\n` is a newline.
Bad math is reported when the file is parsed, naming the element: `node 'a' title: math: unknown command \bogus (in $\bogus$)`.

## Supported subset
| group | commands |
|---|---|
| letters | Latin (italic), digits (upright), all Greek (`\alpha … \Omega`, `\varepsilon \vartheta \varphi \varrho …`) |
| structures | `x^2 x_i x_i^2 x'`, `\frac \dfrac \tfrac`, `\binom`, `\sqrt{}` `\sqrt[n]{}`, `\overset \underset \stackrel`, `\xrightarrow[below]{above}` |
| big operators | `\sum \prod \coprod \bigcup \bigcap \bigoplus \bigotimes \bigvee \bigwedge` (limits above/below), `\int \iint \iiint \oint` (limits at the side), `\lim \max \min \sup \inf \argmax \argmin` (limits below) |
| accents | `\hat \widehat \bar \overline \underline \tilde \widetilde \vec \overrightarrow \dot \ddot \check \breve \acute \grave` |
| delimiters | `\left … \right` with `( ) [ ] \{ \} | \| \langle \rangle \lfloor \rfloor \lceil \rceil .`; they stretch to the content |
| matrices | `matrix pmatrix bmatrix Bmatrix vmatrix Vmatrix cases` with `&` and `\\` |
| fonts | `\mathrm \mathbf \mathit \mathsf \mathtt \boldsymbol \bm \text \operatorname`, `\mathcal \mathscr`, `\mathbb`, `\mathfrak` (true Unicode math alphabets) |
| symbols | about 150: relations, operators, arrows (`\to \mapsto \Rightarrow \hookrightarrow …`), `\infty \partial \nabla \forall \exists \ell \hbar …` |
| functions | `\sin \cos \tan \log \ln \exp \det \dim \gcd \ker \Pr \softmax \diag \tr \rank \sgn …` (upright) |
| spacing | `\, \: \; \! \  \quad \qquad ~`, plus TeX's automatic spacing around relations and binary operators |

Not supported (reported as errors, never silently dropped): `\color`, `\begin{align}`, `\substack`, `\overbrace`, `\tikz`, user macros.

## Fonts
Text is set in DejaVu: Sans (+Bold for titles), Serif / Serif Italic / Bold / Bold Italic for math, and DejaVu Math TeX Gyre for
script / fraktur / double-struck letters and as a symbol fallback. They are looked up **next to the `--font` file**
(`fonts/` in this repository); a missing sibling falls back to the main font, so a single TTF still works.

## Plugging in another typesetter
The seam is `core/mathtext.Box`: positioned glyph runs, rules, dots and stroked paths in px. Assign `mathBackend`
(`proc(latex: string, size: float): Box`) to replace the native typesetter, e.g. with an adapter over a full LaTeX
engine such as RaTeX's display list. Nothing else in nimdgm needs to change.
