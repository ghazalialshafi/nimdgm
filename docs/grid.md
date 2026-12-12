# Commutative diagrams and grid layout

`layout grid` puts every node in a cell instead of running the layered (dagre) algorithm: exact placement for commutative
diagrams, exact sequences, matrices of objects. Giving any node `cell=` switches the diagram to grid mode automatically.

```
diagram "Naturality of $\eta : F \Rightarrow G$" {
  layout grid
  spacing nodes=110 ranks=90          # gap between columns / between rows (px)
  node FA "$F(A)$" cell=0,0
  node FB "$F(B)$" cell=1,0
  node GA "$G(A)$" cell=0,1
  node GB "$G(B)$" cell=1,1
  FA -> FB "$F(f)$"
  GA -> GB "$G(f)$"
  FA -> GA "$\eta_A$"
  FB -> GB "$\eta_B$"
}
```
* `cell=column,row`: integers place a node in a column / row (their width is the widest node in it); fractions such as
  `cell=0.5,1` sit between neighbouring cells. Every node needs a cell; the error lists the ones that miss it.
* Objects are **plain text** (no outline) unless you give a `shape=` or `role=`; arrows stop a few pixels short of them.
* Labels stand **beside** their arrow, away from the diagram centre, and avoid nodes, other labels and other arrows.
  `side=top|bottom|left|right` chooses the side; `at=source|target|offset` still works.
* `bend=N` curves an arrow by N px (positive: to the left of the direction of travel, negative: to the right). A pair of
  opposite arrows with `bend=8` and `bend=8` gives the usual adjunction picture.
* Self-loops (`A -> A`) work as everywhere else and avoid the other arrows.

## Arrow vocabulary
| attribute | result |
|---|---|
| `head=twohead` | ↠ (surjection / epimorphism) |
| `tail=hook` | ↪ (injection / monomorphism) |
| `tail=mapsto` | ↦ |
| `style=dashed` | dashed arrow for the induced / unique morphism (`∃!`) |
| `style=double` or `A == B` | ═ equality (two parallel strokes) |
| `head=none`, `head=arrow\|bar\|diamond\|circle` | any other head; overriding one end keeps the other end's default |

Not (yet) supported: automatic arrow routing around objects (you place the cells), corner marks (⌟ for pullbacks), 2-cells.
