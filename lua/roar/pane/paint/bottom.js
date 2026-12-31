// The bottom: how far it is, the field you type in, the buttons.
//
// From the top down that's a line, the field (or the words you say), and the buttons. On a computer
// the buttons come before the field, and the microphone is in that.

// The text in the field, in lines, and where each character of one is, for the cursor. Asking macOS
// for a place takes a while, so what's known of the last text is kept, and lines out of view have none.
let last_typed = {}
function typed(width) {
  const text = S.text || "", size = 16 * u, key = [width, size, text].join("|")
  if (last_typed.key === key) return last_typed
  const chars = Array.from(text), starts = [] // of each in `text`, where an emoji takes more than one
  let long = 0
  for (const c of chars) { starts.push(long); long += c.length }
  starts.push(long)
  const store = $.NSTextStorage.new
  store.mutableString.setString(text + "\u200b")
  store.setAttributesRange(look_of(size, {}), $.NSMakeRange(0, text.length + 1))
  const manager = $.NSLayoutManager.alloc.init
  const room = $.NSTextContainer.alloc.initWithContainerSize($.NSMakeSize(width, 1e6))
  room.lineFragmentPadding = 0
  manager.addTextContainer(room)
  store.addLayoutManager(manager)
  manager.ensureLayoutForTextContainer(room)
  const lines = [], glyphs = Number(manager.numberOfGlyphs)
  for (let g = 0, i = 0; g < glyphs && i <= chars.length;) {
    const range = Ref(), { size: { height } } = manager.lineFragmentRectForGlyphAtIndexEffectiveRange(g, range)
    const { location, length } = manager.characterRangeForGlyphRangeActualGlyphRange(range[0], null)
    const from = i, end = Number(location) + Number(length)
    while (i <= chars.length && starts[i] < end) i++
    const all = i - from // with the line break, or the one after the text
    const to = i > chars.length || chars[i - 1] === "\n" ? i - 1 : i
    lines.push({ h: height, from: from + 1, to, all, words: chars.slice(from, i).join("") })
    g = Number(range[0].location) + Number(range[0].length)
  }
  const before = last_typed.width === width && last_typed.size === size ? last_typed.lines : []
  // Where the characters of a line are: those it begins with are where they were, but for the last
  // ones, which can be closer to what comes next.
  const place = (l) => {
    if (l.x) return
    const was = before.find((o) => o.x && o.from === l.from) || { x: [], words: "" }
    let same = 0
    while (same < was.words.length && was.words[same] === l.words[same]) same++
    same = Math.max(0, Array.from(was.words.slice(0, same)).length - 3)
    l.x = was.x.slice(0, same)
    for (let i = l.x.length; i < l.all; i++) {
      const g = manager.glyphIndexForCharacterAtIndex(starts[l.from - 1 + i])
      l.x.push(Math.round(manager.locationForGlyphAtIndex(g).x))
    }
  }
  return last_typed = { key, width, size, lines, chars, place }
}

const SHOT = 54 // the size of a picture in the field, over your words

