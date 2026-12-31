// The pictures in the terminal: which it has, where they are, and what to write to it.

const TILE = 12 // rows
// Places for pictures; a tile's is TILES + n.
const TOP = 1, BOTTOM = 2, SIDE = 3, TILES = 1000
const PATCHES = { top: 100, bottom: 200, side: 300, middle: 400 }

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
let beyond = 0                  // the columns at the left that are the list's: see draw_side

// Show a picture in a place, drawn anew unless the terminal has that already. `what` says all
// there is in it. It's `whole` rows high, and `rows` rows of it are shown from row `row` on,
// without the first `skip`; `left` and `wide` are the columns it takes, if not all; `set` is
// that of its colors.
function show(
  place, what, paint, { row, rows, whole = rows, skip = 0, left = 0, wide = S.cols, set = "one", over = 0 }
) {
  const { cw, ch } = S
  let [out, p] = send(what, paint, whole, left, wide, set)
  if (early) return ""
  const was = shown[place], at = [p.id, row, rows, skip, left + beyond].join()
  if (was && was.at === at) return out
  shown[place] = { id: p.id, at, seen: now }
  out += `\x1b[${row};${left + beyond + 1}H` + graphics(
    `a=p,i=${p.id},p=${place},x=0,y=${skip * ch},w=${wide * cw},h=${rows * ch},`
    + `c=${wide},r=${rows},C=1${over ? ",z=" + over : ""}`
  )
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
    const what = [kind, p.paint ? p.what(area) : p.what, p.y - area.y, p.x - area.x]
    out += show(PATCHES[kind] + i, what, () => only(area, () => (p.paint || paint)(area)), {
      row: row + a, rows: b - a, whole: bottom - top, skip: a - top, left, wide: right - left,
      set: p.set || "full", over: p.over || 1,
    })
  })
  return out + clear(PATCHES[kind], kind === "middle" ? TILES - 1 : PATCHES[kind] + 99, used)
}

// What can be tapped, in cells counted from 1: every cell that's part of it, or with `to`,
// for things one below the other, up to where the next one begins.
let spots = []
function spot(id, x, y, w, h, to, off) {
  const { cw, ch, cols, rows } = S
  const [low, high] = to ? [Math.round, Math.round] : [Math.floor, Math.ceil]
  const left = Math.max(0, low(x / cw + 0.01)), top = Math.max(0, low(y / ch + 0.01))
  const right = Math.min(cols, high((x + w) / cw - 0.01)), bottom = Math.min(rows, high((y + h) / ch - 0.01))
  spots.push(
    { id, x: left + beyond + 1, y: top + 1, w: Math.max(1, right - left), h: Math.max(1, bottom - top), to, off }
  )
}
