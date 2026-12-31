// The colors of the pane, by name.

// Sets of them: the real ones, and shades for pictures with a table of colors. In those of `one`
// a shade is how far it is from the background's color to the text's. In those of `two` the first
// half is that, and the second half is the same in the part that's lit up. And in those of
// `blue` and `yellow` it's how far it is to that color.
let ink = {}, inks = {}, tables = {}, few = {}, fewer = [], inverse = false
const rgb = (hex) => [0, 2, 4].map((i) => parseInt(hex.substr(i, 2), 16) / 255)
const color = ([r, g, b], a = 1) => $.NSColor.colorWithSRGBRedGreenBlueAlpha(r, g, b, a)
const MIXED = { back: 0, text: 1, dim: 0.58, faint: 0.34, line: 0.13, card: 0.09, press: 0.2, lit: 1 }
const HALF = 127 / 255, WORDS = ["blue", "yellow"]
// The 16 of them that a picture gets: all in MIXED, and what's between, for smooth edges. One of
// `two` has them all, since 8 for each half show at the edges of letters.
const FEW = {
  one: [0, 0.045, 0.09, 0.13, 0.2, 0.27, 0.34, 0.42, 0.5, 0.58, 0.66, 0.74, 0.82, 0.9, 0.95, 1]
    .map((k) => Math.round(k * 255)),
}
for (const c of WORDS) FEW[c] = FEW.one
function colors(t) {
  const [back, text, blue] = [rgb(t.back), rgb(t.text), rgb(t.blue)]
  const mix = (k, from, to) => to.map((c, i) => c * k + from[i] * (1 - k))
  const shine = t.light ? 0.12 : 0.17
  const full = {
    blue: color(blue), glow: color(blue, shine), select: color(blue, 0.35), on_blue: color(rgb(t.on_blue)),
    red: color(rgb(t.red)), yellow: color(rgb(t.yellow)), warm: color(mix(0.16, back, rgb(t.yellow))),
    green: color(rgb(t.green || t.text)), purple: color(rgb(t.purple || t.blue)),
  }
  inks = { full, one: {}, two: {} }
  // macOS draws dark text on a light background thinner than the other way around.
  inverse = t.light === true
  const shade = (k) => $.NSColor.colorWithDeviceWhiteAlpha(inverse ? 1 - k : k, 1)
  for (const k of Object.keys(MIXED)) {
    inks.full[k] = color(mix(MIXED[k], back, text))
    inks.one[k] = shade(MIXED[k])
    inks.two[k] = shade(k === "lit" ? 1 : MIXED[k] * HALF)
  }
  const lit = mix(shine, back, blue)
  inks.two.glow = shade(HALF + 1 / 255)
  inks.two.lit_dim = shade(HALF + 1 / 255 + MIXED.dim * HALF)
  inks.full.lit_dim = color(mix(MIXED.dim, lit, text))
  // there's a patch over it
  for (const set of ["one", "two"]) for (const k of Object.keys(inks.full)) inks[set][k] = inks[set][k] || inks[set].dim
  // The same for what's drawn where it's lit up: see on_glow.
  inks.two_lit = { ...inks.two }
  inks.full_lit = { ...inks.full }
  for (const k of Object.keys(MIXED)) {
    if (k === "back") continue
    inks.two_lit[k] = shade(HALF + 1 / 255 + MIXED[k] * HALF)
    inks.full_lit[k] = color(mix(MIXED[k], lit, text))
  }
  for (const c of WORDS) {
    inks[c] = Object.fromEntries(Object.keys(inks.full).map((k) => [k, shade(k === "back" ? 0 : 1)]))
  }
  ink = inks.full
  tables = { one: [], two: [], blue: [], yellow: [] }
  for (let i = 0; i < 256; i++) {
    const k = inverse ? 255 - i : i
    tables.one.push(...mix(k / 255, back, text).map((c) => Math.round(c * 255)))
    tables.two.push(
      ...(k < 128 ? mix(k / 127, back, text) : mix((k - 128) / 127, lit, text)).map((c) => Math.round(c * 255))
    )
    for (const c of WORDS) tables[c].push(...mix(k / 255, back, rgb(t[c])).map((v) => Math.round(v * 255)))
  }
  // 32 shades of red, green and blue are enough for an emoji, and take less space. The theme's
  // own colors stay as they are, or there'd be a box around it.
  styles = {}
  heads = {}
  texts = {}
  const own = [
    back, text, blue, lit, rgb(t.on_blue), rgb(t.red), rgb(t.yellow), mix(0.16, back, rgb(t.yellow)),
    ...Object.values(MIXED).map((k) => mix(k, back, text))
  ]
  fewer = [0, 1, 2].map((c) => $.NSMutableData.dataWithData(bytes(Array.from({ length: 256 }, (_, i) =>
    own.some((o) => Math.abs(o[c] * 255 - i) < 2.5) ? i : i >> 3 << 3 | i >> 5))))
  for (const set of Object.keys(FEW)) {
    const shades = inverse ? FEW[set].map((k) => 255 - k).reverse() : FEW[set]
    few[set] = {
      shades: $.NSMutableData.dataWithData(bytes(shades)),
      table: bytes(shades.flatMap((k) => tables[set].slice(k * 3, k * 3 + 3))),
    }
  }
}

// The edges of a letter have shades between its color and what's under it. In `two` those are only
// there within one half. So on what's lit up, `paint` gets the colors of that half.
function on_glow(paint) {
  const was = ink
  ink = ink === inks.two ? inks.two_lit : ink === inks.full ? inks.full_lit : ink
  try { paint() } finally { ink = was }
}
const has_colors = () => ink === inks.full || ink === inks.full_lit

// Often only a small part of the pane is drawn, and what's beside that needn't be.
let part = null // { x, y, w, h } in the pane's pixels
function only(area, paint) {
  shift(-area.x, -area.y)
  part = area
  try { paint() } finally { part = null }
}
const beside = (x, y, w, h, more = 0) => part !== null && (
  x - more >= part.x + part.w || x + w + more <= part.x || y - more >= part.y + part.h || y + h + more <= part.y
)