// Where it all goes, in pixels from the top of what this takes.
function measure_bottom() {
  const { talk } = S
  const W = S.cols * S.cw, pad = 14 * u
  const wide = Math.min(W - 2 * pad, 720 * u), left = Math.round((W - wide) / 2)
  const shots = S.field && !talk && S.shots || [], has_text = /\S/.test(S.text || "") || shots.length > 0
  const card = !talk && !S.note && S.card
  const desk = S.desk && S.field && !talk && !S.agents && !S.url
  const card_h = card ? measure(card.text, 15 * u, wide - 28 * u).h : 0
  const line_h = card ? card_h + 78 * u : desk && !S.note ? 12 * u : 26 * u
  const beside = S.field && !talk && !S.agents && !desk ? 56 * u : 0 // the microphone, at the field's right
  const broad = wide - beside

  const words = talk ? [S.text, talk.text].filter((t) => /\S/.test(t || "")).join(" ") : ""
  let field, field_h = 0
  if (talk && words) {
    field_h = Math.min(measure(words, 16 * u, wide - 28 * u).h, 4 * 23 * u) + 20 * u
  } else if (S.field && !talk) {
    const t = typed(broad - (desk ? (has_text ? 104 : 64) : has_text ? 62 : 28) * u)
    const last = t.lines.length - 1
    const at = t.lines.findIndex((l, i) => i === last || S.at < t.lines[i + 1].from - 1)
    const most = Math.min(last + 1, 6), first = Math.max(0, Math.min(at, last + 1 - most))
    t.lines.slice(Math.max(0, first - 1), first + most + 1).forEach(t.place) // a click can be just beside them
    field = { ...t, at, first, most, lh: t.lines[0].h }
    field_h = most * field.lh + (desk ? 25 : 20) * u + (shots.length ? SHOT * u + 8 * u : 0)
  }

  const row_h = desk ? 48 * u : 60 * u
  const need = line_h + (field_h ? field_h + (desk ? 0 : 8 * u) : 0) + row_h + 10 * u
  const rows = Math.ceil(need / S.ch), H = rows * S.ch
  const line_y = desk ? H - need : 0, row_y = desk ? line_y + line_h : H - 6 * u - row_h
  return {
    rows, y0: (S.rows - rows) * S.ch, // that many above it in the pane
    left, wide, broad, beside, middle: W / 2,
    desk, card, card_h, has_text, shots, words, field, field_h, field_y: desk ? row_y + row_h : line_h,
    line_y, line_h, row_y, row_h, mid: row_y + row_h / 2,
  }
}

// Each part adds what can be tapped, how it's drawn, and which of it is on a patch: what has colors
// of its own, or changes while the rest stays.
class Bottom {
  constructor() {
    Object.assign(this, measure_bottom())
    this.paints = []
    this.patches = []
    this.patching = false // what's only on a patch isn't on the picture under it
  }

  tap(id, x, y, w, h, off, to) { spot(id, x, this.y0 + y, w, h, to, off) }
  paint(how) { this.paints.push(how) }
  patch(what, x, y, w, h, set) {
    const { cw, ch } = S // the field can be in the cells it takes
    const top = Math.floor(y / ch) * ch, low = Math.ceil((y + h) / ch) * ch
    const over = low > this.field_y && top < this.field_y + this.field_h
    const near = over && this.field_in(Math.floor(x / cw) * cw, Math.ceil((x + w) / cw) * cw, low)
    this.patches.push({ what: [what, near], x, y, w, h, set: over && S.focus ? undefined : set })
  }

  // What there is of the field between two columns of pixels, and above `low`: all that a picture of
  // that part depends on.
  field_in(x0, x1, low) {
    const { field, words } = this, look = [S.focus, this.has_text, this.field_h, this.shots.length]
    if (low <= this.text_y()) return look // only its border
    if (!field) return [look, words]
    if (!S.text) return [look, S.hint, S.at]
    const left = this.text_x(), room = 8 * u // letters can reach beyond their place
    const a = x0 - left - room, b = x1 - left + room, { selection } = S
    return [look, field.lines.slice(field.first, field.first + field.most).map((l, i) => {
      const from = l.x.findIndex((x, k) => (k + 1 < l.x.length ? l.x[k + 1] : x + 32 * u) > a)
      if (from < 0) return 0
      let to = from
      while (to < l.x.length && l.x[to] < b) to++
      const here = S.focus && i + field.first === field.at && S.at - l.from + 1
      return [
        Array.from(l.words).slice(from, to).join(""), l.x[from], here !== false && here >= from && here <= to && here,
        selection && selection.map((at) => Math.max(from, Math.min(to, at - l.from + 1))),
      ]
    })]
  }

  button(id, cx, d, name, { fill, tint = "text", size = 0.42, off, grow = 1.35, cy = this.mid } = {}) {
    const r = d / 2, pressed = S.pressed === id
    this.tap(id, cx - r * grow, cy - r * 1.2, d * grow, d * 1.2, off)
    if (pressed && fill !== "blue") this.patch(["pressed", id, off], cx - r, cy - r, d, d, "one")
    this.paint(() => {
      const lit = pressed && this.patching
      if (fill || lit) box(cx - r, cy - r, d, d, r, lit && fill !== "blue" ? "press" : fill)
      symbol(name, cx, cy, d * size, off ? "faint" : tint, "semibold")
    })
  }

