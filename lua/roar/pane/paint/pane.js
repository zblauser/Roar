// All of it.

// `state` is what face.lua sends: cols, rows, cw, ch, the size of a cell in pixels; unit, that
// of a point; theme; items, what scrolls, left out when it's as before, and with a number for each
// of those it had, which is where it was in them; anew, when the
// terminal has none of the pictures any more; again, when it has them, but not in their places;
// keep, how many pixels it may have that aren't in view; and what the functions above read from S.
// Of a conversation (chat, of = which one) the answer also has `moved`, by how many rows what's in view
// is further down than it was, and `wants`, the pictures that are to be made for it.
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
  } else if (state.cols !== S.all || state.rows !== S.rows || state.again) {
    out += graphics("a=d,d=a") // they're put in their new places, and not sent again
    shown = {}
  }
  const cols = state.cols - (state.side ? state.side.cols : 0)
  const relay = state.items || look !== S.look || cols !== S.cols || state.rows !== S.rows && S.chat
  // When there's more before it, or other sizes, what was at the top of what you see stays there.
  const top_one = relay && state.top && state.chat && state.of === chat_of && !state.anew
    ? items.findIndex((it, i) => it.k
      && it.k !== "older" && plan.places[i] && plan.places[i].y + plan.places[i].h > (state.top - 1) * S.ch)
    : -1
  const held = top_one >= 0 && { k: items[top_one].k, y: plan.places[top_one].y / S.ch }
  if (state.items) {
    items = state.items.map((it) => typeof it === "number" ? items[it] : it)
    if (Object.keys(sizes).length > 4000) sizes = {}
  }
  S = { ...state, cols, all: state.cols, items: undefined, look }
  beyond = state.cols - cols
  all_there = false
  u = S.unit
  if (relay) lay_out()
  let moved
  if (held) {
    const i = items.findIndex((it) => it.k === held.k)
    moved = i >= 0 ? Math.round(plan.places[i].y / S.ch - held.y) || undefined : undefined
    if (moved) S.top = Math.max(1, S.top + moved)
  }
  spots = []
  wants = {}
  const { a, b, m, c, top, view } = draw_parts()
  const list = Object.keys(wants)
  return {
    out: out + a + m.out + b.out + c + tidy(), spots, field: b.place, from: m.from, height: plan.height, view,
    first: top + 1, moved, wants: list.length ? list : undefined,
  }
}

function draw_parts() {
  const top = top_rows(), a = draw_top(top), b = draw_bottom(), view = Math.max(1, S.rows - top - b.rows)
  return { a, b, m: middle(top + 1, view), c: draw_side(), top, view }
}

function run() {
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
        answer = state.thin
          ? { ahead: thin() } : state.ahead
          ? { ahead: one ? one.one : "", size: one ? one.size : 0, more: one !== null } : draw(state)
      } catch (e) { answer = { error: String(e) + " " + (e.line || "") } }
      answer.n = ++n
      output.writeData($(JSON.stringify(answer) + "\n").dataUsingEncoding(4))
    }
  }
}
