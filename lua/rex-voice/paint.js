// Draws the voice pane as pictures, for a terminal that shows them (the Kitty graphics
// protocol, which Rex has on the Mac and on iPhone). bar.lua runs it for as long as there's
// something to draw:
//
//   osascript -l JavaScript paint.js FOLDER
//
// A line of JSON in is the pane as it should be (see draw), and the line out for it is what
// to write to the terminal, and what's where, in cells: { out, spots, field, from, height, view }.
// FOLDER is for the pictures, which the terminal reads from there.
//
// Rex sends all of it on to the devices that show the pane, a phone over the network too,
// and what's in a terminal once more, uncompressed, whenever a device opens it. So there's
// as little of it as can be:
// - The pane is made of a top, a bottom, and what's between them, which scrolls. That's drawn
//   in tiles, some rows of the terminal each, so scrolling moves pictures and draws none.
// - Nearly all of it is one color on another. Such a picture has a table of 16 colors, and
//   half a byte for each pixel. What has other colors in it is drawn again, on a patch over that.
// - What was drawn before is shown again, not sent again.
// - While nothing happens, it draws what's likely to be wanted next, and sends it to a device
//   that's far away (see ahead). So a tap only has to say what goes where.
ObjC.import("AppKit")
ObjC.bindFunction("adler32", ["unsigned long", ["unsigned long", "void *", "unsigned int"]])
ObjC.bindFunction("crc32", ["unsigned long", ["unsigned long", "void *", "unsigned int"]])
ObjC.bindFunction("kill", ["int", ["int", "int"]])
let halves = true // two pixels to a byte, unless this macOS won't
try {
  ObjC.import("Accelerate")
  ObjC.bindFunction("vImageTableLookUp_ARGB8888", ["long", ["void *", "void *", "void *", "void *", "void *", "void *", "unsigned int"]])
  ObjC.bindFunction("vImageConvert_Planar8toIndexed4", ["long", ["void *", "void *", "void *", "void *", "int", "unsigned int"]])
} catch (e) { halves = false }

let dir, files = 0
const TILE = 12                         // rows
const TOP = 1, BOTTOM = 2, TILES = 1000 // places for pictures; a tile's is TILES + n
const PATCHES = { top: 100, bottom: 200, middle: 300 }

// Colors ------------------------------------------------------------------------------

// Sets of them: the real ones, and shades for pictures with a table of colors. In those of `one`
// a shade is how far it is from the background's color to the text's. In those of `two` the first
// half is that, and the second half is the same in the part that's lit up. And in those of
// `blue` and `yellow` it's how far it is to that color.
let ink = {}, inks = {}, tables = {}, few = {}, fewer = [], inverse = false
const rgb = (hex) => [0, 2, 4].map((i) => parseInt(hex.substr(i, 2), 16) / 255)
const color = ([r, g, b], a = 1) => $.NSColor.colorWithSRGBRedGreenBlueAlpha(r, g, b, a)
const MIXED = { back: 0, text: 1, dim: 0.58, faint: 0.34, line: 0.13, card: 0.09, press: 0.2, lit: 1 }
const HALF = 127 / 255, WORDS = ["blue", "yellow"]
// The 16 of them that a picture gets: all in MIXED, and what's between, for smooth edges.
const FEW = { one: [0, 0.045, 0.09, 0.13, 0.2, 0.27, 0.34, 0.42, 0.5, 0.58, 0.66, 0.74, 0.82, 0.9, 0.95, 1].map((k) => Math.round(k * 255)),
  two: [...[0, 0.09, 0.2, 0.34, 0.46, 0.58, 0.8, 1].map((k) => Math.round(k * 127)), ...[0, 0.14, 0.28, 0.42, 0.58, 0.72, 0.86, 1].map((k) => 128 + Math.round(k * 127))] }
for (const c of WORDS) FEW[c] = FEW.one
function colors(t) {
  const [back, text, blue] = [rgb(t.back), rgb(t.text), rgb(t.blue)]
  const mix = (k, from, to) => to.map((c, i) => c * k + from[i] * (1 - k))
  const shine = t.light ? 0.12 : 0.17
  inks = { full: { blue: color(blue), glow: color(blue, shine), select: color(blue, 0.35), on_blue: color(rgb(t.on_blue)), red: color(rgb(t.red)), yellow: color(rgb(t.yellow)) },
    one: {}, two: {} }
  // macOS draws dark text on a light background thinner than the other way around.
  inverse = t.light === true
  const shade = (k) => $.NSColor.colorWithDeviceWhiteAlpha(inverse ? 1 - k : k, 1)
  for (const k of Object.keys(MIXED)) {
    inks.full[k] = color(mix(MIXED[k], back, text))
    inks.one[k] = shade(MIXED[k])
    inks.two[k] = shade(k === "lit" ? 1 : MIXED[k] * HALF)
  }
  inks.two.glow = shade(HALF + 1 / 255)
  inks.two.lit_dim = shade(HALF + MIXED.dim * HALF)
  inks.full.lit_dim = color(mix(MIXED.dim, mix(shine, back, blue), text))
  for (const set of ["one", "two"]) for (const k of Object.keys(inks.full)) inks[set][k] = inks[set][k] || inks[set].dim // there's a patch over it
  for (const c of WORDS) inks[c] = Object.fromEntries(Object.keys(inks.full).map((k) => [k, shade(k === "back" ? 0 : 1)]))
  ink = inks.full
  const lit = mix(shine, back, blue)
  tables = { one: [], two: [], blue: [], yellow: [] }
  for (let i = 0; i < 256; i++) {
    const k = inverse ? 255 - i : i
    tables.one.push(...mix(k / 255, back, text).map((c) => Math.round(c * 255)))
    tables.two.push(...(k < 128 ? mix(k / 127, back, text) : mix((k - 128) / 127, lit, text)).map((c) => Math.round(c * 255)))
    for (const c of WORDS) tables[c].push(...mix(k / 255, back, rgb(t[c])).map((v) => Math.round(v * 255)))
  }
  // 32 shades of red, green and blue are enough for an emoji, and take less space. The theme's
  // own colors stay as they are, or there'd be a box around it.
  styles = {}
  heads = {}
  const own = [back, text, blue, lit, rgb(t.on_blue), rgb(t.red), rgb(t.yellow), ...Object.values(MIXED).map((k) => mix(k, back, text))]
  fewer = [0, 1, 2].map((c) => $.NSMutableData.dataWithData(bytes(Array.from({ length: 256 }, (_, i) =>
    own.some((o) => Math.abs(o[c] * 255 - i) < 2.5) ? i : i >> 3 << 3 | i >> 5))))
  for (const set of Object.keys(FEW)) {
    const shades = inverse ? FEW[set].map((k) => 255 - k).reverse() : FEW[set]
    few[set] = { shades: $.NSMutableData.dataWithData(bytes(shades)), table: bytes(shades.flatMap((k) => tables[set].slice(k * 3, k * 3 + 3))) }
  }
}

// Often only a small part of the pane is drawn, and what's beside that needn't be.
let part = null // { x, y, w, h } in the pane's pixels
function only(area, paint) {
  shift(-area.x, -area.y)
  part = area
  try { paint() } finally { part = null }
}
const beside = (x, y, w, h, more = 0) => part !== null && (x - more >= part.x + part.w || x + w + more <= part.x || y - more >= part.y + part.h || y + h + more <= part.y)

// Text ---------------------------------------------------------------------------------

