// Text with styles, code and photos, for a conversation.

// Text in which some parts have a style of their own, on lines that are all as high. What's known
// of one is kept: { h, w, boxes = where its links and `code` are }.
let texts = {}
const mono = (size, weight = "regular") => fonts["m" + size + weight] = fonts["m" + size + weight]
  || $.NSFont.monospacedSystemFontOfSizeWeight(size, WEIGHT[weight])
function slanted(size, weight) {
  const key = "i" + size + weight
  if (!fonts[key]) {
    const f = font(size, weight), d = f.fontDescriptor.fontDescriptorWithSymbolicTraits(1)
    const made = d.isNil() ? null : $.NSFont.fontWithDescriptorSize(d, size)
    fonts[key] = made && !made.isNil() ? made : f
  }
  return fonts[key]
}
const HIGH = 1.45 // of a line
function rich(runs, width, { size = 16 * u, weight = "regular", tint = "text" } = {}) {
  width = Math.max(size, Math.floor(width))
  const key = [width, size, weight, tint, JSON.stringify(runs)].join("|")
  if (texts[key]) return texts[key]
  if (Object.keys(texts).length > 4000) texts = {}
  const t = texts[key] = {
    width, size, weight, tint, parts: [], looks: {}, boxes: [], high: Math.round(size * HIGH), colored: tint === "red",
  }
  let all = ""
  for (const [text, how = "", to] of runs) {
    const code = /[cn]/.test(how), s = code ? "\u202f" + text + "\u202f" : text // room at its sides
    if (code || /l/.test(how)) {
      t.boxes.push({ from: all.length, to: all.length + s.length, code, opens: to, file: /n/.test(how) })
    }
    if (/[ln]/.test(how) || EMOJI.test(text)) t.colored = true
    t.parts.push([all.length, s.length, how])
    all += s
  }
  t.all = all
  const whole = attributed(t)
  if (!t.boxes.length) {
    const r = whole.boundingRectWithSizeOptionsContext($.NSMakeSize(width, 1e6), LINES, $())
    t.w = Math.ceil(r.size.width)
    t.h = Math.max(1, Math.round(r.size.height / t.high)) * t.high
    return t
  }
  // Where a part of it is, line by line.
  const store = $.NSTextStorage.new
  store.setAttributedString(whole)
  const manager = $.NSLayoutManager.alloc.init
  const room = $.NSTextContainer.alloc.initWithContainerSize($.NSMakeSize(width, 1e6))
  room.lineFragmentPadding = 0
  manager.usesFontLeading = false
  manager.addTextContainer(room)
  store.addLayoutManager(manager)
  manager.ensureLayoutForTextContainer(room)
  const used = manager.usedRectForTextContainer(room).size
  t.w = Math.ceil(used.width)
  t.h = Math.max(1, Math.round(used.height / t.high)) * t.high
  const glyph = (at) => manager.glyphIndexForCharacterAtIndex(at)
  const line = (g) => Math.round(manager.lineFragmentRectForGlyphAtIndexEffectiveRange(g, null).origin.y / t.high)
  const boxes = []
  for (const b of t.boxes) {
    const g0 = glyph(b.from), g1 = glyph(b.to - 1), first = line(g0), last = line(g1)
    for (let n = first; n <= last; n++) {
      const g = n === first ? g0 : manager.glyphIndexForPointInTextContainer($.NSMakePoint(1, (n + 0.5) * t.high), room)
      const r = manager.lineFragmentUsedRectForGlyphAtIndexEffectiveRange(g, null)
      const x0 = n === first ? manager.locationForGlyphAtIndex(g0).x : 0
      const after = b.to < all.length ? glyph(b.to) : -1
      const x1 = n === last && after >= 0 && line(after) === n
        ? manager.locationForGlyphAtIndex(after).x : r.origin.x + r.size.width
      if (x1 > x0) {
        boxes.push({ x: x0, y: n * t.high, w: x1 - x0, h: t.high, code: b.code, opens: b.opens, file: b.file })
      }
    }
  }
  t.boxes = boxes
  return t
}
function words_of(text) {
  const s = $.NSMutableAttributedString.alloc.init
  s.mutableString.setString(text)
  return s
}
// The same with fonts and colors, for the set that's drawn with now. Each call from JavaScript takes
// a while, so what a part looks like is kept, and given to it in one.
function look_of_part(t, how) {
  const key = ["part", t.size, t.weight, t.tint, how, Object.values(inks).indexOf(ink)].join()
  if (styles[key]) return styles[key]
  const d = $.NSMutableDictionary.alloc.init
  const weight = /b/.test(how) ? (t.weight === "regular" ? "semibold" : "bold") : t.weight
  if (!styles["high" + t.high]) {
    const p = styles["high" + t.high] = $.NSMutableParagraphStyle.alloc.init
    p.minimumLineHeight = p.maximumLineHeight = t.high
  }
  d.setObjectForKey(styles["high" + t.high], $.NSParagraphStyleAttributeName)
  d.setObjectForKey(
    / /.test(how)
      ? mono(t.size * 0.42) : /[cn]/.test(how) ? mono(t.size * 0.88, weight) : /i/.test(how) ? slanted(t.size, weight)
      : font(t.size, weight),
    $.NSFontAttributeName
  )
  d.setObjectForKey(ink[/[ln]/.test(how) ? "blue" : t.tint], $.NSForegroundColorAttributeName)
  if (/s/.test(how)) d.setObjectForKey($(1), $.NSStrikethroughStyleAttributeName)
  return styles[key] = d
}
function attributed(t) {
  const set = Object.values(inks).indexOf(ink)
  if (t.looks[set]) return t.looks[set]
  const s = words_of(t.all)
  s.setAttributesRange(look_of_part(t, ""), $.NSMakeRange(0, t.all.length))
  for (const [from, long, how] of t.parts) {
    if (!how || !long) continue
    const code = /[cn]/.test(how)
    if (code) s.setAttributesRange(look_of_part(t, how + " "), $.NSMakeRange(from, long)) // with what's at its sides
    s.setAttributesRange(look_of_part(t, how), code ? $.NSMakeRange(from + 1, long - 2) : $.NSMakeRange(from, long))
  }
  return t.looks[set] = s
}
function write_rich(t, x, y) {
  if (beside(x, y, t.width, t.h, t.size / 2)) return
  for (const b of t.boxes) if (b.code) box(x + b.x, y + b.y + t.high * 0.09, b.w, t.high * 0.86, 5 * u, "card")
  attributed(t).drawWithRectOptionsContext(
    $.NSMakeRect(x, y - (t.high - t.size * 1.19) / 2, t.width + 1, t.h + t.size), LINES, $()
  )
}

