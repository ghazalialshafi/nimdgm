# Copyright (c) 2026 Ghazali. MIT licence (see LICENSE). https://github.com/ghazalialshafi/nimdgm
## Colour value type and CSS-style colour parsing (hex, rgb(), rgba(), a few names).
import std/[strutils, math]

type
  Color* = object
    r*, g*, b*, a*: uint8

proc rgba*(r, g, b: uint8, a: uint8 = 255): Color {.inline.} =
  Color(r: r, g: g, b: b, a: a)

proc hexDigit(c: char): int {.inline.} =
  case c
  of '0'..'9': ord(c) - ord('0')
  of 'a'..'f': ord(c) - ord('a') + 10
  of 'A'..'F': ord(c) - ord('A') + 10
  else: -1

proc parseColor*(raw: string): Color =
  let s = raw.strip()
  if s.len == 0:
    return rgba(0, 0, 0, 255)

  if s.startsWith("#"):
    let hex = s[1 .. ^1]
    case hex.len
    of 3:
      let r = hexDigit(hex[0])
      let g = hexDigit(hex[1])
      let b = hexDigit(hex[2])
      if r >= 0 and g >= 0 and b >= 0:
        return rgba(uint8(r * 17), uint8(g * 17), uint8(b * 17))
    of 6:
      let r1 = hexDigit(hex[0]); let r2 = hexDigit(hex[1])
      let g1 = hexDigit(hex[2]); let g2 = hexDigit(hex[3])
      let b1 = hexDigit(hex[4]); let b2 = hexDigit(hex[5])
      if r1 >= 0 and r2 >= 0 and g1 >= 0 and g2 >= 0 and b1 >= 0 and b2 >= 0:
        return rgba(uint8(r1 * 16 + r2), uint8(g1 * 16 + g2), uint8(b1 * 16 + b2))
    of 8:
      let r1 = hexDigit(hex[0]); let r2 = hexDigit(hex[1])
      let g1 = hexDigit(hex[2]); let g2 = hexDigit(hex[3])
      let b1 = hexDigit(hex[4]); let b2 = hexDigit(hex[5])
      let a1 = hexDigit(hex[6]); let a2 = hexDigit(hex[7])
      if r1 >= 0 and r2 >= 0 and g1 >= 0 and g2 >= 0 and b1 >= 0 and b2 >= 0 and a1 >= 0 and a2 >= 0:
        return rgba(uint8(r1 * 16 + r2), uint8(g1 * 16 + g2), uint8(b1 * 16 + b2), uint8(a1 * 16 + a2))
    else:
      discard

  if s.toLowerAscii.startsWith("rgba(") and s.endsWith(")"):
    let parts = s[5 .. ^2].split(',')
    if parts.len == 4:
      let r = uint8(clamp(parseInt(parts[0].strip()), 0, 255))
      let g = uint8(clamp(parseInt(parts[1].strip()), 0, 255))
      let b = uint8(clamp(parseInt(parts[2].strip()), 0, 255))
      let a = uint8(clamp(int(parseFloat(parts[3].strip()) * 255.0), 0, 255))
      return rgba(r, g, b, a)

  if s.toLowerAscii.startsWith("rgb(") and s.endsWith(")"):
    let parts = s[4 .. ^2].split(',')
    if parts.len == 3:
      let r = uint8(clamp(parseInt(parts[0].strip()), 0, 255))
      let g = uint8(clamp(parseInt(parts[1].strip()), 0, 255))
      let b = uint8(clamp(parseInt(parts[2].strip()), 0, 255))
      return rgba(r, g, b, 255)

  case s.toLowerAscii
  of "white": rgba(255, 255, 255)
  of "black": rgba(0, 0, 0)
  of "red": rgba(255, 0, 0)
  of "green": rgba(0, 128, 0)
  of "blue": rgba(0, 0, 255)
  of "grey", "gray": rgba(128, 128, 128)
  of "lightgrey", "lightgray": rgba(211, 211, 211)
  of "transparent": rgba(0, 0, 0, 0)
  of "orange": rgba(0xE6, 0x9F, 0x00)
  of "skyblue": rgba(0x56, 0xB4, 0xE9)
  of "bluishgreen": rgba(0x00, 0x9E, 0x73)
  of "yellow": rgba(0xF0, 0xE4, 0x42)
  of "vermillion": rgba(0xD5, 0x5E, 0x00)
  of "purple", "reddishpurple": rgba(0xCC, 0x79, 0xA7)
  else: rgba(0, 0, 0, 255)


proc withAlpha*(c: Color, a: uint8): Color {.inline.} = Color(r: c.r, g: c.g, b: c.b, a: a)

proc mix*(a, b: Color, t: float): Color =
  ## Linear blend, t=0 -> a, t=1 -> b.
  let t = clamp(t, 0.0, 1.0)
  proc ch(x, y: uint8): uint8 = uint8(float(x) + (float(y) - float(x)) * t + 0.5)
  rgba(ch(a.r, b.r), ch(a.g, b.g), ch(a.b, b.b), ch(a.a, b.a))

proc luminance*(c: Color): float =
  ## Relative luminance (sRGB, 0..1) used to pick readable text colours.
  proc lin(v: uint8): float =
    let s = float(v) / 255.0
    if s <= 0.03928: s / 12.92 else: pow((s + 0.055) / 1.055, 2.4)
  0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)

proc toHex*(c: Color): string =
  "#" & toHex(int(c.r), 2).toLowerAscii & toHex(int(c.g), 2).toLowerAscii & toHex(int(c.b), 2).toLowerAscii

const namedColors* = ["white", "black", "red", "green", "blue", "grey", "gray", "lightgrey", "lightgray",
                      "transparent", "orange", "skyblue", "bluishgreen", "yellow", "vermillion", "purple", "reddishpurple"]

proc tryParseColor*(raw: string, c: var Color): bool =
  ## Strict variant of parseColor: false for anything that is not a hex / rgb() / rgba() / known name.
  let s = raw.strip()
  let low = s.toLowerAscii
  if low in namedColors: c = parseColor(s); return true
  if s.startsWith("#"):
    if s.len notin [4, 7, 9]: return false
    for ch in s[1 .. ^1]:
      if hexDigit(ch) < 0: return false
    c = parseColor(s); return true
  if (low.startsWith("rgb(") or low.startsWith("rgba(")) and s.endsWith(")"):
    try:
      c = parseColor(s); return true
    except ValueError: return false
  false