  // The buttons -----------------------------------------------------------------------

  // One big link instead of them.
  url() {
    const { left, wide, mid } = this, y = mid - 26 * u, h = 52 * u
    this.tap("url", left, y, wide, h)
    this.patch("url", left, y, wide, h)
    this.paint(() => {
      box(left, y, wide, h, h / 2, "blue")
      label("Tap here to listen", left, y, wide, h, 17 * u, { weight: "semibold", at: 0.5, tint: "on_blue" })
    })
  }

  talk() {
    const { talk } = S, { left, wide, mid, row_y, row_h } = this
    const ready = talk.state === "listening" || talk.state === "full"
    this.button("cancel", left + 24 * u, 46 * u, "xmark", { fill: "card" })
    this.button("keep", left + wide - 84 * u, 46 * u, "checkmark", { fill: "card", off: !ready, grow: 1.1 })
    const send = { fill: ready ? "blue" : "card", tint: "on_blue", off: !ready, grow: 1.1 }
    this.button("send", left + wide - 27 * u, 54 * u, "arrow.up", send)
    if (ready) {
      this.patch(["send", S.pressed === "send"], left + wide - 54 * u, mid - 27 * u, 54 * u, 54 * u)
      this.patch([talk.state, talk.seconds, talk.meter], left + 60 * u, mid - 22 * u, wide - 180 * u, 44 * u)
    }
    this.paint(() => {
      const x = left + 60 * u, room = wide - 180 * u
      if (!ready) {
        const say = talk.state === "writing" ? "Writing it down" : "Starting"
        return label(say, x, row_y, room, row_h, 15 * u, { tint: "dim", at: 0.5 })
      }
      const t = Math.floor(talk.seconds || 0)
      const time = talk.state === "full" ? "Stopped" : `${Math.floor(t / 60)}:${String(t % 60).padStart(2, "0")}`
      const w = label(time, x, row_y, room, row_h, 15 * u, { weight: "medium", tint: "red" }) + 10 * u
      const meter = (talk.meter || "").slice(-Math.floor((room - w) / (5 * u)))
      ink.blue.set
      Array.from(meter).forEach((loud, i) => {
        const h = (3 + 4.4 * loud) * u
        rounded(x + w + i * 5 * u, mid - h / 2, 3 * u, h, 1.5 * u).fill
      })
    })
  }

  // The player on a computer: small, over the field.
  player_at_desk() {
    const { left, wide, broad, middle, mid, row_y, row_h, field_y, field_h } = this
    this.button("prev", middle - 50 * u, 42 * u, "backward.fill", { grow: 1.15 })
    this.button("play", middle, 46 * u, S.playing ? "pause.fill" : "play.fill", { size: 0.56, grow: 1.1 })
    this.button("next", middle + 50 * u, 42 * u, "forward.fill", { grow: 1.15 })

    const x = left + wide - 58 * u, y = mid - 16 * u
    this.tap("auto", x, row_y, 58 * u, row_h)
    if (S.auto) this.patch(["auto", S.top && 1], x, y, 54 * u, 32 * u)
    this.paint(() => {
      if (S.auto && !this.patching) return
      if (S.auto) box(x, y, 54 * u, 32 * u, 16 * u, "glow")
      label("Auto", x, y, 54 * u, 32 * u, 14 * u, { weight: "medium", at: 0.5, tint: S.auto ? "blue" : "dim" })
    })
    if (S.top) this.button("end", x - 22 * u, 36 * u, "arrow.down", { fill: "card", tint: "dim", grow: 1.1 })

    const mic = this.mic = { x: left + broad - (this.has_text ? 65 : 24) * u, y: field_y + field_h - 24 * u }
    this.tap("talk", mic.x - 21 * u, field_y, 42 * u, field_h)
    if (S.pressed === "talk") this.patch(["pressed", "talk"], mic.x - 18 * u, mic.y - 18 * u, 36 * u, 36 * u)
  }

