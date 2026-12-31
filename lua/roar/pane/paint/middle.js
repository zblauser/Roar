// What's in the middle, which scrolls.

// A thing's name, for what's drawn: it's the same whenever all there is in it is.
const names = new Map()
function name_of(it) {
  const { k, ...all } = it, text = JSON.stringify(all)
  if (!names.has(text)) names.set(text, names.size + 1)
  return names.get(text)
}

// Where each item goes: { y, h } in pixels, and what it takes to draw it.
function lay_out() {
  const width = S.cols * S.cw
  const column = Math.min(width - 2 * 16 * u, 720 * u), left = Math.round((width - column) / 2)
  const size = 16 * u, room = [S.look, column].join()
  let y = 6 * u
  plan = { sections: {}, agents: {}, places: [], left, column }
  items.forEach((it, i) => {
    let h
    it.key = it.key || name_of(it)
    it.i = i
    if (KINDS[it.kind]) {
      const fits = it.big ? room + S.rows : room // it's measured once for each
      if (it.kind === "row" && it.first) { // the columns are as wide as all of its rows need
        const rows = [it]
        while (!rows[rows.length - 1].last) rows.push(items[i + rows.length])
        if (rows.some((one) => one.fits !== fits)) {
          const wide = columns(rows, column)
          for (const one of rows) Object.assign(one, { wide, fits: undefined })
        }
      }
      y = Math.round(y + gap(it, items[i - 1]))
      if (it.fits !== fits) it.high = Math.ceil(KINDS[it.kind].high(it, column))
      it.fits = fits
      h = it.high
      plan.places.push({ y, h })
      y += h
      if (!KINDS[(items[i + 1] || {}).kind]) y += 14 * u
      return
    }
    if (it.kind === "say") {
      h = measure(it.text, size, column).h + 12 * u
      plan.sections[it.to] = { y, h }
    } else if (it.kind === "agent") {
      h = 66 * u
      plan.agents[it.to] = { y, h }
    } else if (it.kind === "pill") {
      h = 34 * u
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
const icons_in = (it, y, area) => it.list.map((icon, i) => ({
  icon, x: plan.left + (i % it.across) * it.each + (it.each - 48 * u) / 2,
  y: y + Math.floor(i / it.across) * 60 * u + 6 * u, w: 48 * u, h: 48 * u,
}))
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
  const paint = (area) => draw_icons(it, y, area)
  const what = (area) => ["icons", icons_in(it, y, area).map((o) => o.icon || initial(it.text))]
  for (const c of all) {
    const last = rows[rows.length - 1]
    if (!EMOJI.test(c.icon)) continue
    if (last && last.y === c.y) last.w = c.x + c.w - last.x // the ones beside each other are one patch
    else rows.push({ ...c, paint, what })
  }
  const own = (c) => ({
    ...c, over: 2, paint: (area) => draw_icons(it, y, area, true),
    what: (area) => ["icon", icons_in(it, y, area).map((o) => [o.icon || initial(it.text), o.icon === it.now])],
  })
  return [...rows, ...all.filter((c) => !c.icon || c.icon === it.now).map(own)]
}

// Only what's in `area`, in the same pixels, has to be drawn.
function draw_item(it, { y, h }, area) {
  const { left, column } = plan
  const size = 16 * u
  if (KINDS[it.kind]) return draw_kind(it, { y, h }, area)
  if (it.kind === "say") {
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
    label(
      it.text, x, y + (it.under ? 11 : 20) * u, w, 24 * u, 16 * u,
      { weight: "semibold", tint: marked ? "lit" : "text" }
    )
    if (it.under) label(it.under, x, y + 34 * u, w, 20 * u, 13 * u, { tint: marked ? "lit_dim" : "dim" })
    if (more) {
      label(
        it.detail, left + column - more, y, more, h, 13 * u,
        { weight: "medium", at: 1, tint: NEWS[it.detail] || (marked ? "lit_dim" : "dim") }
      )
    }
  } else if (it.kind === "pill") {
    const w = measure(it.text, 14 * u, column, { cut: true, weight: "medium" }).w + 48 * u, x = left + (column - w) / 2
    box(x, y, w, h, h / 2, "card")
    symbol(it.to === "earlier" ? "chevron.up" : "chevron.down", x + 20 * u, y + h / 2, 11 * u, "dim", "semibold")
    label(it.text, x + 32 * u, y, w - 40 * u, h, 14 * u, { weight: "medium", tint: "dim" })
    it.w = w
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
  if (KINDS[it.kind]) return colors_of(it, { y, h })
  if (it.kind === "icons") return patches_of_icons(it, y)
  if (EMOJI.test((it.text || "") + (it.under || ""))) return [all]
  if (it.kind === "say") return it.to === S.pos && S.count > 0 ? [{ ...all, set: "two" }] : []
  if (it.kind !== "agent") return []
  // They stay as they are when the words beside them change, and what's lit up is under them.
  const marked = it.to === S.marked, over = marked ? 2 : 1, tint = NEWS[it.detail]
  const w = tint ? measure(it.detail, 13 * u, column, { cut: true, weight: "medium" }).w : 0
  const paint = (area) => between(area.y, area.y + area.h).forEach(([o, p]) => draw_item(o, p, area))
  const words = (area) => between(area.y + 1, area.y + area.h - 1).map(([o, p]) => [
    Math.round(p.y - area.y), o.to === S.marked, area.x + area.w > left + 54 * u && area.x < left + 54 * u && o.text,
  ])
  return [...(marked ? [{ ...all, set: "two" }] : []),
    ...(
      marked || EMOJI.test(it.icon || "") ? [{
        x: left, y: y + 13 * u, w: 46 * u, h: 46 * u, over, paint,
        what: (area) => ["badge", it.icon || initial(it.text), it.edit, words(area)],
      }] : []
    ),
    ...(
      w ? [{
        x: left + column - w - 2 * u, y: y + 20 * u, w: w + 4 * u, h: 26 * u, over, set: marked ? undefined : tint,
        paint, what: (area) => ["detail", it.detail, words(area)],
      }] : []
    )]
}

// The items between two heights, what there is to know about them, and tile n of them all.
function between(y0, y1) {
  const { places } = plan, out = []
  let low = 0, high = places.length // the first that ends below y0
  while (low < high) {
    const mid = low + high >> 1
    if (places[mid].y + places[mid].h >= y0) high = mid
    else low = mid + 1
  }
  for (; low < places.length && places[low].y <= y1; low++) out.push([items[low], places[low]])
  return out
}
const about = (here, y0) => here.map(([it, p]) => [
  it.kind === "icons" ? [it.list, it.across] : it.key, Math.round((p.y - y0) * 8),
  (KINDS[it.kind] || {}).now ? KINDS[it.kind].now(it) : it.kind === "say" && S.playing,
])
function tile(n) {
  const { ch, cols, cw } = S
  const left = Math.max(0, Math.floor((plan.left - 12 * u) / cw))
  const right = Math.min(cols, Math.ceil((plan.left + plan.column + 12 * u) / cw))
  const y0 = n * TILE * ch, whole = Math.min(TILE, plan.height - n * TILE), here = between(y0, y0 + whole * ch)
  const area = { x: left * cw, y: y0, w: (right - left) * cw, h: whole * ch }
  return {
    what: about(here, y0), whole, left, wide: right - left,
    paint: () => only(area, () => here.forEach(([it, p]) => draw_item(it, p, area))),
  }
}

// The next picture that's likely to be wanted, one at a time so that a tap doesn't wait for it:
// what's in view as it is once it plays or no longer does, what's below that, and what the pane
// may look like after the next tap, `soon`, the likeliest first. A device that's far away gets
// them in advance. For any other, and with `file`, also in one of `soon`, they're only drawn.
let view_from = 1, view_rows = 0
let chat_from, chat_of // the same for a conversation, and which one that was
let soon = []
let all_there = false
function ahead(file) {
  if (all_there || !view_rows) return null
  const first = Math.floor((view_from - 1) / TILE)
  const last = Math.floor((view_from + view_rows - 2) / TILE)
  const most = Math.ceil(plan.height / TILE) - 1
  const near = (...list) => {
    for (const n of list) {
      if (n >= 0 && n <= most) { const t = tile(n); send(t.what, t.paint, t.whole, t.left, t.wide, "one") }
    }
  }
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
  if (state.cols !== S.all || look_like(state) !== S.look) return
  const was = [S, items, plan, spots, view_from, view_rows]
  try {
    items = state.items || items
    const side = state.side ? state.side.cols : 0
    S = { ...state, cols: state.cols - side, all: state.cols, items: undefined, look: S.look }
    lay_out()
    spots = []
    draw_parts()
  } finally { [S, items, plan, spots, view_from, view_rows] = was }
}

function middle(row, view) {
  const { ch, cols, cw } = S
  let from = S.top
  if (S.chat && !from) { // at the end, unless it's reading: then with that in view, moved only once it wouldn't be
    const a = S.playing && !S.end && S.lit && plan.places[S.lit[0]]
    const b = a && plan.places[Math.min(S.lit[1], items.length - 1)]
    const high = a && a.y / ch, low = a && (b.y + b.h) / ch, was = S.of === chat_of && chat_from
    from = !a
      ? plan.height - view + 1 : was && high >= was - 1 && low <= was - 1 + view * 0.85 ? was
      : Math.floor(high - view / 5) + 1
  } else if (!from) { // where it reads, or at the end once you've sent something
    from = 1
    const at = S.marked ? plan.agents[S.marked] : S.pos > 1 && plan.sections[S.pos]
    if (S.end) from = plan.height - view + 1
    else if (at && (at.y + at.h) / ch > view * 0.75) from = Math.floor(at.y / ch - view / 5) + 1
  }
  from = Math.max(1, Math.min(from, plan.height - view + 1))
  view_from = from
  view_rows = view
  if (S.chat && !early) { chat_from = from; chat_of = S.of }
  const used = []
  let out = ""
  for (let n = Math.floor((from - 1) / TILE); n * TILE < Math.min(plan.height, from - 1 + view); n++) {
    const t = tile(n)
    const skip = Math.max(0, from - 1 - n * TILE), rows = Math.min(t.whole, from - 1 + view - n * TILE) - skip
    if (rows < 1) continue
    used.push(TILES + n)
    out += show(
      TILES + n, t.what, t.paint,
      { row: row + n * TILE + skip - from + 1, rows, whole: t.whole, skip, left: t.left, wide: t.wide }
    )
  }
  out += clear(TILES, Infinity, used)
  const state = (it) => {
    if (it.kind === "pics") return it.at.map((p) => p.one && there(p.one.file))
    if (KINDS[it.kind]) return lit_up(it)
    return it.kind === "say" ? it.to === S.pos && S.count > 0 : it.to === S.marked
  }
  const in_view = between((from - 1) * ch, (from - 1 + view) * ch).flatMap(([it, p]) => colored(it, p))
  const patches = in_view.map((c) => {
    if (c.paint) return c
    const near = between(c.y - ch, c.y + c.h + ch)
    if (c.set !== "photo" && near.some(([it, p]) => colored(it, p).some((o) => !o.set && !o.paint))) c.set = undefined
    return { ...c, what: [about(near, c.y), near.map(([it]) => state(it))] }
  })
  const paint = (area) => between(area.y, area.y + area.h).forEach(([it, p]) => draw_item(it, p, area))
  out += patch("middle", patches, paint, row - from + 1, from - 1, from + view - 2)
  const tap = (id, x, y, w, h, to) => {
    const a = Math.max(y + (row - from) * ch, (row - 1) * ch)
    const b = Math.min(y + h + (row - from) * ch, (row - 1 + view) * ch)
    if (b - a >= Math.min(ch, h) / 2) spot(id, x, a, w, b - a, to)
  }
  const seen = S.chat ? between((from - 1) * ch, (from - 1 + view) * ch) : []
  for (const [it, p] of seen) {
    const k = KINDS[it.kind]
    if (!k) continue
    if (k.taps) k.taps(it, p, tap)
    if (k.at) {
      for (const [t, x, y] of k.at(it, p)) {
        for (const b of t.boxes) if (b.opens) tap(b.file ? "file" : "link", x + b.x, y + b.y, b.w, b.h, b.opens)
      }
    }
  }
  if (S.playing) { // a tap on something else of the reading goes there
    for (const [it, p] of seen) {
      const n = (S.reads || []).findIndex((r) => r && it.i >= r[0] && it.i <= r[1])
      if (n >= 0) tap("go", 0, p.y, cols * cw, p.h, n + 1)
    }
  }
  items.forEach((it, i) => {
    if (!it.id || KINDS[it.kind]) return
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