const WEIGHT = { regular: 0, medium: 0.23, semibold: 0.3, bold: 0.4 }
const fonts = {}
const font = (size, weight = "regular") => fonts[size + weight] = fonts[size + weight] || $.NSFont.systemFontOfSizeWeight(size, WEIGHT[weight])
let styles = {} // a call from JavaScript takes a while, so what's the same is kept
function style_of(size, weight, tint, align, cut, spread) {
  const key = [size, weight, tint, align, cut, spread, Object.values(inks).indexOf(ink)].join()
  if (styles[key]) return styles[key]
  const p = $.NSMutableParagraphStyle.alloc.init
  p.alignment = align
  p.lineBreakMode = cut ? 4 : 0
  p.lineHeightMultiple = cut ? 1 : spread
  const d = $.NSMutableDictionary.alloc.init
  d.setObjectForKey(font(size, weight), $.NSFontAttributeName)
  d.setObjectForKey(ink[tint], $.NSForegroundColorAttributeName)
  d.setObjectForKey(p, $.NSParagraphStyleAttributeName)
  return styles[key] = d
}
const look_of = (size, { weight, tint = "text", align = 0, cut = false, spread = 1.18 }) => style_of(size, weight, tint, align, cut, spread)
const LINES = 1 // NSStringDrawingUsesLineFragmentOrigin
let sizes = {}
function measure(text, size, width, style = {}) {
  const key = [size, width, style.weight, style.cut, style.spread, text].join("|")
  if (!sizes[key]) {
    const r = $(text).boundingRectWithSizeOptionsAttributesContext($.NSMakeSize(width, 1e6), LINES, look_of(size, style), $())
    sizes[key] = { w: Math.ceil(r.size.width), h: Math.ceil(r.size.height) }
  }
  return sizes[key]
}
function write(text, x, y, w, h, size, style = {}) {
  if (beside(x, y, w, h, size / 4)) return
  $(text).drawWithRectOptionsAttributesContext($.NSMakeRect(x, y, w, h), LINES, look_of(size, style), $())
}
// One line, in the middle of the height it gets, and as far to the right as `at` says, 0 to 1.
function label(text, x, y, w, h, size, { at = 0, ...style } = {}) {
  const m = measure(text, size, w, { ...style, cut: true }), used = Math.min(m.w, w)
  write(text, x + (w - used) * at, y + (h - m.h) / 2, used + 1, m.h, size, { ...style, cut: true })
  return used
}

// Shapes ----------------------------------------------------------------------------------

const rounded = (x, y, w, h, r) => $.NSBezierPath.bezierPathWithRoundedRectXRadiusYRadius($.NSMakeRect(x, y, w, h), r, r)
function box(x, y, w, h, r, fill) { if (!beside(x, y, w, h)) { ink[fill].set; rounded(x, y, w, h, r).fill } }
function edge(x, y, w, h, r, tint, thick) {
  if (beside(x, y, w, h)) return
  const p = rounded(x + thick / 2, y + thick / 2, w - thick, h - thick, r)
  p.lineWidth = thick
  ink[tint].set
  p.stroke
}
// One of the system's own symbols, in the middle of a place.
const symbols = {}
function symbol(name, cx, cy, size, tint, weight = "medium") {
  if (beside(cx - size, cy - size, 2 * size, 2 * size, size)) return true
  const key = [name, size, tint, weight, Object.values(inks).indexOf(ink)].join()
  let image = symbols[key]
  if (!image) {
    const plain = $.NSImage.imageWithSystemSymbolNameAccessibilityDescription(name, $())
    if (plain.isNil()) return false
    const looks = $.NSImageSymbolConfiguration.configurationWithPointSizeWeight(size, WEIGHT[weight])
      .configurationByApplyingConfiguration($.NSImageSymbolConfiguration.configurationWithPaletteColors($([ink[tint]])))
    image = symbols[key] = plain.imageWithSymbolConfiguration(looks)
  }
  const { width, height } = image.size
  image.drawInRectFromRectOperationFractionRespectFlippedHints($.NSMakeRect(cx - width / 2, cy - height / 2, width, height), $.NSZeroRect, 2, 1, true, $())
  return true
}

const EMOJI = /\p{Extended_Pictographic}/u

// The picture of a chat: a symbol, an emoji, or else the first letter of its name.
const letters = (text) => Array.from(new Intl.Segmenter().segment(text), (s) => s.segment)
const initial = (name) => ((name || "").match(/[\p{L}\p{N}]/u) || ["\u203a"])[0].toUpperCase()
function badge(icon, name, x, y, d, back, tint) {
  box(x, y, d, d, d * 0.3, back)
  if (ink === inks.one && EMOJI.test(icon || "")) return // there's a patch over it
  if (icon && /^[a-z0-9.]+$/.test(icon) && symbol(icon, x + d / 2, y + d / 2, d * 0.45, tint, "semibold")) return
  const text = icon ? letters(icon).slice(0, /^[\x21-\x7e]/.test(icon) ? 2 : 1).join("") : initial(name)
  label(text, x, y, d, d, d * (/^[\x21-\x7e]{2}/.test(text) ? 0.38 : icon ? 0.52 : 0.45), { weight: "semibold", at: 0.5, tint })
}

// The mark on one that a tap gives another picture.
function pencil(x, y, d, size) {
  const cx = x + d - size * 0.22, cy = y + d - size * 0.22
  box(cx - size * 0.62, cy - size * 0.62, size * 1.24, size * 1.24, size * 0.62, "back")
  box(cx - size / 2, cy - size / 2, size, size, size / 2, "press")
  symbol("pencil", cx, cy, size * 0.58, "text", "bold")
}

// Bytes, for a file.
const DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
function bytes(list) {
  let s = ""
  for (let i = 0; i < list.length; i += 3) {
    const n = list[i] << 16 | (list[i + 1] || 0) << 8 | (list[i + 2] || 0)
    s += DIGITS[n >> 18] + DIGITS[n >> 12 & 63] + (i + 1 < list.length ? DIGITS[n >> 6 & 63] : "=") + (i + 2 < list.length ? DIGITS[n & 63] : "=")
  }
  return $.NSData.alloc.initWithBase64EncodedStringOptions(s, 0)
}
const long = (n) => [n >>> 24, n >>> 16 & 255, n >>> 8 & 255, n & 255]
const ascii = (s) => Array.from(s, (c) => c.charCodeAt(0))
function chunk(png, name, data) {
  const all = $.NSMutableData.alloc.init
  all.appendData(bytes(ascii(name)))
  all.appendData(data)
  png.appendData(bytes(long(Number(data.length))))
  png.appendData(all)
  png.appendData(bytes(long(Number($.crc32(0, all.bytes, Number(all.length))))))
}

// With 0, 0 at the top left, draw with `paint` in this context.
function draw_in(context, h, paint) {
  $.CGContextSaveGState(context)
  $.NSGraphicsContext.saveGraphicsState
  $.NSGraphicsContext.setCurrentContext($.NSGraphicsContext.graphicsContextWithCGContextFlipped(context, true))
  const turn = $.NSAffineTransform.transform
  turn.translateXByYBy(0, h)
  turn.scaleXByYBy(1, -1)
  turn.concat
  paint()
  $.NSGraphicsContext.currentContext.flushGraphics
  $.NSGraphicsContext.restoreGraphicsState
  $.CGContextRestoreGState(context)
}
function shift(x, y) {
  const move = $.NSAffineTransform.transform
  move.translateXByYBy(x, y)
  move.concat
}

// What vImage wants to know about pixels in memory, from the byte `skip` on.
function buffer(at, skip, w, h, row) {
  const b = $.NSMutableData.dataWithLength(8)
  $.NSValue.valueWithPointer(at).getValue(b.mutableBytes)
  const place = Array.from($.NSString.alloc.initWithDataEncoding(b, 5).js, (c) => c.charCodeAt(0)) // 5: a character for each byte
  for (let i = 0; skip && i < 8; i++) { skip += place[i]; place[i] = skip & 255; skip >>= 8 }
  const number = (n) => [n & 255, n >>> 8 & 255, n >>> 16 & 255, n >>> 24, 0, 0, 0, 0]
  return $.NSMutableData.dataWithData(bytes([...place, ...number(h), ...number(w), ...number(row)]))
}

