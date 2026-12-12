# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Publication-ready, colourblind-safe themes. Every theme maps each semantic `NodeRole` to a style, so a
## diagram stays readable when the shapes are the same and only the roles differ.
##   publication_bw  grayscale for print (roles differ by grey level + line style, never by hue)
##   okabe_ito       the Okabe-Ito colourblind-safe palette (Nature Methods standard)
##   academic_blue   restrained navy/blue journal look
##   dark_slate      dark background, Okabe-Ito accents
import std/[strutils, options]
import ../engine/color
import ir

type
  RoleStyle* = object
    fill*, stroke*, text*: Color
    dashed*: bool
    doubleBorder*: bool
    noBorder*: bool

  Theme* = object
    name*: string
    background*, text*, mutedText*, line*, edgeLabelBg*: Color
    nodeFill*, nodeStroke*: Color
    containerFill*, containerStroke*, containerText*: Color
    cardHeaderFill*, cardHeaderText*, cardDivider*: Color
    badgeFill*, badgeText*: Color
    roles*: array[NodeRole, RoleStyle]
    fontSize*: float
    strokeWidth*, lineWidth*: float
    radius*: float
    wrapWidth*: float                   ## text wraps at this width (px)

const themeNames* = ["publication_bw", "okabe_ito", "academic_blue", "dark_slate"]

func hx(s: string): Color = parseColor(s)

# Okabe & Ito (2008) palette
let oiBlack = hx("#000000")
let oiOrange = hx("#E69F00")
let oiSky = hx("#56B4E9")
let oiGreen = hx("#009E73")
let oiYellow = hx("#F0E442")
let oiBlue = hx("#0072B2")
let oiVermillion = hx("#D55E00")
let oiPurple = hx("#CC79A7")

proc gray(v: int): Color = rgba(uint8(v), uint8(v), uint8(v))

proc accentRole(accent, bg, text: Color, tintAmount = 0.80, dashed = false, dbl = false): RoleStyle =
  RoleStyle(fill: mix(accent, bg, tintAmount), stroke: accent, text: text, dashed: dashed, doubleBorder: dbl)

proc baseTheme(name: string, bg, text, muted, line: Color): Theme =
  Theme(name: name, background: bg, text: text, mutedText: muted, line: line, edgeLabelBg: bg,
        fontSize: 14, strokeWidth: 1.6, lineWidth: 1.6, radius: 8, wrapWidth: 210,
        badgeFill: line, badgeText: bg)

proc publicationBw(): Theme =
  let white = gray(255); let black = gray(0)
  result = baseTheme("publication_bw", white, black, gray(90), black)
  result.nodeFill = white; result.nodeStroke = black
  result.containerFill = gray(247); result.containerStroke = gray(60); result.containerText = black
  result.cardHeaderFill = gray(40); result.cardHeaderText = white; result.cardDivider = gray(150)
  result.badgeFill = black; result.badgeText = white
  let plain = RoleStyle(fill: white, stroke: black, text: black)
  for r in NodeRole: result.roles[r] = plain
  result.roles[nrObserved].fill = gray(238)
  result.roles[nrLatent].fill = white
  result.roles[nrConstant].fill = gray(215)
  result.roles[nrExposure].fill = gray(208)
  result.roles[nrOutcome].fill = gray(150)
  result.roles[nrConfounder] = RoleStyle(fill: gray(246), stroke: black, text: black, dashed: true)
  result.roles[nrAdjusted] = RoleStyle(fill: gray(238), stroke: black, text: black, doubleBorder: true)
  result.roles[nrProcess].fill = white
  result.roles[nrDecision].fill = gray(240)
  result.roles[nrAnnotation] = RoleStyle(fill: white, stroke: gray(110), text: gray(70), dashed: true, noBorder: true)

proc okabeRoles(t: var Theme, bg, text: Color, tint: float) =
  t.roles[nrDefault] = RoleStyle(fill: t.nodeFill, stroke: t.nodeStroke, text: text)
  t.roles[nrObserved] = accentRole(oiSky, bg, text, tint)
  t.roles[nrLatent] = accentRole(oiPurple, bg, text, tint)
  t.roles[nrConstant] = accentRole(oiYellow, bg, text, tint)
  t.roles[nrExposure] = accentRole(oiBlue, bg, text, tint)
  t.roles[nrOutcome] = accentRole(oiVermillion, bg, text, tint)
  t.roles[nrConfounder] = accentRole(oiOrange, bg, text, tint, dashed = true)
  t.roles[nrAdjusted] = accentRole(oiGreen, bg, text, tint, dbl = true)
  t.roles[nrProcess] = RoleStyle(fill: t.nodeFill, stroke: t.nodeStroke, text: text)
  t.roles[nrDecision] = accentRole(oiYellow, bg, text, tint)
  t.roles[nrAnnotation] = RoleStyle(fill: bg, stroke: t.mutedText, text: t.mutedText, dashed: true, noBorder: true)