// Code in its colors, with what look.js knows of it: rows of [[text, color], ...], as wide as there's
// room for. A row is always as high, so of a long one only what's in view is drawn.
const CODE = {
  note: "dim", text: "green", plus: "green", num: "yellow", word: "red", minus: "red", call: "purple", name: "blue",
}
let look_js, coded = {}
// Characters that take two places in a terminal.
const WIDE = new RegExp("[\\u1100-\\u115f\\u2e80-\\ua4cf\\uac00-\\ud7a3\\uf900-\\ufaff\\ufe30-\\ufe4f"
  + "\\uff00-\\uff60\\uffe0-\\uffe6]|\\p{Extended_Pictographic}", "u")

function code_rows(text, lang, most) {
  const key = [most, lang, text].join("|")
  if (coded[key]) return coded[key]
  if (Object.keys(coded).length > 300) coded = {}
  if (look_js === undefined) {
    try {
      look_js = eval(
        $.NSString.stringWithContentsOfFileEncodingError(PLACE + "../window/look.js", 4, null).js + "\n;Look"
      )
    } catch (e) { look_js = null } // it's fine without colors
  }
  let lines
  try { lines = look_js && lang ? look_js.lines(text, lang) : null } catch (e) { lines = null }
  const plain = (s) => s.replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&")
  lines = lines ? lines.map((l) => (l.match(/<i class="\w+">[^<]*<\/i>|[^<]+/g) || []).map((s) => {
    const [, css, inner] = s.match(/^<i class="(\w+)">([^]*)<\/i>$/) || [, null, s]
    return [plain(inner), CODE[css]]
  })) : text.split("\n").map((l) => [[l]])
  const rows = []
  const wide = (c) => c > "\u1100" && WIDE.test(c) ? 2 : 1
  for (const l of lines) {
    let row = [], at = 0
    rows.push(row)
    for (const [s, c] of l) {
      if (s.length + at <= most && !/[\u1100-\uffff]/.test(s)) { row.push([s, c]); at += s.length; continue }
      let some = ""
      for (const ch of s) {
        const w = wide(ch)
        if (at + w > most) { if (some) row.push([some, c]); some = ""; rows.push(row = []); at = 0 }
        some += ch
        at += w
      }
      if (some) row.push([some, c])
    }
  }
  return coded[key] = { rows, colored: rows.some((r) => r.some(([s, c]) => c && c !== "dim" || EMOJI.test(s))) }
}
function write_code(row, x, y, w, size, high) {
  const all = row.map(([s]) => s).join("")
  if (!all || beside(x, y, w, high)) return
  const s = words_of(all)
  s.setAttributesRange(code_look(size, "text"), $.NSMakeRange(0, all.length))
  let at = 0
  for (const [text, c] of row) {
    if (c) s.addAttributeValueRange($.NSForegroundColorAttributeName, ink[c], $.NSMakeRange(at, text.length))
    at += text.length
  }
  s.drawWithRectOptionsContext($.NSMakeRect(x, y + (high - size * 1.2) / 2, w + size, high * 1.5), LINES, $())
}
function code_look(size, tint) {
  const key = ["code", size, tint, Object.values(inks).indexOf(ink)].join()
  if (styles[key]) return styles[key]
  const d = $.NSMutableDictionary.alloc.init
  d.setObjectForKey(mono(size), $.NSFontAttributeName)
  d.setObjectForKey(ink[tint], $.NSForegroundColorAttributeName)
  return styles[key] = d
}
const advance = (size) => fonts["w" + size] = fonts["w" + size]
  || $("0".repeat(100)).sizeWithAttributes(code_look(size, "text")).width / 100

