// The top: the name, how it's going, Auto.

function top_rows() { return Math.ceil(50 * u / S.ch) }
function draw_top(rows) {
  const W = S.cols * S.cw, H = rows * S.ch, pad = 16 * u, mid = H / 2 - u
  const face = S.agents ? 0 : 42 * u // the chat's picture, before its name
  if (S.picking) spot("icon", 0, 0, W * 0.6, H)
  if (face) spot("icon", 0, 0, pad + face - 2 * u, H)
  if (!S.side || S.picking) spot("panes", pad + face - 2 * u, 0, W * 0.55 - face, H)
  // the switch at the right, which has other uses in the list
  const auto = S.desk && !S.agents ? 0 : 62 * u, lit = S.agents ? S.edit && !S.picking : S.auto
  let right = W - pad
  if (S.small) { right -= 30 * u; spot("small", right, 0, 30 * u + pad, H) }
  if (auto) spot(S.picking ? "icon" : S.agents ? "edit" : "auto", right - auto - 6 * u, 0, auto + 12 * u, H)
  const how = S.agents ? "" : S.asks ? "Needs you" : S.working ? "Working" : S.fresh ? "New reply" : ""
  const how_w = how ? measure(how, 13 * u, W, { cut: true, weight: "medium" }).w : 0
  const how_x = right - auto - (auto ? 14 * u : 0) - how_w
  if (S.fresh && how === "New reply") spot("fresh", how_x - 8 * u, 0, how_w + 14 * u, H)
  const x = pad + face
  const title = S.picking ? "Icon for " + S.name : S.edit ? "Tap one to change it" : S.agents ? "Agents" : S.name
  const room = (how ? how_x : right - auto) - x - 34 * u
  const what = [title, S.icon, how, S.auto, S.elsewhere, S.agents, S.small, S.edit, S.picking, auto, !!S.side]
  const paint = () => {
    if (face) badge(S.icon, S.name, pad, mid - 16 * u, 32 * u, "press", "text")
    if (face) pencil(pad, mid - 16 * u, 32 * u, 13 * u)
    const w = label(title, x, 0, room, 2 * mid, 18 * u, { weight: "bold" })
    if (!S.side) symbol(S.agents ? "chevron.up" : "chevron.down", x + w + 15 * u, mid + u, 12 * u, "dim", "bold")
    if (S.elsewhere && !S.agents && !S.side) box(x + w + 26 * u, mid - 3 * u, 8 * u, 8 * u, 4 * u, "blue")
    if (how) {
      label(
        how, how_x, 0, how_w + 4, 2 * mid, 13 * u,
        { weight: "medium", tint: S.asks ? "yellow" : how === "New reply" ? "blue" : "dim" }
      )
    }
    if (auto) box(right - auto, mid - 14 * u, auto, 28 * u, 14 * u, lit ? "blue" : "card")
    if (auto) {
      label(
        S.picking ? "Cancel" : S.edit ? "Done" : S.agents ? "Icons" : "Auto", right - auto, mid - 14 * u, auto, 28 * u,
        13 * u, { weight: "semibold", at: 0.5, tint: lit ? "on_blue" : "dim" }
      )
    }
    if (S.small) symbol("chevron.down.2", right + 18 * u, mid, 11 * u, "dim", "semibold")
    ink.line.set
    $.NSBezierPath.fillRect($.NSMakeRect(0, H - Math.max(1, u * 0.7), W, Math.max(1, u * 0.7)))
  }
  const patches = []
  const add = (what, x, y, w, h, set) => patches.push({ what, x, y, w, h, set })
  if (face && EMOJI.test(S.icon || "")) add(["badge", S.icon], pad, mid - 16 * u, 36 * u, 36 * u)
  if (EMOJI.test(title)) add(["title", what], x, 0, room, H)
  else if (S.elsewhere && !S.agents && !S.side) {
    const title_w = Math.min(room, measure(title, 18 * u, room, { weight: "bold", cut: true }).w)
    add(["dot"], x + title_w + 26 * u, mid - 3 * u, 8 * u, 8 * u, "blue")
  }
  if (how && how !== "Working") add(["how", how], how_x, mid - 9 * u, how_w + 4, 18 * u, S.asks ? "yellow" : "blue")
  if (auto && lit) add(["auto", S.picking, S.edit, S.agents], right - auto, mid - 14 * u, auto, 28 * u)
  return show(TOP, what, paint, { row: 1, rows }) + patch("top", patches, paint, 1, 0, rows - 1)
}