// The memory to draw pictures of one size in, kept for the next one, as most have the same few.
let desks = {}
function desk(w, h) {
  const key = w + "x" + h
  if (desks[key]) return desks[key]
  if (Object.keys(desks).length >= 12) desks = {}
  const d = { pixels: $.NSMutableData.dataWithLength((w + 1) * h) }
  d.context = $.CGBitmapContextCreate(d.pixels.mutableBytes, w + 1, h, 8, w + 1, $.CGColorSpaceCreateDeviceGray(), 0)
  if (halves) {
    const row = 1 + Math.ceil(w / 2)
    d.half = $.NSMutableData.dataWithLength(row * h)
    d.from = buffer(d.pixels.mutableBytes, 1, w, h, w + 1)
    d.to = buffer(d.half.mutableBytes, 1, w, h, row)
  }
  return desks[key] = d
}
// What's before a picture's data in the file: its size and its table of colors.
let heads = {}
function head(w, h, set, depth) {
  const key = [w, h, set, depth].join()
  if (heads[key]) return heads[key]
  if (Object.keys(heads).length >= 40) heads = {}
  const png = $.NSMutableData.alloc.init
  png.appendData(bytes([137, 80, 78, 71, 13, 10, 26, 10]))
  chunk(png, "IHDR", bytes([...long(w), ...long(h), depth, 3, 0, 0, 0]))
  chunk(png, "PLTE", depth === 4 ? few[set].table : bytes(tables[set]))
  return heads[key] = png
}
const END = bytes([0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130]) // the IEND chunk, always the same

// A picture as a PNG with a table of colors, which macOS can read but doesn't write. In the
// file each row begins with a 0, so it's drawn with an empty column at its left.
function table_png(w, h, set, paint) {
  let d = desk(w, h)
  ink = inks[set]
  try {
    draw_in(d.context, h, () => {
      $.NSBezierPath.clipRect($.NSMakeRect(1, 0, w, h))
      shift(1, 0)
      ink.back.set
      $.NSBezierPath.fillRect($.NSMakeRect(0, 0, w, h)) // over the last one
      paint()
    })
  } finally { ink = inks.full }
  let rows = d.pixels
  if (halves) {
    halves = Number($.vImageConvert_Planar8toIndexed4(d.from.mutableBytes, d.to.mutableBytes, null, few[set].shades.mutableBytes, 0, 0)) === 0
    if (halves) rows = d.half
  }
  const packed = $.NSMutableData.alloc.init // as zlib has it: two bytes, the data, a checksum
  packed.appendData(bytes([0x78, 0x9c]))
  packed.appendData(rows.compressedDataUsingAlgorithmError(3, null)) // NSDataCompressionAlgorithmZlib
  packed.appendData(bytes(long(Number($.adler32(1, rows.bytes, Number(rows.length))))))
  const png = $.NSMutableData.dataWithData(head(w, h, set, halves ? 4 : 8))
  chunk(png, "IDAT", packed)
  png.appendData(END)
  return png
}
function full_png(w, h, paint) {
  const pixels = $.NSMutableData.dataWithLength(4 * w * h)
  const context = $.CGBitmapContextCreate(pixels.mutableBytes, w, h, 8, 4 * w, $.CGColorSpaceCreateDeviceRGB(), 5) // 5: red, green, blue, and nothing
  draw_in(context, h, () => {
    // With the theme's background: another device may show the same pane in another theme.
    ink.back.set
    $.NSBezierPath.fillRect($.NSMakeRect(0, 0, w, h))
    paint()
  })
  if (halves) {
    const all = buffer(pixels.mutableBytes, 0, w, h, 4 * w)
    $.vImageTableLookUp_ARGB8888(all.mutableBytes, all.mutableBytes, ...fewer.map((f) => f.mutableBytes), null, 0)
    if (!Number(all.length)) throw new Error("no picture") // which keeps it in memory until here
  }
  return $.NSBitmapImageRep.alloc.initWithCGImage($.CGBitmapContextCreateImage(context)).representationUsingTypeProperties(4, $())
}

// A picture of this size, drawn by `paint` with one of the sets of colors, as { file, size }.
function picture(w, h, set, paint) {
  const png = set === "full" ? full_png(w, h, paint) : table_png(w, h, set, paint)
  const file = `${dir}/${me}-${++files}.png`
  if (!png.writeToFileAtomically(file, false)) throw new Error("can't write " + file)
  return { file, size: Number(png.length) }
}
// The files of the last ones are kept, by what's in them: a terminal that has none of its
// pictures any more gets them again without a stroke.
const drawn = new Map(), FILES = 200
function file_of(key, w, h, set, paint) {
  const f = drawn.get(key) || picture(w, h, set, paint)
  drawn.delete(key) // to the end of the line
  drawn.set(key, f)
  if (drawn.size > FILES) {
    const [oldest, { file }] = drawn.entries().next().value
    drawn.delete(oldest)
    remove(file)
  }
  return f
}
const me = $.NSProcessInfo.processInfo.processIdentifier // each voice pane has a painter of its own
const remove = (file) => $.NSFileManager.defaultManager.removeItemAtPathError(file, null)
// What painters that are gone have left there.
function sweep() {
  for (const name of ObjC.deepUnwrap($.NSFileManager.defaultManager.contentsOfDirectoryAtPathError(dir, null)) || []) {
    const [, owner] = name.match(/^(?:(\d+)-)?\d+\.png$/) || [, 0]
    if (owner !== 0 && !(owner && $.kill(Number(owner), 0) === 0)) remove(dir + "/" + name)
  }
}

// The terminal ------------------------------------------------------------------------------

const base64 = (s) => $(s).dataUsingEncoding(4).base64EncodedStringWithOptions(0).js
const graphics = (keys, data = "") => `\x1b_G${keys},q=2;${data}\x1b\\`

let S = {}                      // the pane as it should be
let u = 1                       // the size of things: about a point
let items = [], plan = {}       // what scrolls, and where it goes
let have = {}                   // what's in a picture → { id, pixels, used }, while the terminal has it
let shown = {}                  // a place → { id, at }: which one is there
let last_id = 0, now = 0
let early = false               // nothing is shown now, only drawn: see ahead()
let filing = false              // and it's only for the files, not for the terminal

// Show a picture in a place, drawn anew unless the terminal has that already. `what` says all
// there is in it. It's `whole` rows high, and `rows` rows of it are shown from row `row` on,
// without the first `skip`; `left` and `wide` are the columns it takes, if not all; `set` is
// that of its colors.
function show(place, what, paint, { row, rows, whole = rows, skip = 0, left = 0, wide = S.cols, set = "one", over = 0 }) {
  const { cw, ch } = S
  let [out, p] = send(what, paint, whole, left, wide, set)
  if (early) return ""
  const was = shown[place], at = [p.id, row, rows, skip, left].join()
  if (was && was.at === at) return out
  shown[place] = { id: p.id, at, seen: now }
  out += `\x1b[${row};${left + 1}H` + graphics(`a=p,i=${p.id},p=${place},x=0,y=${skip * ch},w=${wide * cw},h=${rows * ch},c=${wide},r=${rows},C=1${over ? ",z=" + over : ""}`)
  if (was && was.id !== p.id) out += graphics(`a=d,d=i,i=${was.id},p=${place}`)
  return out
}
// Have the terminal keep a picture, without showing it. Nothing to write if it does already.
function send(what, paint, whole, left, wide, set) {
  const w = wide * S.cw, h = whole * S.ch
  const key = JSON.stringify([S.look, whole, left, wide, set, what])
  let out = "", p = have[key]
  if (!p && !(filing && drawn.has(key))) {
    const f = file_of(key, w, h, set, paint)
    if (filing) throw { one: "", size: 0 }
    p = have[key] = { id: ++last_id, pixels: w * h }
    out = graphics(`a=t,f=100,t=f,i=${p.id}`, base64(f.file))
    if (early) throw { one: out, size: f.size }
  }
  if (p) p.used = ++now
  return [out, p]
}
// Take away what's in the places from..to that weren't mentioned in `used`.
function clear(from, to, used) {
  if (early) return ""
  let out = ""
  for (const place of Object.keys(shown)) {
    if (place < from || place > to || used.includes(Number(place))) continue
    out += graphics(`a=d,d=i,i=${shown[place].id},p=${place}`)
    delete shown[place]
  }
  return out
}
// The terminal keeps some that aren't in view, S.keep pixels at most, and the oldest go first.
function tidy() {
  const seen = Object.values(shown).map((p) => p.id)
  const spare = Object.keys(have).filter((k) => !seen.includes(have[k].id)).sort((a, b) => have[b].used - have[a].used)
  let out = "", sum = 0
  for (const k of spare) {
    sum += have[k].pixels
    if (sum <= (S.keep || 0)) continue
    out += graphics(`a=d,d=I,i=${have[k].id}`)
    delete have[k]
  }
  return out
}

