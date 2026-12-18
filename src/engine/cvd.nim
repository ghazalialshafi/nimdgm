# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Colour-vision-deficiency and grayscale previews.
##
## Dichromacy is simulated with the Machado, Oliveira & Fernandes (2009) matrices at severity 1.0, applied to LINEAR
## sRGB, which is how the model is defined. Grayscale is the WCAG relative luminance (Rec. 709 weights in linear light)
## re-encoded to sRGB, i.e. what a black-and-white print of the figure shows. These are previews for checking a figure,
## not a medical or perceptual guarantee: real colour vision varies between people.
import std/[math, strutils]

type
  Vision* = enum
    vnNormal, vnProtanopia, vnDeuteranopia, vnTritanopia, vnGrayscale

const machado: array[Vision, array[3, array[3, float]]] = [
  [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]],
  [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]],
  [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.011820, 0.042940, 0.968881]],
  [[1.255528, -0.076749, -0.178779], [-0.078411, 0.930809, 0.147602], [0.004733, 0.691367, 0.303900]],
  [[0.2126, 0.7152, 0.0722], [0.2126, 0.7152, 0.0722], [0.2126, 0.7152, 0.0722]]]

proc parseVision*(s: string, v: var Vision): bool =
  case s.toLowerAscii
  of "protanopia", "protan", "protanomaly": v = vnProtanopia
  of "deuteranopia", "deutan", "deuteranomaly": v = vnDeuteranopia
  of "tritanopia", "tritan", "tritanomaly": v = vnTritanopia
  of "grayscale", "greyscale", "gray", "grey": v = vnGrayscale
  of "normal", "none", "": v = vnNormal
  else: return false
  true

proc toLinear(v: uint8): float =
  let s = float(v) / 255.0
  if s <= 0.04045: s / 12.92 else: pow((s + 0.055) / 1.055, 2.4)

let linTable = block:
  var t: array[256, float]
  for i in 0 .. 255: t[i] = toLinear(uint8(i))
  t

proc fromLinear(x: float): uint8 =
  let c = min(1.0, max(0.0, x))
  let s = if c <= 0.0031308: c * 12.92 else: 1.055 * pow(c, 1.0 / 2.4) - 0.055
  uint8(min(255.0, floor(s * 255.0 + 0.5)))

proc simulateRgb*(v: Vision, r, g, b: uint8): array[3, uint8] =
  if v == vnNormal: return [r, g, b]
  let lr = linTable[int(r)]; let lg = linTable[int(g)]; let lb = linTable[int(b)]
  let m = machado[v]
  for k in 0 .. 2: result[k] = fromLinear(m[k][0] * lr + m[k][1] * lg + m[k][2] * lb)

proc simulateRgba*(v: Vision, px: ptr UncheckedArray[byte], count: int) =
  ## In place on straight RGBA8 pixels (alpha is kept). Antialiased diagrams have few distinct colours, so the exact
  ## per-colour result is cached in a small direct-mapped table.
  if v == vnNormal or count <= 0: return
  const slots = 1 shl 16
  var keys = newSeq[uint32](slots)            # key + 1, 0 = empty
  var vals = newSeq[uint32](slots)
  for i in 0 ..< count:
    let o = i * 4
    let key = (uint32(px[o]) shl 16) or (uint32(px[o + 1]) shl 8) or uint32(px[o + 2])
    let h = int(((key * 2654435761'u32) shr 16) and uint32(slots - 1))
    var packed: uint32
    if keys[h] == key + 1: packed = vals[h]
    else:
      let s = simulateRgb(v, px[o], px[o + 1], px[o + 2])
      packed = (uint32(s[0]) shl 16) or (uint32(s[1]) shl 8) or uint32(s[2])
      keys[h] = key + 1; vals[h] = packed
    px[o] = byte(packed shr 16); px[o + 1] = byte(packed shr 8); px[o + 2] = byte(packed)

proc simulateRgba*(v: Vision, rgba: var seq[byte]) =
  if rgba.len > 0: simulateRgba(v, cast[ptr UncheckedArray[byte]](addr rgba[0]), rgba.len div 4)

proc contrastRatio*(l1, l2: float): float =
  ## WCAG 2.x contrast ratio of two relative luminances (1 .. 21).
  let hi = max(l1, l2); let lo = min(l1, l2)
  (hi + 0.05) / (lo + 0.05)
