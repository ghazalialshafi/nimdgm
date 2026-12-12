# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Plane geometry used by the layout driver and painter: points, cubic Bézier chains,
## Catmull-Rom smoothing, trimming, sampling and ray/outline intersection.
import std/math

type
  Pt* = object
    x*, y*: float
  Rect* = object
    x*, y*, w*, h*: float          ## top-left corner + size
  Cubic* = object
    p0*, p1*, p2*, p3*: Pt
  Path* = seq[Cubic]               ## connected chain: segs[i].p3 == segs[i+1].p0

func pt*(x, y: float): Pt {.inline.} = Pt(x: x, y: y)
func `+`*(a, b: Pt): Pt {.inline.} = pt(a.x + b.x, a.y + b.y)
func `-`*(a, b: Pt): Pt {.inline.} = pt(a.x - b.x, a.y - b.y)
func `*`*(a: Pt, k: float): Pt {.inline.} = pt(a.x * k, a.y * k)
func dot*(a, b: Pt): float {.inline.} = a.x * b.x + a.y * b.y
func cross*(a, b: Pt): float {.inline.} = a.x * b.y - a.y * b.x
func len*(a: Pt): float {.inline.} = sqrt(a.x * a.x + a.y * a.y)
func dist*(a, b: Pt): float {.inline.} = (a - b).len
func lerp*(a, b: Pt, t: float): Pt {.inline.} = pt(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
func norm*(a: Pt): Pt =
  let l = a.len
  if l < 1e-12: pt(0, 0) else: pt(a.x / l, a.y / l)
func perp*(a: Pt): Pt {.inline.} = pt(-a.y, a.x)       ## rotated +90° (screen coords: clockwise)

func rect*(cx, cy, w, h: float): Rect = Rect(x: cx - w / 2, y: cy - h / 2, w: w, h: h)
func cx*(r: Rect): float {.inline.} = r.x + r.w / 2
func cy*(r: Rect): float {.inline.} = r.y + r.h / 2
func center*(r: Rect): Pt {.inline.} = pt(r.cx, r.cy)
func right*(r: Rect): float {.inline.} = r.x + r.w
func bottom*(r: Rect): float {.inline.} = r.y + r.h
func inflate*(r: Rect, d: float): Rect = Rect(x: r.x - d, y: r.y - d, w: r.w + 2 * d, h: r.h + 2 * d)
func contains*(r: Rect, p: Pt): bool = p.x >= r.x and p.x <= r.right and p.y >= r.y and p.y <= r.bottom
func union*(a, b: Rect): Rect =
  let x0 = min(a.x, b.x); let y0 = min(a.y, b.y)
  Rect(x: x0, y: y0, w: max(a.right, b.right) - x0, h: max(a.bottom, b.bottom) - y0)

func cubic*(a, b, c, d: Pt): Cubic = Cubic(p0: a, p1: b, p2: c, p3: d)
func lineCubic*(a, b: Pt): Cubic = cubic(a, lerp(a, b, 1.0 / 3), lerp(a, b, 2.0 / 3), b)

func at*(c: Cubic, t: float): Pt =
  let u = 1 - t
  let a = u * u * u; let b = 3 * u * u * t; let d = 3 * u * t * t; let e = t * t * t
  pt(a * c.p0.x + b * c.p1.x + d * c.p2.x + e * c.p3.x,
     a * c.p0.y + b * c.p1.y + d * c.p2.y + e * c.p3.y)

func tangent*(c: Cubic, t: float): Pt =
  ## Unit tangent at t (falls back to the chord for degenerate control polygons).
  let u = 1 - t
  let d = (c.p1 - c.p0) * (3 * u * u) + (c.p2 - c.p1) * (6 * u * t) + (c.p3 - c.p2) * (3 * t * t)
  if d.len < 1e-9: norm(c.p3 - c.p0) else: norm(d)

func split*(c: Cubic, t: float): (Cubic, Cubic) =
  let p01 = lerp(c.p0, c.p1, t); let p12 = lerp(c.p1, c.p2, t); let p23 = lerp(c.p2, c.p3, t)
  let a = lerp(p01, p12, t); let b = lerp(p12, p23, t)
  let m = lerp(a, b, t)
  (cubic(c.p0, p01, a, m), cubic(m, b, p23, c.p3))

func approxLen*(c: Cubic, n = 24): float =
  var prev = c.p0
  for i in 1 .. n:
    let p = c.at(i / n)
    result += dist(prev, p)
    prev = p

func pathLen*(p: Path): float =
  for c in p: result += c.approxLen

func pathPointAt*(p: Path, frac: float): tuple[pos, dir: Pt] =
  ## Point and unit tangent at `frac` (0..1) of the arc length of the chain.
  if p.len == 0: return (pt(0, 0), pt(1, 0))
  var target = clamp(frac, 0.0, 1.0) * p.pathLen
  for i, c in p:
    let l = c.approxLen
    if target <= l or i == p.high:
      # bisect for the parameter at arc length `target`
      var lo = 0.0; var hi = 1.0
      for _ in 0 ..< 24:
        let mid = (lo + hi) / 2
        let (a, _) = c.split(mid)
        if a.approxLen < target: lo = mid else: hi = mid
      let t = (lo + hi) / 2
      return (c.at(t), c.tangent(t))
    target -= l

func nearestFrac*(p: Path, q: Pt): float =
  ## Arc-length fraction (0..1) of the point on the chain closest to q (polyline approximation).
  let total = max(p.pathLen, 1e-9)
  var acc = 0.0
  var best = Inf
  for c in p:
    var prev = c.p0
    for i in 1 .. 24:
      let cur = c.at(i / 24)
      let seg = dist(prev, cur)
      # project q onto the little segment
      let d = cur - prev
      let t = if seg < 1e-12: 0.0 else: clamp(dot(q - prev, d) / (seg * seg), 0.0, 1.0)
      let dd = dist(q, prev + d * t)
      if dd < best:
        best = dd
        result = (acc + seg * t) / total
      acc += seg
      prev = cur

func trimEnd*(p: Path, d: float): Path =
  ## Removes `d` units of arc length from the end of the chain.
  result = p
  var remaining = d
  while result.len > 0 and remaining > 0:
    let c = result[^1]
    let l = c.approxLen
    if l <= remaining + 1e-9:
      remaining -= l
      if result.len == 1:
        result[0] = lineCubic(c.p0, c.p0)   # fully consumed: collapse to a point
        return
      result.setLen(result.len - 1)
    else:
      var lo = 0.0; var hi = 1.0
      for _ in 0 ..< 24:
        let mid = (lo + hi) / 2
        if c.split(mid)[0].approxLen < l - remaining: lo = mid else: hi = mid
      result[^1] = c.split((lo + hi) / 2)[0]
      return

func trimStart*(p: Path, d: float): Path =
  var rev: Path
  for i in countdown(p.high, 0):
    let c = p[i]
    rev.add cubic(c.p3, c.p2, c.p1, c.p0)
  var t = trimEnd(rev, d)
  for i in countdown(t.high, 0):
    let c = t[i]
    result.add cubic(c.p3, c.p2, c.p1, c.p0)

func smoothThrough*(pts: seq[Pt], tension = 0.5): Path =
  ## Catmull-Rom spline through the points as a cubic chain (interpolates every input point).
  if pts.len < 2: return
  if pts.len == 2: return @[lineCubic(pts[0], pts[1])]
  for i in 0 ..< pts.high:
    let p0 = if i == 0: pts[0] else: pts[i - 1]
    let p1 = pts[i]; let p2 = pts[i + 1]
    let p3 = if i + 2 > pts.high: pts[^1] else: pts[i + 2]
    let k = tension / 3 * 2        # 0.5 tension -> classic Catmull-Rom (1/6 of the chord difference)
    result.add cubic(p1, p1 + (p2 - p0) * (k / 2), p2 - (p3 - p1) * (k / 2), p2)

func basisThrough*(input: seq[Pt]): Path =
  ## Uniform cubic B-spline in the style of d3.curveBasis: smooth, tangent to the first and last
  ## segment, approximating (not interpolating) the interior points. Two points give a straight line.
  var pts: seq[Pt]
  for p in input:
    if pts.len == 0 or dist(pts[^1], p) > 1e-9: pts.add p
  if pts.len < 2: return
  if pts.len == 2: return @[lineCubic(pts[0], pts[1])]
  var cur = pts[0]
  proc lineTo(path: var Path, c: var Pt, p: Pt) =
    path.add lineCubic(c, p); c = p
  proc bez(path: var Path, c: var Pt, p0, p1, p: Pt) =
    let e = pt((p0.x + 4 * p1.x + p.x) / 6, (p0.y + 4 * p1.y + p.y) / 6)
    path.add cubic(c, pt((2 * p0.x + p1.x) / 3, (2 * p0.y + p1.y) / 3), pt((p0.x + 2 * p1.x) / 3, (p0.y + 2 * p1.y) / 3), e)
    c = e
  result.lineTo(cur, pt((5 * pts[0].x + pts[1].x) / 6, (5 * pts[0].y + pts[1].y) / 6))
  for i in 2 ..< pts.len: result.bez(cur, pts[i - 2], pts[i - 1], pts[i])
  result.bez(cur, pts[^2], pts[^1], pts[^1])
  result.lineTo(cur, pts[^1])

func polyline*(pts: seq[Pt]): Path =
  for i in 0 ..< pts.high: result.add lineCubic(pts[i], pts[i + 1])

func roundedPolyline*(pts: seq[Pt], radius: float): Path =
  ## Straight runs joined by quarter-round corners (used for orthogonal routing).
  if pts.len < 3: return polyline(pts)
  var cur = pts[0]
  for i in 1 ..< pts.high:
    let a = pts[i - 1]; let b = pts[i]; let c = pts[i + 1]
    let r = min(radius, min(dist(a, b), dist(b, c)) / 2)
    let inP = b - norm(b - a) * r
    let outP = b + norm(c - b) * r
    if dist(cur, inP) > 1e-9: result.add lineCubic(cur, inP)
    result.add cubic(inP, lerp(inP, b, 0.55), lerp(outP, b, 0.55), outP)
    cur = outP
  result.add lineCubic(cur, pts[^1])

func bounds*(c: Cubic, n = 20): Rect =
  var x0 = c.p0.x; var x1 = x0; var y0 = c.p0.y; var y1 = y0
  for i in 1 .. n:
    let p = c.at(i / n)
    x0 = min(x0, p.x); x1 = max(x1, p.x); y0 = min(y0, p.y); y1 = max(y1, p.y)
  Rect(x: x0, y: y0, w: x1 - x0, h: y1 - y0)

func pathBounds*(p: Path): Rect =
  for i, c in p:
    let b = c.bounds
    result = if i == 0: b else: union(result, b)

func hitsRect*(c: Cubic, r: Rect, samples = 32): bool =
  for i in 0 .. samples:
    if r.contains(c.at(i / samples)): return true

func pathHitsRect*(p: Path, r: Rect): bool =
  for c in p:
    if c.hitsRect(r): return true

# ---- ray / outline intersection (all rays start at the shape centre) -------------------------------

func rayRect*(r: Rect, toward: Pt): Pt =
  let c = r.center
  let d = toward - c
  if abs(d.x) < 1e-12 and abs(d.y) < 1e-12: return pt(c.x, r.y)
  let sx = if abs(d.x) < 1e-12: Inf else: (r.w / 2) / abs(d.x)
  let sy = if abs(d.y) < 1e-12: Inf else: (r.h / 2) / abs(d.y)
  c + d * min(sx, sy)

func rayEllipse*(r: Rect, toward: Pt): Pt =
  let c = r.center
  let d = toward - c
  if d.len < 1e-12: return pt(c.x, r.y)
  let a = r.w / 2; let b = r.h / 2
  let s = 1.0 / sqrt((d.x * d.x) / (a * a) + (d.y * d.y) / (b * b))
  c + d * s

func rayPolygon*(poly: seq[Pt], center, toward: Pt): Pt =
  ## Intersection of the ray center->toward with the polygon boundary (nearest exit; polygon star-shaped about center).
  let d = toward - center
  var best = Inf
  for i in 0 ..< poly.len:
    let a = poly[i]; let b = poly[(i + 1) mod poly.len]
    let e = b - a
    let den = cross(d, e)
    if abs(den) < 1e-12: continue
    let t = cross(a - center, e) / den        # along the ray
    let u = cross(a - center, d) / den        # along the edge
    if t >= 0 and u >= -1e-9 and u <= 1 + 1e-9: best = min(best, t)
  if best == Inf: center else: center + d * best

func segHitsRect*(a, b: Pt, r: Rect): bool =
  for i in 0 .. 16:
    if r.contains(lerp(a, b, i / 16)): return true