// Patches with the colored parts of a picture that's `y0` pixels down from what's in view.
// Each is { what, x, y, w, h, set }, in pixels, and `paint` draws all there is there, given that.
// One with a `paint` of its own has a function for `what`, and may be `over` the others.
// Only rows first..last are in view, and row 0 is the terminal's row `row`.
function patch(kind, list, paint, row, first, last) {
  const { cw, ch, cols } = S, used = []
  let out = ""
  list.forEach((p, i) => {
    const left = Math.max(0, Math.floor(p.x / cw)), right = Math.min(cols, Math.ceil((p.x + p.w) / cw))
    const top = Math.max(0, Math.floor(p.y / ch)), bottom = Math.ceil((p.y + p.h) / ch)
    const a = Math.max(top, first), b = Math.min(bottom, last + 1)
    if (b <= a || right <= left) return
    const area = { x: left * cw, y: top * ch, w: (right - left) * cw, h: (bottom - top) * ch }
    used.push(PATCHES[kind] + i)
    out += show(PATCHES[kind] + i, [kind, p.paint ? p.what(area) : p.what, p.y - area.y, p.x - area.x], () => only(area, () => (p.paint || paint)(area)),
      { row: row + a, rows: b - a, whole: bottom - top, skip: a - top, left, wide: right - left, set: p.set || "full", over: p.over || 1 })
  })
  return out + clear(PATCHES[kind], PATCHES[kind] + 99, used)
}

// What can be tapped, in cells counted from 1: every cell that's part of it, or with `to`,
// for things one below the other, up to where the next one begins.
let spots = []
function spot(id, x, y, w, h, to, off) {
  const { cw, ch, cols, rows } = S
  const [low, high] = to ? [Math.round, Math.round] : [Math.floor, Math.ceil]
  const left = Math.max(0, low(x / cw + 0.01)), top = Math.max(0, low(y / ch + 0.01))
  const right = Math.min(cols, high((x + w) / cw - 0.01)), bottom = Math.min(rows, high((y + h) / ch - 0.01))
  spots.push({ id, x: left + 1, y: top + 1, w: Math.max(1, right - left), h: Math.max(1, bottom - top), to, off })
}

// What's in the middle -----------------------------------------------------------------------

// Where each item goes: { y, h } in pixels, and what it takes to draw it.
function lay_out() {
  const width = S.cols * S.cw
  const column = Math.min(width - 2 * 16 * u, 720 * u), left = Math.round((width - column) / 2)
  const size = 16 * u
  let y = 6 * u
  plan = { sections: {}, agents: {}, places: [], left, column }
  items.forEach((it, i) => {
    let h
    if (it.kind === "you") {
      const m = measure(it.text, size, column * 0.82 - 28 * u)
      it.w = m.w + 28 * u
      h = m.h + 20 * u
      y += i ? 8 * u : 0
    } else if (it.kind === "say") {
      h = measure(it.text, size, column).h + 12 * u
      plan.sections[it.to] = { y, h }
    } else if (it.kind === "agent") {
      h = 66 * u
      plan.agents[it.to] = { y, h }
    } else if (it.kind === "pill") {
      h = 34 * u
    } else if (it.kind === "asks") {
      h = measure(it.text, size, column - 28 * u).h + 24 * u
    } else if (it.kind === "empty") {
      h = 120 * u
    } else if (it.kind === "note") {
      h = 40 * u
    } else if (it.kind === "icons") {
      it.across = Math.max(4, Math.floor(column / (60 * u)))
      it.each = column / it.across
      h = Math.ceil(it.list.length / it.across) * 60 * u
    } else { // working
      h = 30 * u
    }
    plan.places.push({ y, h })
    y += h + (it.kind === "say" || it.kind === "agent" ? 2 : 10) * u
  })
  plan.height = Math.ceil((y + 10 * u) / S.ch) // rows
}

// What's lit up.
function glow(x, y, w, h, r) {
  $.NSGraphicsContext.currentContext.shouldAntialias = ink !== inks.two // between the halves are other colors
  box(x, y, w, h, r, "glow")
  $.NSGraphicsContext.currentContext.shouldAntialias = true
}

// The pictures to pick from. In a tile they're the same for every chat: the first letter of its
// name and the one it has now are on patches, and so is what has colors.
const icons_in = (it, y, area) => it.list.map((icon, i) => ({ icon, x: plan.left + (i % it.across) * it.each + (it.each - 48 * u) / 2, y: y + Math.floor(i / it.across) * 60 * u + 6 * u, w: 48 * u, h: 48 * u }))
  .filter((c) => c.x < area.x + area.w && c.x + c.w > area.x && c.y < area.y + area.h && c.y + c.h > area.y)
function draw_icons(it, y, area, own) {
  for (const { icon, x, y: top, w } of icons_in(it, y, area)) {
    const on = own && icon === it.now
    if (ink === inks.one && !icon) box(x, top, w, w, w * 0.3, "card")
    else badge(icon, it.text, x, top, w, on ? "blue" : "card", on ? "on_blue" : "text")
  }
}
function patches_of_icons(it, y) {
  const all = icons_in(it, y, { x: 0, y, w: Infinity, h: Infinity }), rows = []
  for (const c of all) {
    const last = rows[rows.length - 1]
    if (!EMOJI.test(c.icon)) continue
    if (last && last.y === c.y) last.w = c.x + c.w - last.x // the ones beside each other are one patch
    else rows.push({ ...c, paint: (area) => draw_icons(it, y, area), what: (area) => ["icons", icons_in(it, y, area).map((o) => o.icon || initial(it.text))] })
  }
  const own = (c) => ({ ...c, over: 2, paint: (area) => draw_icons(it, y, area, true), what: (area) => ["icon", icons_in(it, y, area).map((o) => [o.icon || initial(it.text), o.icon === it.now])] })
  return [...rows, ...all.filter((c) => !c.icon || c.icon === it.now).map(own)]
}

