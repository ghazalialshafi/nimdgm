# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Text names for the IR enums (used by the DSL and CLI). Keys are lower-case with '-' and '_' removed.
import ir

const
  roleNames* = [("default", nrDefault), ("latent", nrLatent), ("observed", nrObserved), ("constant", nrConstant),
                ("exposure", nrExposure), ("outcome", nrOutcome), ("confounder", nrConfounder),
                ("adjusted", nrAdjusted), ("process", nrProcess), ("decision", nrDecision),
                ("annotation", nrAnnotation)]
  shapeNames* = [("rectangle", nsRectangle), ("rect", nsRectangle), ("roundedrect", nsRoundedRect),
                 ("rounded", nsRoundedRect), ("oval", nsOval), ("ellipse", nsOval), ("circle", nsCircle),
                 ("diamond", nsDiamond), ("triangle", nsTriangle), ("hexagon", nsHexagon), ("card", nsCard),
                 ("none", nsNone), ("plain", nsNone), ("text", nsNone)]
  lineNames* = [("solid", lsSolid), ("dashed", lsDashed), ("dotted", lsDotted), ("double", lsDouble)]
  routeNames* = [("dagre", rmDagreSpline), ("spline", rmDagreSpline), ("curved", rmCurvedBezier),
                 ("bezier", rmCurvedBezier), ("orthogonal", rmOrthogonal), ("loop", rmSelfLoopArc)]
  markerNames* = [("arrow", mkArrow), ("bar", mkFlatBar), ("flatbar", mkFlatBar), ("diamond", mkHollowDiamond),
                  ("hollowdiamond", mkHollowDiamond), ("circle", mkCircle), ("none", mkNone),
                  ("twohead", mkTwoHead), ("hook", mkHook), ("mapsto", mkMapsTo)]
  placementNames* = [("center", lpCenter), ("centre", lpCenter), ("source", lpNearSource), ("nearsource", lpNearSource),
                     ("target", lpNearTarget), ("neartarget", lpNearTarget), ("offset", lpOffset)]
  sideNames* = [("auto", sideAuto), ("top", sideTop), ("right", sideRight), ("bottom", sideBottom), ("left", sideLeft)]
  directionNames* = [("tb", dirTB), ("td", dirTB), ("bt", dirBT), ("lr", dirLR), ("rl", dirRL)]
  layoutNames* = [("layered", lmLayered), ("dagre", lmLayered), ("grid", lmGrid)]
