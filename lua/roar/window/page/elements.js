// What it looks like -----------------------------------------------------------------

function say(text, bad, stays) {
  const mine = message = { text, bad }
  if (!stays) setTimeout(() => { if (message === mine) { message = null; draw() } }, 6000)
  draw()
}

for (const what of ["touchmove", "wheel"]) {
  addEventListener(what, () => { touched = Date.now(); below = false }, { passive: true })
}

// The conversation --------------------------------------------------------------------
//
// server.lua follows the agent's log and says what's new in it, one item at a time (see
// agents/chat.lua). Each has its number, and only those that changed are drawn again.

let feed = { id: "", v: 0 } // which one, how far we have it, and whether there's more before it
const things = new Map()    // [number] = { item, el }
let order = []              // the numbers, oldest first
let ends = true             // its end is in view, and stays there

const el = (tag, css, ...kids) => {
  const e = document.createElement(tag)
  if (css) e.className = css
  e.append(...kids.filter(k => k != null))
  return e
}
const icon = path => {
  const s = document.createElementNS("http://www.w3.org/2000/svg", "svg")
  const p = document.createElementNS("http://www.w3.org/2000/svg", "path")
  s.setAttribute("viewBox", "0 0 24 24")
  s.setAttribute("class", "line")
  p.setAttribute("d", path)
  s.append(p)
  return s
}
const button = (label, path, does) => {
  const b = el("button", "", icon(path))
  b.setAttribute("aria-label", label)
  b.title = label
  b.onclick = e => { e.stopPropagation(); does(b) }
  return b
}
const LISTEN = "M4 9.5v5h3.5L12 18.5v-13L7.5 9.5zM15.5 9a4.2 4.2 0 0 1 0 6M18 6.5a8 8 0 0 1 0 11"
const COPY = "M9 9h10v10H9zM5 15V5h10"
const DONE = "M5.5 12.5l4.5 4.5 8.5-9.5"
const OPEN = "M9 5l7 7-7 7"
const FILE = "M7 3.5h7l4 4v13H7zM14 3.5v4h4"
const START = "M8 5.5v13l10.5-6.5z"
const OUT = "M10 6H6v12h12v-4M13 5h6v6M19 5l-8.5 8.5"
const CLOSE = "M6.5 6.5l11 11M17.5 6.5l-11 11"

async function copy(text, b) {
  try { await navigator.clipboard.writeText(text) } catch { return say("It can't be copied here", true) }
  const was = b.firstChild
  b.replaceChildren(icon(DONE))
  setTimeout(() => b.replaceChildren(was), 1200)
}