// Only what's in `area`, in the same pixels, has to be drawn.
function draw_item(it, { y, h }, area) {
  const { left, column } = plan
  const size = 16 * u
  if (it.kind === "you") {
    const x = left + column - it.w
    box(x, y, it.w, h, 18 * u, "card")
    write(it.text, x + 14 * u, y + 10 * u, it.w - 27 * u, h, size, {})
  } else if (it.kind === "say") {
    const now = it.to === S.pos && S.count > 0 && ink !== inks.one // or else there's a patch over it
    if (now) glow(left - 10 * u, y, column + 20 * u, h, 12 * u)
    write(it.text, left, y + 6 * u, column + 1, h, size, { tint: now ? "lit" : S.playing ? "dim" : "text" })
  } else if (it.kind === "agent") {
    const marked = it.to === S.marked && ink !== inks.one // it isn't part of what a tile is known by
    if (marked) glow(left - 10 * u, y, column + 20 * u, h, 14 * u)
    badge(it.icon, it.text, left, y + 13 * u, 40 * u, marked ? "blue" : "press", marked ? "on_blue" : "text")
    if (it.edit) pencil(left, y + 13 * u, 40 * u, 18 * u)
    const more = it.detail ? measure(it.detail, 13 * u, column, { cut: true, weight: "medium" }).w + 12 * u : 0
    const x = left + 54 * u, w = column - 54 * u - more
    label(it.text, x, y + (it.under ? 11 : 20) * u, w, 24 * u, 16 * u, { weight: "semibold", tint: marked ? "lit" : "text" })
    if (it.under) label(it.under, x, y + 34 * u, w, 20 * u, 13 * u, { tint: marked ? "lit_dim" : "dim" })
    if (more) label(it.detail, left + column - more, y, more, h, 13 * u, { weight: "medium", at: 1, tint: NEWS[it.detail] || (marked ? "lit_dim" : "dim") })
  } else if (it.kind === "pill") {
    const w = measure(it.text, 14 * u, column, { cut: true, weight: "medium" }).w + 48 * u, x = left + (column - w) / 2
    box(x, y, w, h, h / 2, "card")
    symbol(it.to === "earlier" ? "chevron.up" : "chevron.down", x + 20 * u, y + h / 2, 11 * u, "dim", "semibold")
    label(it.text, x + 32 * u, y, w - 40 * u, h, 14 * u, { weight: "medium", tint: "dim" })
    it.w = w
  } else if (it.kind === "asks") {
    edge(left, y, column, h, 14 * u, "yellow", 1.5 * u)
    write(it.text, left + 14 * u, y + 12 * u, column - 27 * u, h, size, { tint: "yellow" })
  } else if (it.kind === "note") {
    label(it.text, left, y, column, h, 14 * u, { tint: "dim", at: 0.5 })
  } else if (it.kind === "icons") {
    draw_icons(it, y, area)
  } else if (it.kind === "empty") {
    write(it.text, left, y + 48 * u, column, h, size, { tint: "dim", align: $.NSTextAlignmentCenter })
  } else {
    for (let i = 0; i < 3; i++) box(left + i * 13 * u, y + 10 * u, 8 * u, 8 * u, 4 * u, "faint")
  }
}

const NEWS = { "needs you": "yellow", new: "blue" }
// What in an item has other colors than the text, as { x, y, w, h }.
function colored(it, { y, h }) {
  const { left, column } = plan, all = { x: left - 10 * u, y, w: column + 20 * u, h }
  if (it.kind === "icons") return patches_of_icons(it, y)
  if (it.kind === "asks" || EMOJI.test((it.text || "") + (it.under || ""))) return [all]
  if (it.kind === "say") return it.to === S.pos && S.count > 0 ? [{ ...all, set: "two" }] : []
  if (it.kind !== "agent") return []
  // They stay as they are when the words beside them change, and what's lit up is under them.
  const marked = it.to === S.marked, over = marked ? 2 : 1, tint = NEWS[it.detail]
  const w = tint ? measure(it.detail, 13 * u, column, { cut: true, weight: "medium" }).w : 0
  const paint = (area) => between(area.y, area.y + area.h).forEach(([o, p]) => draw_item(o, p, area))
  const words = (area) => between(area.y + 1, area.y + area.h - 1).map(([o, p]) => [Math.round(p.y - area.y), o.to === S.marked, area.x + area.w > left + 54 * u && area.x < left + 54 * u && o.text])
  return [...(marked ? [{ ...all, set: "two" }] : []),
    ...(marked || EMOJI.test(it.icon || "") ? [{ x: left, y: y + 13 * u, w: 46 * u, h: 46 * u, over, paint, what: (area) => ["badge", it.icon || initial(it.text), it.edit, words(area)] }] : []),
    ...(w ? [{ x: left + column - w - 2 * u, y: y + 20 * u, w: w + 4 * u, h: 26 * u, over, set: marked ? undefined : tint, paint, what: (area) => ["detail", it.detail, words(area)] }] : [])]
}

// The items between two heights, what there is to know about them, and tile n of them all.
const between = (y0, y1) => items.map((it, i) => [it, plan.places[i]]).filter(([, p]) => p.y + p.h >= y0 && p.y <= y1)
const about = (here, y0) => here.map(([it, p]) => [it.kind === "icons" ? [it.list, it.across] : it, Math.round((p.y - y0) * 8), it.kind === "say" && S.playing])
function tile(n) {
  const { ch, cols, cw } = S
  const left = Math.max(0, Math.floor((plan.left - 12 * u) / cw)), right = Math.min(cols, Math.ceil((plan.left + plan.column + 12 * u) / cw))
  const y0 = n * TILE * ch, whole = Math.min(TILE, plan.height - n * TILE), here = between(y0, y0 + whole * ch)
  const area = { x: left * cw, y: y0, w: (right - left) * cw, h: whole * ch }
  return { what: about(here, y0), whole, left, wide: right - left, paint: () => only(area, () => here.forEach(([it, p]) => draw_item(it, p, area))) }
}

// The next picture that's likely to be wanted, one at a time so that a tap doesn't wait for it:
// what's in view as it is once it plays or no longer does, what's below that, and what the pane
// may look like after the next tap, `soon`, the likeliest first. A device that's far away gets
// them in advance. For any other, and with `file`, also in one of `soon`, they're only drawn.
let view_from = 1, view_rows = 0
let soon = []
let all_there = false
function ahead(file) {
  if (all_there || !view_rows) return null
  const first = Math.floor((view_from - 1) / TILE), last = Math.floor((view_from + view_rows - 2) / TILE), most = Math.ceil(plan.height / TILE) - 1
  const near = (...list) => { for (const n of list) if (n >= 0 && n <= most) { const t = tile(n); send(t.what, t.paint, t.whole, t.left, t.wide, "one") } }
  const only_draw = file || !S.keep
  const next = (state) => { filing = only_draw || state.file === true; prepare(state); filing = only_draw }
  early = true
  filing = only_draw
  try {
    if (soon[0]) next(soon[0])
    if (S.count) {
      S.playing = !S.playing
      try { for (let n = first; n <= last; n++) near(n) } finally { S.playing = !S.playing }
    }
    near(last + 1, last + 2, first - 1)
    soon.slice(1).forEach(next)
    near(last + 3, first - 2)
    all_there = !file || !S.keep
    return null
  } catch (e) {
    if (e.one === undefined) throw e
    return e
  } finally { early = filing = false }
}
// Of all that, the terminal gets nothing any more: it's out of view.
function thin() {
  const keep = S.keep
  S.keep = 0
  const out = tidy()
  S.keep = keep
  all_there = false
  return out
}
// What the pane takes to look like `state`.
function prepare(state) {
  if (state.cols !== S.cols || look_like(state) !== S.look) return
  const was = [S, items, plan, spots, view_from, view_rows]
  try {
    items = state.items
    S = { ...state, items: undefined, look: S.look }
    lay_out()
    spots = []
    draw_parts()
  } finally { [S, items, plan, spots, view_from, view_rows] = was }
}

