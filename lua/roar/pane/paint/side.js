// The list of agents, at the side where there's room for it.

// The logo, in the colors of the icon you picked for Rex: roar-NAME.svg where that has its own.
function logo() {
  const pick = $.NSUserDefaults.alloc.initWithSuiteName("com.superlogical.rex").stringForKey("Workspace.appIcon")
  const own = PLACE + "../roar-" + ObjC.unwrap(pick) + ".svg"
  return there(own) ? own : PLACE + "../roar.svg"
}

// S.side = { cols, items = { { text, under, detail, icon }, ... }, at, first = how many are above it }
function draw_side() {
  const side = S.side
  if (!side) return clear(SIDE, SIDE, []) + clear(PATCHES.side, PATCHES.side + 99, [])
  const { cols, rows, ch, cw } = S, was = beyond
  const W = side.cols * cw, H = rows * ch, top = top_rows() * ch, mid = top / 2
  const each = Math.max(3, Math.round(54 * u / ch)) * ch, y0 = top + Math.round(6 * u / ch) * ch
  const here = side.items.slice(side.first || 0, (side.first || 0) + Math.floor((H - y0) / each)).map(
    (it, i) => ({ ...it, y: y0 + i * each, n: i + 1 + (side.first || 0) })
  )
  const row = (it) => {
    const { y } = it, on = it.n === side.at && ink !== inks.one, tint = NEWS[it.detail]
    if (on) glow(8 * u, y + 1 * u, W - 16 * u, each - 2 * u, 12 * u)
    badge(it.icon, it.text, 17 * u, y + (each - 32 * u) / 2, 32 * u, on ? "blue" : "press", on ? "on_blue" : "text")
    const x = 58 * u, right = W - 18 * u, a = it.under ? y + each / 2 - 20 * u : y + each / 2 - 11 * u
    const more = it.detail ? label(
      it.detail, x, a, right - x, 22 * u, 12.5 * u, { weight: "medium", at: 1, tint: tint || (on ? "lit_dim" : "dim") }
    ) + 8 * u : 0
    label(it.text, x, a, right - x - more, 22 * u, 15 * u, { weight: "medium", tint: on ? "lit" : "text" })
    if (it.under) label(it.under, x, a + 21 * u, right - x, 18 * u, 13 * u, { tint: on ? "lit_dim" : "dim" })
  }
  const mark = logo()
  const paint = () => {
    if (ink === inks.full && there(mark) && photo(mark)) {
      photo(mark).drawInRectFromRectOperationFractionRespectFlippedHints(
        $.NSMakeRect(16 * u, mid - 16 * u, 32 * u, 32 * u), $.NSZeroRect, 2, 1, true, $()
      )
    }
    label("Roar", 57 * u, mid - 14 * u, W, 28 * u, 18 * u, { weight: "round" })
    here.forEach(row)
    box(W - Math.max(1, u * 0.7), 0, Math.max(1, u * 0.7), H, 0, "line")
  }
  const patches = [{ what: mark, x: 16 * u, y: mid - 16 * u, w: 32 * u, h: 32 * u }]
  for (const it of here) {
    const on = it.n === side.at, own = EMOJI.test(it.text + (it.under || "") + (it.icon || "")) || NEWS[it.detail]
    if (on || own) patches.push({ what: [it, on], x: 4 * u, y: it.y, w: W - 12 * u, h: each - 1 })
  }
  beyond = 0
  S.cols = side.cols
  try {
    for (const it of here) spot("agent", 0, it.y, W, each, it.n)
    return show(
      SIDE, [mark, here.map((it) => [it.text, it.under, it.detail, it.icon])], paint, { row: 1, rows, wide: side.cols }
    ) + patch("side", patches, paint, 1, 0, rows - 1)
  } finally { beyond = was; S.cols = cols }
}