  // The player on a phone: big, for a thumb.
  player() {
    const { left, wide, beside, middle, mid } = this
    const reach = Math.min(wide / 2 - 24 * u, 150 * u), near = Math.min(reach * 0.55, 76 * u)
    if (S.compose && !S.field) this.button("write", middle - reach, 46 * u, "keyboard", { fill: "card" })
    this.button("prev", middle - near, 46 * u, "backward.fill")
    const play = { fill: "blue", tint: "on_blue", grow: 1.1 }
    this.button("play", middle, 58 * u, S.playing ? "pause.fill" : "play.fill", play)
    this.patch(["play", S.playing], middle - 29 * u, mid - 29 * u, 58 * u, 58 * u)
    this.button("next", middle + near, 46 * u, "forward.fill")
    if (beside) {
      const cy = this.field_y + this.field_h - 21 * u
      this.button("talk", left + wide - 22 * u, 44 * u, "mic.fill", { fill: "card", cy, grow: 1.2 })
    } else this.button("talk", middle + reach, 46 * u, "mic.fill", { fill: "card" })
  }

  // The field -------------------------------------------------------------------------

  text_x() { return this.left + (this.desk ? 18 : 14) * u }
  text_y() { return this.field_y + ((this.desk ? 12.5 : 10) + (this.shots.length ? SHOT + 8 : 0)) * u }

  type() {
    const { desk, left, broad, field_y, field_h, has_text } = this
    const d = (desk ? 36 : 30) * u
    const post = { x: left + broad - (desk ? 42 : 36) * u, y: field_y + field_h - (desk ? 42 : 35) * u }
    if (S.focus || EMOJI.test(S.text || S.hint)) {
      // In parts, so that a letter you type is only a small picture.
      const wide = Math.ceil(110 * u / S.cw) * S.cw, begin = Math.floor(left / S.cw) * S.cw
      for (let x = begin; x < left + broad; x += wide) {
        const from = Math.max(left, x), to = Math.min(left + broad, x + wide)
        this.patch(["field", S.pressed === "talk"], from, field_y, to - from, field_h)
      }
    } else if (has_text) this.patch("post", post.x, post.y, d, d)
    this.pictures()
    if (has_text) this.tap("post", left + broad - 44 * u, field_y, 50 * u, field_h)
    this.tap("box", left, field_y - 4 * u, broad, field_h + 8 * u)
    this.paint(() => {
      const round = Math.min(field_h / 2, (desk ? 24 : 20) * u)
      box(left, field_y, broad, field_h, round, "card")
      if (S.focus) edge(left, field_y, broad, field_h, round, "blue", 1.6 * u)
      else if (desk) edge(left, field_y, broad, field_h, round, "line", Math.max(1, u))
      if (desk) this.draw_mic()
      this.draw_typed()
      if (!S.text) { // in the middle, or under the pictures
        const y = this.shots.length ? this.text_y() : field_y, h = this.shots.length ? this.field.lh : field_h
        label(S.hint, this.text_x(), y, broad - 28 * u, h, 16 * u, { tint: "faint" })
      }
      if (has_text) {
        box(post.x, post.y, d, d, d / 2, "blue")
        symbol("arrow.up", post.x + d / 2, post.y + d / 2, d * 0.47, "on_blue", "bold")
      }
    })
  }

  // Those that go along: each with a way to take it out, and one to look at it.
  pictures() {
    const each = (SHOT + 8) * u, room = this.broad - 130 * u
    this.shots = this.shots.slice(0, Math.max(1, Math.floor(room / each)))
      .map((file, i) => ({ file, i, x: this.text_x() + i * each, y: this.field_y + 12 * u }))
    for (const { file, i, x, y } of this.shots) {
      this.tap("unshot", x + (SHOT - 24) * u, y - 8 * u, 32 * u, 30 * u, undefined, i + 1)
      this.tap("file", x, y, SHOT * u, SHOT * u, undefined, file)
    }
    this.paint(() => this.shots.forEach(({ x, y }) => box(x, y, SHOT * u, SHOT * u, 10 * u, "press")))
  }

  draw_picture({ file, x, y }) {
    const r = 8 * u, cx = x + SHOT * u - 5 * u, cy = y + 5 * u
    if (beside(x, y, (SHOT + 4) * u, SHOT * u, 4 * u)) return
    if (there(file)) draw_photo(file, x, y, SHOT * u, SHOT * u, 10 * u)
    box(cx - r, cy - r, 2 * r, 2 * r, r, "text")
    symbol("xmark", cx, cy, 8 * u, "back", "bold")
  }