function middle(row, view) {
  const { ch, cols, cw } = S
  let from = S.top
  if (!from) { // where it reads, or at the end once you've sent something
    from = 1
    const at = S.marked ? plan.agents[S.marked] : S.pos > 1 && plan.sections[S.pos]
    if (S.end) from = plan.height - view + 1
    else if (at && (at.y + at.h) / ch > view * 0.75) from = Math.floor(at.y / ch - view / 5) + 1
  }
  from = Math.max(1, Math.min(from, plan.height - view + 1))
  view_from = from
  view_rows = view
  const used = []
  let out = ""
  for (let n = Math.floor((from - 1) / TILE); n * TILE < Math.min(plan.height, from - 1 + view); n++) {
    const t = tile(n)
    const skip = Math.max(0, from - 1 - n * TILE), rows = Math.min(t.whole, from - 1 + view - n * TILE) - skip
    if (rows < 1) continue
    used.push(TILES + n)
    out += show(TILES + n, t.what, t.paint, { row: row + n * TILE + skip - from + 1, rows, whole: t.whole, skip, left: t.left, wide: t.wide })
  }
  out += clear(TILES, Infinity, used)
  out += patch("middle", between((from - 1) * ch, (from - 1 + view) * ch).flatMap(([it, p]) => colored(it, p)).map((c) => {
    if (c.paint) return c
    const near = between(c.y - ch, c.y + c.h + ch)
    if (near.some(([it, p]) => colored(it, p).some((o) => !o.set && !o.paint))) c.set = undefined
    return { ...c, what: [about(near, c.y), near.map(([it]) => it.kind === "say" ? it.to === S.pos && S.count > 0 : it.to === S.marked)] }
  }), (area) => between(area.y, area.y + area.h).forEach(([it, p]) => draw_item(it, p, area)), row - from + 1, from - 1, from + view - 2)
  items.forEach((it, i) => {
    if (!it.id) return
    if (it.kind === "icons") {
      it.list.forEach((icon, k) => {
        const y = plan.places[i].y + Math.floor(k / it.across) * 60 * u + (row - from) * ch
        const a = Math.max(y, (row - 1) * ch), b = Math.min(y + 60 * u, (row - 1 + view) * ch)
        if (b - a >= ch / 2) spot(it.id, plan.left + (k % it.across) * it.each, a, it.each, b - a, k + 1)
      })
      return
    }
    const p = plan.places[i], next = it.kind !== "pill" && plan.places[i + 1]
    const y = p.y + (row - from) * ch, h = next ? next.y - p.y : p.h
    const a = Math.max(y, (row - 1) * ch), b = Math.min(y + h, (row - 1 + view) * ch)
    const w = it.kind === "pill" ? 200 * u : cols * cw
    if (b - a >= ch / 2) spot(it.id, (cols * cw - w) / 2, a, w, b - a, it.kind === "pill" ? undefined : it.to)
  })
  return { out, from }
}

// The top: the name, how it's going, Auto. --------------------------------------------------

function top_rows() { return Math.ceil(50 * u / S.ch) }
function draw_top(rows) {
  const W = S.cols * S.cw, H = rows * S.ch, pad = 16 * u, mid = H / 2 - u
  const face = S.agents ? 0 : 42 * u // the chat's picture, before its name
  if (S.picking) spot("icon", 0, 0, W * 0.6, H)
  if (face) spot("icon", 0, 0, pad + face - 2 * u, H)
  spot("panes", pad + face - 2 * u, 0, W * 0.55 - face, H)
  const auto = 62 * u, lit = S.agents ? S.edit && !S.picking : S.auto // the switch at the right, which has other uses in the list
  let right = W - pad
  if (S.small) { right -= 30 * u; spot("small", right, 0, 30 * u + pad, H) }
  spot(S.picking ? "icon" : S.agents ? "edit" : "auto", right - auto - 6 * u, 0, auto + 12 * u, H)
  const how = S.agents ? "" : S.asks ? "Needs you" : S.working ? "Working" : S.fresh ? "New reply" : ""
  const how_w = how ? measure(how, 13 * u, W, { cut: true, weight: "medium" }).w : 0
  const how_x = right - auto - 14 * u - how_w
  if (S.fresh && how === "New reply") spot("fresh", how_x - 8 * u, 0, how_w + 14 * u, H)
  const x = pad + face, title = S.picking ? "Icon for " + S.name : S.edit ? "Tap one to change it" : S.agents ? "Agents" : S.name, room = (how ? how_x : right - auto) - x - 34 * u
  const what = [title, S.icon, how, S.auto, S.elsewhere, S.agents, S.small, S.edit, S.picking]
  const paint = () => {
    if (face) badge(S.icon, S.name, pad, mid - 16 * u, 32 * u, "press", "text")
    if (face) pencil(pad, mid - 16 * u, 32 * u, 13 * u)
    const w = label(title, x, 0, room, 2 * mid, 18 * u, { weight: "bold" })
    symbol(S.agents ? "chevron.up" : "chevron.down", x + w + 15 * u, mid + u, 12 * u, "dim", "bold")
    if (S.elsewhere && !S.agents) box(x + w + 26 * u, mid - 3 * u, 8 * u, 8 * u, 4 * u, "blue")
    if (how) label(how, how_x, 0, how_w + 4, 2 * mid, 13 * u, { weight: "medium", tint: S.asks ? "yellow" : how === "New reply" ? "blue" : "dim" })
    box(right - auto, mid - 14 * u, auto, 28 * u, 14 * u, lit ? "blue" : "card")
    label(S.picking ? "Cancel" : S.edit ? "Done" : S.agents ? "Icons" : "Auto", right - auto, mid - 14 * u, auto, 28 * u, 13 * u, { weight: "semibold", at: 0.5, tint: lit ? "on_blue" : "dim" })
    if (S.small) symbol("chevron.down.2", right + 18 * u, mid, 11 * u, "dim", "semibold")
    ink.line.set
    $.NSBezierPath.fillRect($.NSMakeRect(0, H - Math.max(1, u * 0.7), W, Math.max(1, u * 0.7)))
  }
  const patches = []
  const add = (what, x, y, w, h, set) => patches.push({ what, x, y, w, h, set })
  if (face && EMOJI.test(S.icon || "")) add(["badge", S.icon], pad, mid - 16 * u, 36 * u, 36 * u)
  if (EMOJI.test(title)) add(["title", what], x, 0, room, H)
  else if (S.elsewhere && !S.agents) add(["dot"], x + Math.min(room, measure(title, 18 * u, room, { weight: "bold", cut: true }).w) + 26 * u, mid - 3 * u, 8 * u, 8 * u, "blue")
  if (how && how !== "Working") add(["how", how], how_x, mid - 9 * u, how_w + 4, 18 * u, S.asks ? "yellow" : "blue")
  if (lit) add(["auto", S.picking, S.edit, S.agents], right - auto, mid - 14 * u, auto, 28 * u)
  return show(TOP, what, paint, { row: 1, rows }) + patch("top", patches, paint, 1, 0, rows - 1)
}

// The bottom: how far it is, the field you type in, the buttons. -------------------------------

// The text in the field, in lines, with where each character is, for the cursor.
function typed(width) {
  const text = S.text || "", size = 16 * u
  const chars = Array.from(text)
  const store = $.NSTextStorage.new
  store.mutableString.setString(text + "\u200b")
  store.setAttributesRange(look_of(size, {}), $.NSMakeRange(0, text.length + 1))
  const manager = $.NSLayoutManager.alloc.init, room = $.NSTextContainer.alloc.initWithContainerSize($.NSMakeSize(width, 1e6))
  room.lineFragmentPadding = 0
  manager.addTextContainer(room)
  store.addLayoutManager(manager)
  manager.ensureLayoutForTextContainer(room)
  const lines = []
  let at = 0
  for (let i = 0; i <= chars.length; i++) {
    const g = manager.glyphIndexForCharacterAtIndex(at)
    const r = manager.lineFragmentRectForGlyphAtIndexEffectiveRange(g, null)
    const x = manager.locationForGlyphAtIndex(g).x
    let l = lines[lines.length - 1]
    if (!l || l.y !== r.origin.y) lines.push(l = { y: r.origin.y, h: r.size.height, from: i + 1, to: i, x: [] })
    l.x.push(Math.round(x))
    if (i < chars.length && chars[i] !== "\n") l.to = i + 1
    at += i < chars.length ? chars[i].length : 0
  }
  return { lines, chars }
}

