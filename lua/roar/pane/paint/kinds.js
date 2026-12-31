// The things in a conversation: see drawn.lua for what they are.

const small = (text, width, more) => measure(text, 14 * u, width, { cut: true, ...more })
// How far a thing is from the one before.
function gap(it, was) {
  if (!was) return 0
  if (was.kind === "pill") return 4 * u
  if (it.m) return (it.kind === "you" || was.kind === "you" ? 18 : 14) * u
  if (it.kind === "row" && was.kind === "row" && !it.first) return 0
  if (it.kind === "li" && was.kind === "li") return 5 * u
  if (it.kind === "step") return (was.kind === "step" ? 3 : 7) * u
  if (it.kind === "head") return 17 * u
  return (it.kind === "foot" ? 5 : it.kind === "you" ? 8 : 10.5) * u
}
const HEAD = [1.28, 1.14, 1, 1]
const indent = (it) => (22 + 22 * it.deep) * u

// What each kind takes: `high` is how high it is, and it may note more about it on the way; `at` is
// where its text goes, and `draw` draws the rest; `colors` says what in it has other colors, `taps`
// what a tap on it does, and `now` what about it can change while it's the same.
const KINDS = {
  you: {
    high(it, column) {
      it.t = rich([[it.text]], column * 0.84 - 30 * u)
      it.cut = it.t.h > 12 * it.t.high && !it.open
      it.w = Math.max(it.t.w + 31 * u, it.cut ? 120 * u : 0)
      return (it.cut ? 10 * it.t.high + 26 * u : it.t.h) + 18 * u
    },
    draw(it, { y, h }) {
      const x = plan.left + plan.column - it.w, r = Math.min(20 * u, h / 2)
      box(x, y, it.w, h, r, "card")
      box(x + it.w - r * 1.5, y + h - r * 1.5, r * 1.5, r * 1.5, 6 * u, "card") // the corner where it comes from
      $.NSGraphicsContext.saveGraphicsState
      if (it.cut) $.NSBezierPath.clipRect($.NSMakeRect(x, y, it.w, 9 * u + 10 * it.t.high))
      write_rich(it.t, x + 15 * u, y + 9 * u)
      $.NSGraphicsContext.restoreGraphicsState
      if (it.cut) label("More", x + 15 * u, y + h - 31 * u, it.w, 22 * u, 14 * u, { tint: "dim", weight: "medium" })
    },
    colors: (it, p) => EMOJI.test(it.text) ? [{ x: plan.left + plan.column - it.w, y: p.y, w: it.w, h: p.h }] : [],
    taps(it, { y, h }, tap) { if (it.cut || it.open) tap("open", plan.left + plan.column - it.w, y, it.w, h, it.to) },
  },
  p: {
    high(it, column) { it.t = rich(it.r, column, { tint: it.tint }); return it.t.h },
    at: (it, { y }) => [[it.t, plan.left, y]],
  },
  head: {
    high(it, column) {
      it.t = rich(it.r, column, { size: Math.round(16 * u * HEAD[it.deep - 1]), weight: "semibold", tint: it.tint })
      return it.t.h
    },
    at: (it, { y }) => [[it.t, plan.left, y]],
  },
  li: {
    high(it, column) { it.t = rich(it.r, column - indent(it), { tint: it.tint }); return it.t.h },
    draw(it, { y }) {
      const x = plan.left + indent(it), mid = y + it.t.high / 2
      if (it.done !== undefined) symbol(
        it.done ? "checkmark.square" : "square", x - 12 * u, mid, 14 * u, "dim", "regular"
      )
      else if (it.sign) label(it.sign, x - 60 * u, y, 53 * u, it.t.high, 16 * u, { at: 1, tint: "dim" })
      else if (it.deep === 1) edge(x - 15 * u, mid - 2.5 * u, 5 * u, 5 * u, 2.5 * u, "dim", 1.2 * u)
      else box(x - 15 * u, mid - 2.5 * u, 5 * u, 5 * u, it.deep ? u : 2.5 * u, "dim")
    },
    at: (it, { y }) => [[it.t, plan.left + indent(it), y]],
  },
  quote: {
    high(it, column) { it.t = rich(it.r, column - 17 * u, { tint: "dim" }); return it.t.h },
    draw(it, { y, h }) { box(plan.left, y, 3 * u, h, 1.5 * u, "press") },
    at: (it, { y }) => [[it.t, plan.left + 17 * u, y]],
  },
  rule: { high: () => 9 * u, draw(it, { y }) { box(plan.left, y + 4 * u, plan.column, Math.max(1, u), 0, "line") } },
  code: {
    high(it, column) {
      it.size = 13 * u
      it.each = Math.round(19.5 * u)
      it.c = code_rows(it.text, it.lang, Math.max(8, Math.floor((column - 28 * u) / advance(it.size))))
      return it.c.rows.length * it.each + 46 * u
    },
    draw(it, { y, h }, area) {
      const { left, column } = plan
      box(left, y, column, h, 14 * u, "card")
      if (it.lang) label(it.lang, left + 14 * u, y + 7 * u, column / 2, 20 * u, 12 * u, { tint: "dim" })
      symbol(
        S.copied === it.to ? "checkmark" : "doc.on.doc", left + column - 20 * u, y + 18 * u, 12.5 * u, "dim", "regular"
      )
      if (it.c.colored && ink === inks.one) return // there's a patch over it
      const top = y + 32 * u
      const first = Math.max(0, Math.floor((area.y - top) / it.each))
      const last = Math.min(it.c.rows.length - 1, Math.floor((area.y + area.h - top) / it.each))
      for (let i = first; i <= last; i++) {
        write_code(it.c.rows[i], left + 14 * u, top + i * it.each, column, it.size, it.each)
      }
    },
    colors(it, { y }) { // some rows at a time, since all of it may be much higher than the pane
      if (!it.c.colored) return []
      const out = []
      for (let i = 0; i < it.c.rows.length; i += 16) {
        out.push(
          { x: plan.left, y: y + 32 * u + i * it.each, w: plan.column, h: Math.min(16, it.c.rows.length - i) * it.each }
        )
      }
      return out
    },
    taps(it, { y }, tap) { tap("copy", plan.left + plan.column - 40 * u, y, 40 * u, 34 * u, it.to) },
    now: (it) => S.copied === it.to,
  },
  row: {
    high(it) {
      it.t = it.cells.map(
        (c, k) => rich(c, it.wide[k] - 24 * u, { size: 15 * u, weight: it.first ? "semibold" : "regular" })
      )
      return Math.max(...it.t.map((t) => t.h)) + 14 * u
    },
    draw(it, { y, h }) {
      const { left, column } = plan, r = 12 * u, thick = Math.max(1, u)
      $.NSGraphicsContext.saveGraphicsState // each row has its part of the border around all of them
      $.NSBezierPath.clipRect($.NSMakeRect(left, y, column, h))
      edge(left, it.first ? y : y - 4 * r, column, h + (it.first ? 0 : 4 * r) + (it.last ? 0 : 4 * r), r, "line", thick)
      if (!it.first) box(left, y, column, thick, 0, "line")
      $.NSGraphicsContext.restoreGraphicsState
    },
    at(it, { y }) {
      let x = plan.left
      return it.t.map((t, k) => {
        x += it.wide[k]
        return [t, x - 12 * u - (it.align[k] === "r" ? t.w : it.wide[k] - 24 * u), y + 7 * u]
      })
    },
    now: (it) => it.wide.map(Math.round).join(),
  },
  foot: {
    high: () => 26 * u,
    draw(it, { y, h }) {
      symbol("speaker.wave.2", plan.left + 10 * u, y + h / 2, 14 * u, "dim", "regular")
      symbol(
        S.copied === String(it.n) ? "checkmark" : "doc.on.doc", plan.left + 46 * u, y + h / 2, 13 * u, "dim", "regular"
      )
    },
    taps(it, { y, h }, tap) {
      tap("hear", plan.left - 8 * u, y, 36 * u, h, it.to)
      tap("copy", plan.left + 28 * u, y, 36 * u, h, String(it.n))
    },
    now: (it) => S.copied === String(it.n),
  },
  work: {
    high(it, column) { it.w = Math.min(column, small(it.text, column).w + (it.busy ? 58 : 44) * u); return 31 * u },
    draw(it, { y, h }) {
      const { left } = plan
      edge(left, y, it.w, h, 14 * u, "line", Math.max(1, u))
      if (it.busy) for (let i = 0; i < 3; i++) box(
        left + (13 + i * 8) * u, y + h / 2 - 2.5 * u, 5 * u, 5 * u, 2.5 * u, "dim"
      )
      else symbol(it.open ? "chevron.down" : "chevron.right", left + 17 * u, y + h / 2, 10 * u, "dim", "semibold")
      label(it.text, left + (it.busy ? 44 : 30) * u, y, it.w - (it.busy ? 57 : 43) * u, h, 14 * u, { tint: "dim" })
    },
    colors: (it, p) => EMOJI.test(it.text) ? [{ x: plan.left, y: p.y, w: it.w, h: p.h }] : [],
    taps(it, { y, h }, tap) { tap("open", plan.left, y, it.w, h, it.to) },
  },
  step: {
    high: () => 21 * u,
    draw(it, { y, h }) {
      const x = plan.left + 22 * u, w = plan.column - 22 * u
      box(plan.left + 7 * u, y - 4 * u, Math.max(1, u), h + (it.last ? 6 : 8) * u, 0, "line")
      const used = label(it.name, x, y, w, h, 14 * u, { weight: "medium", tint: it.bad ? "red" : "text" })
      if (it.what) label(it.what, x + used + 6 * u, y, w - used - 6 * u, h, 14 * u, { tint: it.bad ? "red" : "dim" })
      if (it.to && it.what) {
        box(
          x + used + 6 * u, y + h - 2 * u, Math.min(w - used - 6 * u, small(it.what, w).w), Math.max(1, 0.8 * u), 0,
          "faint"
        )
      }
    },
    colors: (it, p) => it.bad || EMOJI.test(it.name + it.what)
      ? [{ x: plan.left + 22 * u, y: p.y, w: plan.column - 22 * u, h: p.h }] : [],
    taps(it, { y, h }, tap) { if (it.to) tap("file", plan.left + 22 * u, y, plan.column - 22 * u, h, it.to) },
  },
  pics: {
    high(it, column) { // beside each other, as many as there's room for
      const high = it.big ? Math.min(420 * u, S.rows * S.ch * 0.6) : 132 * u, space = 6 * u
      let x = 0, y = 0, tall = 0
      it.at = []
      const place = (w, h, one) => {
        if (x && x + w > column) { x = 0; y += tall + space; tall = 0 }
        it.at.push({ x, y, w, h, ...one })
        x += w + space
        tall = Math.max(tall, h)
      }
      if (it.more) place(64 * u, high, { more: true })
      for (const one of it.list) {
        const ratio = Math.max(0.4, Math.min(4, (one.w || 4) / (one.h || 3)))
        const h = Math.min(high, column / ratio, it.big && one.h ? Math.max(60 * u, one.h * u) : Infinity)
        place(Math.min(column, ratio * h), h, { one })
      }
      const wide = Math.max(...it.at.map((p) => p.x + p.w))
      it.from = it.mine ? column - wide : 0
      return y + tall
    },
    draw(it, { y }) {
      for (const p of it.at) {
        const x = plan.left + it.from + p.x, r = 12 * u
        if (p.more) {
          box(x, y + p.y, p.w, p.h, r, "card")
          label("+" + it.more, x, y + p.y, p.w, p.h, 16 * u, { weight: "semibold", tint: "dim", at: 0.5 })
        } else if (has_colors() && there(p.one.file)) {
          if (!beside(x, y + p.y, p.w, p.h)) draw_photo(p.one.file, x, y + p.y, p.w, p.h, r)
        } else box(x, y + p.y, p.w, p.h, r, "card")
      }
    },
    colors(it, { y }) {
      return it.at.filter((p) => p.one && there(p.one.file)).map(
        (p) => ({ x: plan.left + it.from + p.x, y: y + p.y, w: p.w, h: p.h, set: "photo" })
      )
    },
    taps(it, { y }, tap) {
      for (const p of it.at) {
        tap(
          p.more ? "open" : p.one.path ? "file" : "shot", plan.left + it.from + p.x, y + p.y, p.w, p.h,
          p.more ? it.to : p.one.path || p.one.id
        )
        if (p.one && !there(p.one.file)) wants[p.one.id || p.one.path] = true
      }
    },
  },
  card: {
    high(it, column) {
      it.w = Math.min(
        column,
        62 * u + Math.max(
          measure(it.text, 16 * u, column, { cut: true, weight: "semibold" }).w, small(it.under, column).w
        )
      )
      return 62 * u
    },
    draw(it, { y, h }) {
      const { left } = plan, w = it.w - 62 * u + 2
      box(left, y, it.w, h, 16 * u, "card")
      symbol(it.icon, left + 26 * u, y + h / 2, 21 * u, "blue", "regular")
        || symbol("doc.text", left + 26 * u, y + h / 2, 21 * u, "blue", "regular")
      label(it.text, left + 48 * u, y + 10 * u, w, 22 * u, 16 * u, { weight: "semibold" })
      label(it.under, left + 48 * u, y + 32 * u, w, 19 * u, 14 * u, { tint: "dim" })
    },
    colors: (it, { y, h }) => [
      EMOJI.test(it.text)
        ? { x: plan.left, y, w: it.w, h } : { x: plan.left + 8 * u, y: y + h / 2 - 18 * u, w: 36 * u, h: 36 * u },
    ],
    taps(it, { y, h }, tap) { if (it.id) tap(it.id, plan.left, y, it.w, h, it.to) },
  },
  ask: {
    high(it, column) {
      const w = column - 32 * u, tint = it.answered ? "dim" : "text"
      it.t = rich(it.r, w, { weight: "medium", tint })
      let y = 12 * u + it.t.h + 8 * u
      it.lines = (it.options || []).map(([text, more], i) => {
        const l = {
          y, t: rich([[text]], w - 24 * u, { tint }),
          more: more && rich([[more]], w - 24 * u, { size: 14 * u, tint: "dim" }),
        }
        y += l.t.h + (l.more ? l.more.h : 0) + 6 * u
        return l
      })
      return y + 6 * u
    },
    draw(it, { y, h }) {
      const x = plan.left + 16 * u
      edge(plan.left, y, plan.column, h, 16 * u, "line", Math.max(1, u))
      write_rich(it.t, x, y + 12 * u)
      it.lines.forEach((l, i) => {
        label(i + 1 + ".", x, y + l.y, 20 * u, l.t.high, 16 * u, { tint: "dim" })
        write_rich(l.t, x + 24 * u, y + l.y)
        if (l.more) write_rich(l.more, x + 24 * u, y + l.y + l.t.h)
      })
    },
    colors: (it, p) => it.t.colored || it.lines.some((l) => l.t.colored || l.more && l.more.colored)
      ? [{ x: plan.left, y: p.y, w: plan.column, h: p.h }] : [],
  },
  mark: {
    high: () => 26 * u,
    draw(it, { y, h }) {
      const { left, column } = plan
      const w = Math.min(column * 0.8, measure(it.text, 13 * u, column, { cut: true }).w)
      const side = (column - w) / 2 - 12 * u
      box(left, y + h / 2, side, Math.max(1, u), 0, "line")
      label(it.text, left + (column - w) / 2, y, w + 1, h, 13 * u, { tint: "dim" })
      box(left + column - side, y + h / 2, side, Math.max(1, u), 0, "line")
    },
  },
  asks: {
    high(it, column) {
      const w = column - 28 * u
      let y = 10 * u
      it.t = rich([[it.text]], w, { size: (it.options ? 14 : 16) * u, weight: "semibold", tint: "yellow" })
      y += it.t.h
      if (it.about) {
        it.c = code_rows(it.about, null, Math.max(8, Math.floor(w / advance(13 * u))))
        it.c_y = y + 8 * u
        y = it.c_y + it.c.rows.length * 19 * u
      }
      it.lines = (it.options || []).map(([key, text, more]) => {
        const l = {
          key, y: y + 10 * u, t: rich([[text]], w - 56 * u, { weight: "medium" }),
          more: more && rich([[more]], w - 56 * u, { size: 14 * u, tint: "dim" }),
        }
        l.h = l.t.h + (l.more ? l.more.h : 0) + 18 * u
        y = l.y + l.h - 4 * u
        return l
      })
      return y + 14 * u
    },
    draw(it, { y, h }) {
      const x = plan.left + 14 * u
      box(plan.left, y, plan.column, h, 16 * u, "warm")
      write_rich(it.t, x, y + 10 * u)
      if (it.about) it.c.rows.forEach((r, i) => write_code(r, x, y + it.c_y + i * 19 * u, plan.column, 13 * u, 19 * u))
      for (const l of it.lines) {
        box(x, y + l.y, plan.column - 28 * u, l.h, 14 * u, "back")
        label(l.key, x + 14 * u, y + l.y + 9 * u, 20 * u, l.t.high, 16 * u, { weight: "semibold", tint: "blue" })
        write_rich(l.t, x + 36 * u, y + l.y + 9 * u)
        if (l.more) write_rich(l.more, x + 36 * u, y + l.y + 9 * u + l.t.h)
      }
    },
    colors: (it, p) => [{ x: plan.left, y: p.y, w: plan.column, h: p.h }],
    taps(it, { y }, tap) {
      for (const l of it.lines) tap("answer", plan.left + 14 * u, y + l.y, plan.column - 28 * u, l.h, l.key)
    },
  },
}
// How wide the columns of a table are: what they need, and with room for less the widest give way.
function columns(rows, room) {
  const n = rows[0].cells.length, pad = 24 * u
  let wide = Array.from(
    { length: n },
    (_, k) => Math.max(
      ...rows.map((r) => rich(r.cells[k], 1e5, { size: 15 * u, weight: r.first ? "semibold" : "regular" }).w)
    ) + pad + 2
  )
  const all = wide.reduce((a, b) => a + b, 0)
  if (all <= room) wide = wide.map((w) => w * room / all)
  else {
    let low = 0, high = Math.max(...wide)
    for (let i = 0; i < 24; i++) {
      const cap = (low + high) / 2
      if (wide.reduce((a, b) => a + Math.min(b, cap), 0) > room) high = cap
      else low = cap
    }
    wide = wide.map((w) => Math.max(pad + 16 * u, Math.min(w, low)))
  }
  return wide
}
const lit_up = (it) => S.lit !== undefined && it.i >= S.lit[0] && it.i <= S.lit[1] // it's being read
function draw_kind(it, p, area) {
  const k = KINDS[it.kind], { left, column } = plan
  const paint = () => {
    if (k.draw) k.draw(it, p, area)
    if (k.at) for (const [t, x, y] of k.at(it, p)) write_rich(t, x, y)
  }
  if (!lit_up(it) || ink === inks.one) return paint()
  if (it.kind === "row") glow(left, p.y, column, p.h, 0)
  else glow(left - 8 * u, p.y - 5 * u, column + 16 * u, p.h + 10 * u, 9 * u)
  on_glow(paint)
}
function colors_of(it, p) {
  const k = KINDS[it.kind], { left, column } = plan, inside = k.at ? k.at(it, p).map(([t]) => t) : []
  const own = k.colors ? k.colors(it, p) : inside.some((t) => t.colored) ? [{ x: left, y: p.y, w: column, h: p.h }] : []
  if (!lit_up(it)) return own
  return [{
    x: left - 9 * u, y: p.y - 6 * u, w: column + 18 * u, h: p.h + 12 * u,
    set: own.length || inside.some((t) => t.boxes.length) ? undefined : "two",
  }]
}