  draw_mic() {
    const { x, y } = this.mic
    if (S.pressed === "talk" && this.patching) box(x - 18 * u, y - 18 * u, 36 * u, 36 * u, 18 * u, "press")
    symbol("mic", x, y, 18 * u, "text", "medium")
  }

  // The lines in view, with what's selected, and the cursor.
  draw_typed() {
    const { field } = this, x = this.text_x()
    const [a, b] = S.selection || []
    field.lines.slice(field.first, field.first + field.most).forEach((l, i) => {
      const y = this.text_y() + i * field.lh, start = l.from - 1
      const px = (at) => l.x[Math.min(at - start, l.x.length - 1)]
      if (S.selection && a < l.to + 1 && b >= l.from) {
        const from = px(Math.max(a, start)), to = px(Math.min(b, l.to))
        ink.select.set
        $.NSBezierPath.fillRect($.NSMakeRect(x + from, y, Math.max(3 * u, to - from), field.lh))
      }
      write(field.chars.slice(start, l.to).join(""), x, y, this.broad, field.lh * 1.3, 16 * u, {})
      const here = S.focus && !S.selection && i + field.first === field.at
      if (here) box(x + px(S.at) - u, y + 1.5 * u, 2 * u, field.lh - 2 * u, u, "blue")
    })
  }

  // What you say, the last lines of it.
  say() {
    const { left, wide, field_y, field_h, words } = this
    if (EMOJI.test(words)) this.patch("words", left, field_y, wide, field_h)
    this.paint(() => {
      box(left, field_y, wide, field_h, 18 * u, "card")
      const all = measure(words, 16 * u, wide - 28 * u).h, seen = field_h - 20 * u
      $.NSGraphicsContext.saveGraphicsState
      $.NSBezierPath.clipRect($.NSMakeRect(left, field_y + 9 * u, wide, seen + 2 * u))
      write(words, left + 14 * u, field_y + 10 * u - Math.max(0, all - seen), wide - 27 * u, all + 4, 16 * u, {})
      $.NSGraphicsContext.restoreGraphicsState
    })
  }

  // The line --------------------------------------------------------------------------

  // A question, with its two answers at the right.
  ask() {
    const { card, card_h, left, wide, line_y, line_h } = this
    const y = line_y + card_h + 24 * u, look = { weight: "semibold" }
    const answers = [["card_no", card.no], ["card_yes", card.yes]]
      .map(([id, text]) => ({ id, text, w: measure(text, 15 * u, wide, { cut: true, ...look }).w + 32 * u }))
    let right = left + wide - 12 * u
    for (const a of [...answers].reverse()) {
      a.x = right - a.w
      right = a.x - 8 * u
      this.tap(a.id, a.x - 4 * u, y - 5 * u, a.w + 8 * u, 46 * u)
    }
    this.patch(["card", card, S.pressed], left, line_y, wide, line_h - 6 * u)
    this.paint(() => {
      box(left, line_y, wide, line_h - 6 * u, 18 * u, "card")
      write(card.text, left + 14 * u, line_y + 12 * u, wide - 27 * u, card_h + 4, 15 * u, {})
      for (const { id, text, x, w } of answers) {
        const yes = id === "card_yes"
        box(x, y, w, 36 * u, 18 * u, yes ? "blue" : "press")
        label(text, x, y, w, 36 * u, 15 * u, { ...look, at: 0.5, tint: yes ? "on_blue" : "text" })
      }
    })
  }

  note() {
    const { left, wide, line_y, line_h } = this
    this.patch(["note", S.note], left, line_y, wide, line_h)
    this.paint(() => label(S.note, left, line_y, wide, line_h, 13 * u, { tint: "yellow", at: 0.5, weight: "medium" }))
  }