const OUT = "macwindow.on.rectangle"
function draw_bottom() {
  const { cw, ch, cols, talk } = S
  const W = cols * cw, pad = 14 * u
  const wide = Math.min(W - 2 * pad, 720 * u), left = Math.round((W - wide) / 2)
  const has_text = /\S/.test(S.text || "")
  const card = !talk && !S.note && S.card
  if (S.agents && !talk && !S.note && !card && !S.url && !(S.picking && S.compose)) { // the list has all of it
    return { out: clear(BOTTOM, BOTTOM, []) + clear(PATCHES.bottom, PATCHES.bottom + 99, []), rows: 0 }
  }
  // From the top down: the line, the field (or the words you say), the buttons.
  const card_text = card ? measure(card.text, 15 * u, wide - 28 * u).h : 0
  const line_h = card ? card_text + 78 * u : 26 * u, gap = 8 * u
  let field, field_h = 0
  const beside = S.field && !talk && !S.agents ? 56 * u : 0 // the microphone, at the field's right
  const broad = wide - beside
  const words = talk ? [S.text, talk.text].filter((t) => /\S/.test(t || "")).join(" ") : ""
  if (talk && words) {
    field_h = Math.min(measure(words, 16 * u, wide - 28 * u).h, 4 * 23 * u) + 20 * u
  } else if (S.field && !talk) {
    const t = typed(broad - (has_text ? 62 : 28) * u)
    const at = t.lines.findIndex((l, i) => S.at < (t.lines[i + 1] || { from: Infinity }).from - 1 || i === t.lines.length - 1)
    const most = Math.min(t.lines.length, 6), first = Math.max(0, Math.min(at, t.lines.length - most))
    field = { ...t, at, first, most, lh: t.lines[0].h }
    field_h = most * field.lh + 20 * u
  }
  const row_h = 60 * u
  const need = line_h + (field_h ? field_h + gap : 0) + row_h + 10 * u
  const rows = Math.ceil(need / ch), H = rows * ch, y0 = (S.rows - rows) * ch
  const line_y = 0, field_y = line_h, row_y = H - 6 * u - row_h, mid = row_y + row_h / 2
  const middle_x = W / 2
  const paints = [], patches = []
  const near = field_h ? [S.text, S.at, S.selection, S.focus, S.hint, words] : 0
  const add = (what, x, y, w, h, set) => { // the field can be in the cells it takes
    const over = Math.ceil((y + h) / ch) * ch > field_y && Math.floor(y / ch) * ch < field_y + field_h
    patches.push({ what: [what, over && near], x, y, w, h, set })
  }
  let patching = false // what's only on a patch isn't on the picture under it
  const button = (id, cx, d, name, { fill, tint = "text", size = 0.42, off, grow = 1.35, cy = mid } = {}) => {
    const r = d / 2
    spot(id, cx - r * grow, y0 + cy - r * 1.2, d * grow, d * 1.2, undefined, off)
    if (S.pressed === id && fill !== "blue") add(["pressed", id, off], cx - r, cy - r, d, d, "one")
    paints.push(() => {
      const lit = S.pressed === id && patching
      if (fill || lit) box(cx - r, cy - r, d, d, r, lit && fill !== "blue" ? "press" : fill)
      symbol(name, cx, cy, d * size, off ? "faint" : tint, "semibold")
    })
  }

  if (S.url) {
    spot("url", left, y0 + mid - 26 * u, wide, 52 * u)
    add("url", left, mid - 26 * u, wide, 52 * u)
    paints.push(() => {
      box(left, mid - 26 * u, wide, 52 * u, 26 * u, "blue")
      label("Tap here to listen", left, mid - 26 * u, wide, 52 * u, 17 * u, { weight: "semibold", at: 0.5, tint: "on_blue" })
    })
  } else if (talk) {
    const ready = talk.state === "listening" || talk.state === "full"
    button("cancel", left + 24 * u, 46 * u, "xmark", { fill: "card" })
    button("keep", left + wide - 84 * u, 46 * u, "checkmark", { fill: "card", off: !ready, grow: 1.1 })
    button("send", left + wide - 27 * u, 54 * u, "arrow.up", { fill: ready ? "blue" : "card", tint: "on_blue", off: !ready, grow: 1.1 })
    if (ready) add(["send", S.pressed === "send"], left + wide - 54 * u, mid - 27 * u, 54 * u, 54 * u)
    if (ready) add([talk.state, talk.seconds, talk.meter], left + 60 * u, mid - 22 * u, wide - 180 * u, 44 * u)
    paints.push(() => {
      const a = left + 60 * u, b = left + wide - 120 * u
      const say = ready ? null : talk.state === "writing" ? "Writing it down" : "Starting"
      if (say) return label(say, a, row_y, b - a, row_h, 15 * u, { tint: "dim", at: 0.5 })
      const t = Math.floor(talk.seconds || 0), time = talk.state === "full" ? "Stopped" : `${Math.floor(t / 60)}:${String(t % 60).padStart(2, "0")}`
      const w = label(time, a, row_y, b - a, row_h, 15 * u, { weight: "medium", tint: "red" }) + 10 * u
      const meter = (talk.meter || "").slice(-Math.floor((b - a - w) / (5 * u)))
      ink.blue.set
      Array.from(meter).forEach((d, i) => { const h = (3 + 4.4 * d) * u; rounded(a + w + i * 5 * u, mid - h / 2, 3 * u, h, 1.5 * u).fill })
    })
  } else if (!S.agents) {
    const reach = Math.min(wide / 2 - 24 * u, 150 * u), near = Math.min(reach * 0.55, 76 * u)
    if (S.compose && !S.field) button("write", middle_x - reach, 46 * u, "keyboard", { fill: "card" })
    button("prev", middle_x - near, 46 * u, "backward.fill")
    button("play", middle_x, 58 * u, S.playing ? "pause.fill" : "play.fill", { fill: "blue", tint: "on_blue", grow: 1.1 })
    add(["play", S.playing], middle_x - 29 * u, mid - 29 * u, 58 * u, 58 * u)
    button("next", middle_x + near, 46 * u, "forward.fill")
    if (beside) button("talk", left + wide - 22 * u, 44 * u, "mic.fill", { fill: "card", cy: field_y + field_h - 21 * u, grow: 1.2 })
    else button("talk", middle_x + reach, 46 * u, "mic.fill", { fill: "card" })
  }

  if (S.picking && S.compose) button("write", middle_x, 46 * u, "keyboard", { fill: "card" })
  if (field && !S.agents) {
    if (S.focus || EMOJI.test(S.text || S.hint)) add("field", left, field_y, broad, field_h)
    else if (has_text) add("post", left + broad - 36 * u, field_y + field_h - 35 * u, 30 * u, 30 * u)
    if (has_text) spot("post", left + broad - 44 * u, y0 + field_y, 50 * u, field_h)
    spot("box", left, y0 + field_y - 4 * u, broad, field_h + 8 * u)
    paints.push(() => {
      box(left, field_y, broad, field_h, Math.min(field_h / 2, 20 * u), "card")
      if (S.focus) edge(left, field_y, broad, field_h, Math.min(field_h / 2, 20 * u), "blue", 1.6 * u)
      const x = left + 14 * u
      field.lines.slice(field.first, field.first + field.most).forEach((l, i) => {
        const y = field_y + 10 * u + i * field.lh
        const px = (at) => at - (l.from - 1) < l.x.length ? l.x[at - (l.from - 1)] : l.x[l.x.length - 1]
        const [a, b] = S.selection || []
        if (S.selection && a < l.to + 1 && b >= l.from) {
          ink.select.set
          $.NSBezierPath.fillRect($.NSMakeRect(x + px(Math.max(a, l.from - 1)), y, Math.max(3 * u, px(Math.min(b, l.to)) - px(Math.max(a, l.from - 1))), field.lh))
        }
        write(field.chars.slice(l.from - 1, l.to).join(""), x, y, broad, field.lh * 1.3, 16 * u, {})
        if (S.focus && !S.selection && i + field.first === field.at) box(x + px(S.at) - u, y + 1.5 * u, 2 * u, field.lh - 2 * u, u, "blue")
      })
      if (!S.text) label(S.hint, x, field_y, broad - 28 * u, field_h, 16 * u, { tint: "faint" })
      if (has_text) {
        box(left + broad - 36 * u, field_y + field_h - 35 * u, 30 * u, 30 * u, 15 * u, "blue")
        symbol("arrow.up", left + broad - 21 * u, field_y + field_h - 20 * u, 14 * u, "on_blue", "bold")
      }
    })
  } else if (talk && words) {
    if (EMOJI.test(words)) add("words", left, field_y, wide, field_h)
    paints.push(() => {
      box(left, field_y, wide, field_h, 18 * u, "card")
      const all = measure(words, 16 * u, wide - 28 * u).h, seen = field_h - 20 * u
      $.NSGraphicsContext.saveGraphicsState
      $.NSBezierPath.clipRect($.NSMakeRect(left, field_y + 9 * u, wide, seen + 2 * u))
      write(words, left + 14 * u, field_y + 10 * u - Math.max(0, all - seen), wide - 27 * u, all + 4, 16 * u, {})
      $.NSGraphicsContext.restoreGraphicsState
    })
  }

  const over = S.pos > S.count, part = S.count ? (over ? 1 : (S.pos - 1) / S.count) : 0
  const where = over ? "" : `${S.pos} of ${S.count}`
  const bar = !S.note && !card && !talk && !S.agents && S.count > 0, bar_y = line_y + line_h / 2 - 2 * u
  const out_w = bar && S.window ? 30 * u : 0 // the button to go on in a window
  const where_w = (where ? measure(where, 12 * u, wide, { cut: true, weight: "medium" }).w + 12 * u : 0) + out_w
  // A question, with its two answers at the right.
  const answers = card ? [["card_no", card.no], ["card_yes", card.yes]].map(([id, text]) => ({ id, text, w: measure(text, 15 * u, wide, { cut: true, weight: "semibold" }).w + 32 * u })) : []
  const answers_y = line_y + card_text + 24 * u
  answers.reduceRight((right, a) => (a.x = right - a.w, spot(a.id, a.x - 4 * u, y0 + answers_y - 5 * u, a.w + 8 * u, 46 * u), a.x - 8 * u), left + wide - 12 * u)
  if (card) add(["card", card, S.pressed], left, line_y, wide, line_h - 6 * u)
  if (S.note) add(["note", S.note], left, line_y, wide, line_h)
  if (bar) add(["bar", S.pos, S.count, S.window, S.pressed === "window"], left, line_y, wide, line_h)
  if (out_w) spot("window", left + wide - out_w - 8 * u, y0 + line_y - 8 * u, out_w + 24 * u, line_h + 8 * u)
  paints.push(() => {
    if (card) {
      box(left, line_y, wide, line_h - 6 * u, 18 * u, "card")
      write(card.text, left + 14 * u, line_y + 12 * u, wide - 27 * u, card_text + 4, 15 * u, {})
      for (const { id, text, x, w } of answers) {
        const yes = id === "card_yes"
        box(x, answers_y, w, 36 * u, 18 * u, yes ? "blue" : "press")
        label(text, x, answers_y, w, 36 * u, 15 * u, { weight: "semibold", at: 0.5, tint: yes ? "on_blue" : "text" })
      }
      return
    }
    if (S.note) return label(S.note, left, line_y, wide, line_h, 13 * u, { tint: "yellow", at: 0.5, weight: "medium" })
    if (!bar || !patching) return
    const long = wide - where_w
    box(left, bar_y, long, 4 * u, 2 * u, "line")
    if (part) box(left, bar_y, Math.max(4 * u, long * part), 4 * u, 2 * u, "blue")
    if (where) label(where, left + long, line_y, where_w - out_w, line_h, 12 * u, { weight: "medium", tint: "dim", at: 1 })
    if (out_w) symbol(OUT, left + wide - 11 * u, line_y + line_h / 2 - 0.5 * u, 17 * u, S.pressed === "window" ? "blue" : "dim", "medium")
  })

  // What's on a patch needn't be right under it.
  const what = [field_h, !!S.note, card, !!S.url, S.agents, S.focus || [S.text, S.hint], S.field, S.compose,
    S.picking, talk && [talk.state, words]]
  const paint = (all) => { patching = all; paints.forEach((p) => p()) }, at = S.rows - rows + 1
  const out = show(BOTTOM, what, () => paint(false), { row: at, rows }) + patch("bottom", patches, () => paint(true), at, 0, rows - 1)
  let place
  if (field) {
    place = { x: left + 14 * u, y: y0 + field_y + 10 * u, lh: field.lh, first: field.first + 1, lines: field.lines.map(({ from, to, x }) => ({ from, to, x })) }
  }
  return { out, rows, place }
}