// The pictures in it. A file that isn't there yet is asked for: see `wants`.
let photos = {}, wants = {}
const there = (file) => !!file && $.NSFileManager.defaultManager.fileExistsAtPath(file)
function photo(file) {
  if (photos[file]) return photos[file]
  if (Object.keys(photos).length >= 24) photos = {}
  const image = $.NSImage.alloc.initWithContentsOfFile(file)
  return image.isNil() ? null : photos[file] = image
}
function draw_photo(file, x, y, w, h, r) {
  const image = photo(file)
  box(x, y, w, h, r, "card")
  if (!image) return symbol("photo", x + w / 2, y + h / 2, 22 * u, "dim")
  const { width, height } = image.size, k = Math.max(w / width, h / height) // it fills its place
  $.NSGraphicsContext.saveGraphicsState
  rounded(x, y, w, h, r).addClip
  $.NSGraphicsContext.currentContext.imageInterpolation = 3
  image.drawInRectFromRectOperationFractionRespectFlippedHints(
    $.NSMakeRect(x + (w - width * k) / 2, y + (h - height * k) / 2, width * k, height * k), $.NSZeroRect, 2, 1, true,
    $()
  )
  $.NSGraphicsContext.restoreGraphicsState
  edge(x, y, w, h, r, "line", u)
}