  // How far it is, and the button to go on in a window.
  progress() {
    const { desk, left, wide, line_y, line_h } = this
    const over = S.pos > S.count, part = over ? 1 : (S.pos - 1) / S.count
    const where = over ? "" : `${S.pos} of ${S.count}`
    const out_w = S.window ? 30 * u : 0
    const beside = where && !desk ? measure(where, 12 * u, wide, { cut: true, weight: "medium" }).w + 12 * u : 0
    this.patch(["bar", S.pos, S.count, S.window, S.pressed === "window"], left, line_y, wide, line_h)
    if (out_w) this.tap("window", left + wide - out_w - 8 * u, line_y - 8 * u, out_w + 24 * u, line_h + 8 * u)
    this.paint(() => {
      if (!this.patching) return
      const long = wide - beside - out_w, thick = (desk ? 2.5 : 4) * u
      const y = desk ? line_y + 5 * u : line_y + line_h / 2 - 2 * u
      box(left, y, long, thick, thick / 2, "line")
      if (part) box(left, y, Math.max(4 * u, long * part), thick, thick / 2, "blue")
      const look = { weight: "medium", tint: "dim", at: 1 }
      if (beside) label(where, left + long, line_y, beside, line_h, 12 * u, look)
      const tint = S.pressed === "window" ? "blue" : "dim"
      if (out_w) symbol(OUT, left + wide - 11 * u, line_y + line_h / 2 - 0.5 * u, 17 * u, tint, "medium")
    })
  }

  // On a computer that's beside the buttons.
  where() {
    if (S.pos > S.count) return
    const { left, mid } = this, where = `${S.pos} of ${S.count}`
    this.patch(["where", where], left, mid - 12 * u, 110 * u, 24 * u, "one")
    this.paint(() => {
      if (this.patching) label(where, left + 6 * u, mid - 12 * u, 104 * u, 24 * u, 14 * u, { tint: "dim" })
    })
  }

  // All of it -------------------------------------------------------------------------

  draw() {
    const { desk, card, field, field_h, rows, words } = this, { talk } = S
    if (S.url) this.url()
    else if (talk) this.talk()
    else if (desk) this.player_at_desk()
    else if (!S.agents) this.player()
    if (S.picking && S.compose) this.button("write", this.middle, 46 * u, "keyboard", { fill: "card" })

    if (field && !S.agents) this.type()
    else if (talk && words) this.say()

    if (card) this.ask()
    else if (S.note) this.note()
    else if (!talk && !S.agents && S.count > 0) this.progress()
    if (desk && S.count > 0) this.where()

    // What's on a patch needn't be right under it.
    const what = [desk, S.top && 1, S.auto, S.playing, field_h, !!S.note, card, !!S.url, S.agents,
      S.focus || [S.text, S.hint], this.shots.length, S.field, S.compose, S.picking, talk && [talk.state, words]]
    const paint = (patching) => {
      this.patching = patching
      this.paints.forEach((one) => one())
    }
    const shots = this.shots.filter((s) => s.file), files = shots.map((s) => s.file)
    const over = shots.map((s) => ({
      x: s.x, y: s.y - 4 * u, w: (SHOT + 4) * u, h: (SHOT + 4) * u, set: "photo", over: 2,
      what: (area) => ["shot", files, s.i, this.field_in(area.x, area.x + area.w, area.y + area.h)],
      paint: () => {
        paint(true)
        shots.forEach((one) => this.draw_picture(one)) // its cells can have a part of the next one
      },
    }))
    const row = S.rows - rows + 1
    return show(BOTTOM, what, () => paint(false), { row, rows })
      + patch("bottom", [...this.patches, ...over], () => paint(true), row, 0, rows - 1)
  }

  // Where the text is, for a click in it; see face.place.
  place() {
    const { field } = this
    return field && {
      x: beyond * S.cw + this.text_x(), y: this.y0 + this.text_y(), lh: field.lh, first: field.first + 1,
      lines: field.lines.map(({ from, to, x }) => ({ from, to, x })),
    }
  }
}

const OUT = "macwindow.on.rectangle"

function draw_bottom() {
  const list_only = S.agents && !(S.picking && S.compose)
  if (list_only && !S.talk && !S.note && !S.card && !S.url) { // the list has all of it
    return { out: clear(BOTTOM, BOTTOM, []) + clear(PATCHES.bottom, PATCHES.bottom + 99, []), rows: 0 }
  }
  const bottom = new Bottom()
  return { out: bottom.draw(), rows: bottom.rows, place: bottom.place() }
}