// All of it ---------------------------------------------------------------------------------------

// `state` is what bar.lua sends: cols, rows, cw, ch, the size of a cell in pixels; unit, that
// of a point; theme; items, what scrolls, left out when it's as before; anew, when the
// terminal has none of the pictures any more; again, when it has them, but not in their places;
// keep, how many pixels it may have that aren't in view; and what the functions above read from S.
// With only `ahead` in it there's nothing new, and the answer is { ahead, size, more }: something
// to write, how many bytes a device gets for it, and whether there may be more to do. `file` is
// for that: see there. `soon` with it has some states the pane may be in after the next tap. And
// with `thin` it only takes away what isn't in view.
const look_like = (state) => JSON.stringify([state.cw, state.ch, state.unit, state.theme])
function draw(state) {
  const look = look_like(state)
  let out = ""
  if (look !== S.look) {
    for (const k of Object.keys(symbols)) delete symbols[k]
    colors(state.theme)
  }
  if (look !== S.look || state.anew) {
    out += graphics("a=d,d=A")
    have = {}
    shown = {}
  } else if (state.cols !== S.cols || state.rows !== S.rows || state.again) {
    out += graphics("a=d,d=a") // they're put in their new places, and not sent again
    shown = {}
  }
  const relay = state.items || look !== S.look || state.cols !== S.cols
  if (state.items) { items = state.items; if (Object.keys(sizes).length > 4000) sizes = {} }
  S = { ...state, items: undefined, look }
  all_there = false
  u = S.unit
  if (relay) lay_out()
  spots = []
  const { a, b, m, top, view } = draw_parts()
  return { out: out + a + m.out + b.out + tidy(), spots, field: b.place, from: m.from, height: plan.height, view, first: top + 1 }
}

function draw_parts() {
  const top = top_rows(), a = draw_top(top), b = draw_bottom(), view = Math.max(1, S.rows - top - b.rows)
  return { a, b, m: middle(top + 1, view), top, view }
}

function run([folder]) {
  dir = folder
  sweep()
  const input = $.NSFileHandle.fileHandleWithStandardInput, output = $.NSFileHandle.fileHandleWithStandardOutput
  let waiting = $.NSMutableData.alloc.init
  for (let n = 0; ; ) {
    const data = input.availableData
    if (!Number(data.length)) return drawn.forEach(({ file }) => remove(file))
    waiting.appendData(data)
    const text = $.NSString.alloc.initWithDataEncoding(waiting, 4)
    if (text.isNil() || !text.js.endsWith("\n")) continue // the rest of it is on its way
    waiting = $.NSMutableData.alloc.init
    for (const line of text.js.split("\n")) {
      if (!line) continue
      let answer
      try {
        const state = JSON.parse(line)
        if (state.soon) { soon = state.soon; all_there = false }
        const one = state.ahead && !state.thin && ahead(state.file)
        answer = state.thin ? { ahead: thin() } : state.ahead ? { ahead: one ? one.one : "", size: one ? one.size : 0, more: one !== null } : draw(state)
      } catch (e) { answer = { error: String(e) + " " + (e.line || "") } }
      answer.n = ++n
      output.writeData($(JSON.stringify(answer) + "\n").dataUsingEncoding(4))
    }
  }
}
