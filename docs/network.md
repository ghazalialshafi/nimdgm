# Neural-network architectures (`network` blocks)

A `network` file describes layers and how they connect; nimdgm **infers every tensor shape and parameter count** and draws the
architecture with them. A mistake in the architecture is an error with the layer ids and the line number, not a wrong figure.

```
network "ResNet-18 basic block" {
  direction TB              # TB | LR
  style card                # card (details in the box) | compact (shapes ride on the edges)
  theme okabe_ito
  legend                    # key for the layer families
  input x shape=64x56x56    # channels first, batch omitted: CxHxW, or SxD for sequences
  conv c1 out=64 k=3 p=1 bias=false
  batchnorm bn1
  relu r1
  conv c2 out=64 k=3 p=1 bias=false
  batchnorm bn2
  add sum
  relu out
  x -> c1 -> bn1 -> r1 -> c2 -> bn2 -> sum -> out
  x -> sum                  # a skip connection: drawn dashed because x also feeds c1
}
```

## Layers
`kind id [attr=value ...] ["label"]`

| kind | attributes | output / parameters |
|---|---|---|
| `input` | `shape=` | |
| `conv` (`conv2d`), `convt`, `conv1d` | `out=` `k=3` or `k=3x5` `s=` `p=` (or `p=same`) `bias=` | CxHxW; `k·k·Cin·out (+out)` |
| `linear` (`dense`, `fc`) | `out=` `bias=` | last dim → out; `in·out (+out)`; flatten first for CxHxW |
| `batchnorm`, `layernorm` | | same shape; `2·C` / `2·d` |
| `relu gelu silu sigmoid tanh leakyrelu elu softmax dropout` | `rate=` | same shape |
| `maxpool`, `avgpool` | `k=` `s=` (default k) `p=` | floor((H+2p-k)/s)+1 |
| `globalavgpool`, `flatten`, `reshape to=`, `upsample scale=` | | |
| `embedding` | `vocab=` `dim=` | `[seq, dim]`; `vocab·dim` |
| `attention` (`mha`) | `heads=` | same shape; `4·d²+4·d`; d must divide by heads |
| `add`, `concat axis=` | | inputs must agree (add: identical shapes; concat: equal except along the axis, 0-based) |
| `layer` | `out=SHAPE` `params=N` | a custom block you describe yourself |

Edges are `a -> b -> c` and `a, b -> c`; `-->` forces a dashed edge. The diagram title gains a summary line
(`57.9k parameters · input 1×64×64 → output 1×64×64`; turn off with `summary false`). Other statements: `title "..."`, `wrap N`,
`shapes edges|cards|none`.

## Errors you get instead of wrong pictures
`input shapes differ: 'a' is 3×8×8 but 'b' is 4×8×8` · `kernel 7 (stride 1, padding 0) does not fit an input of size 4` ·
`expects a vector or a sequence x features input ... (add a flatten layer first)` · `model dimension 30 is not divisible by heads=7` ·
`the network has a cycle through layer 'l'` · `layer 'l' has no input` · `cannot reshape 4×4 (16 values) into 3×5 (15 values)`.

Limits: feed-forward graphs only (no recurrence), channels-first conventions, one shape per layer (no batch dimension,
no dilation / groups), and counts are those of the standard layer definitions (check them against your framework for exotic variants).