proc okabeIto(): Theme =
  let white = gray(255)
  result = baseTheme("okabe_ito", white, hx("#1a1a1a"), hx("#555555"), hx("#333333"))
  result.nodeFill = white; result.nodeStroke = hx("#333333")
  result.containerFill = hx("#f6f6f6"); result.containerStroke = hx("#777777"); result.containerText = hx("#333333")
  result.cardHeaderFill = oiBlue; result.cardHeaderText = white; result.cardDivider = hx("#bbbbbb")
  result.okabeRoles(white, hx("#1a1a1a"), 0.82)

proc academicBlue(): Theme =
  let white = gray(255)
  let navy = hx("#1f3a5f"); let blue = hx("#3b6ea8"); let pale = hx("#e8f0fa")
  result = baseTheme("academic_blue", white, hx("#1b2a41"), hx("#5b6b80"), hx("#3d4f66"))
  result.nodeFill = pale; result.nodeStroke = navy
  result.containerFill = hx("#f5f8fc"); result.containerStroke = hx("#7f9cc0"); result.containerText = navy
  result.cardHeaderFill = navy; result.cardHeaderText = white; result.cardDivider = hx("#aebfd6")
  let plain = RoleStyle(fill: pale, stroke: navy, text: result.text)
  for r in NodeRole: result.roles[r] = plain
  result.roles[nrObserved] = RoleStyle(fill: white, stroke: navy, text: result.text)
  result.roles[nrLatent] = RoleStyle(fill: hx("#dbe7f6"), stroke: blue, text: result.text)
  result.roles[nrConstant] = RoleStyle(fill: hx("#f3f6fa"), stroke: blue, text: result.text)
  result.roles[nrExposure] = RoleStyle(fill: hx("#b9d1ee"), stroke: navy, text: result.text)
  result.roles[nrOutcome] = RoleStyle(fill: navy, stroke: navy, text: white)
  result.roles[nrConfounder] = RoleStyle(fill: hx("#eef3f9"), stroke: blue, text: result.text, dashed: true)
  result.roles[nrAdjusted] = RoleStyle(fill: pale, stroke: navy, text: result.text, doubleBorder: true)
  result.roles[nrProcess] = RoleStyle(fill: white, stroke: navy, text: result.text)
  result.roles[nrDecision] = RoleStyle(fill: hx("#dbe7f6"), stroke: navy, text: result.text)
  result.roles[nrAnnotation] = RoleStyle(fill: white, stroke: result.mutedText, text: result.mutedText, dashed: true, noBorder: true)

proc darkSlate(): Theme =
  let bg = hx("#0f172a"); let text = hx("#e2e8f0")
  result = baseTheme("dark_slate", bg, text, hx("#94a3b8"), hx("#94a3b8"))
  result.nodeFill = hx("#1e293b"); result.nodeStroke = hx("#94a3b8")
  result.containerFill = hx("#162033"); result.containerStroke = hx("#64748b"); result.containerText = hx("#cbd5e1")
  result.cardHeaderFill = oiBlue; result.cardHeaderText = hx("#ffffff"); result.cardDivider = hx("#475569")
  result.badgeFill = oiYellow; result.badgeText = hx("#0f172a")
  result.okabeRoles(bg, text, 0.68)

proc themeByName*(name: string): Theme =
  case name.toLowerAscii.replace("-", "_")
  of "publication_bw", "bw", "print": publicationBw()
  of "okabe_ito", "okabe", "colorblind", "": okabeIto()
  of "academic_blue", "academic": academicBlue()
  of "dark_slate", "dark": darkSlate()
  else: raise newException(ValueError, "unknown theme '" & name & "' (available: " & @themeNames.join(", ") & ")")

proc roleStyle*(t: Theme, n: Node): RoleStyle =
  ## Role style with the node's own overrides applied.
  result = t.roles[n.role]
  if n.style.fill.isSome: result.fill = n.style.fill.get
  if n.style.stroke.isSome: result.stroke = n.style.stroke.get
  if n.style.text.isSome: result.text = n.style.text.get
  if n.style.dashed: result.dashed = true
  if n.style.doubleBorder: result.doubleBorder = true
  if n.style.solid: result.dashed = false; result.doubleBorder = false
