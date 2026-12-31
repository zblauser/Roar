// The place in it ---------------------------------------------------------------------

// Which part of it is being read. The voice gets a message's words without its marks, a paragraph
// at a time, so the two are matched by their letters, or else by their order.
const letters = s => s.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, "")
const leaves = e => [...e.querySelectorAll("p, li, h2, h3, h4, h5, tr, .code")].filter(b => !b.closest(".foot"))
let matched = { key: "" }
function match() { // [section] = its element
  const key = feed.id + server.reading + texts.length + "/" + feed.v
  if (matched.key === key) return matched.at
  const at = [], by = new Map()
  for (const { item, el: e } of things.values()) if (item.kind === "say" && item.id) by.set(item.id, e)
  let whose = null, blocks = [], from = 0
  ids.forEach((id, i) => {
    if (!id || !by.has(id)) return
    if (whose !== id) { whose = id; blocks = leaves(by.get(id)).map(e => [e, letters(e.textContent)]); from = 0 }
    const words = letters(texts[i] || "")
    let k = -1
    for (const n of [24, 10]) {
      const some = words.slice(0, n)
      if (k < 0 && some.length >= Math.min(n, 4)) {
        k = blocks.findIndex(([, text], j) => j >= from && text.includes(some))
      }
    }
    if (k < 0) k = Math.min(from, blocks.length - 1)
    at[i + 1] = blocks[k] ? blocks[k][0] : by.get(id)
    from = Math.max(0, k)
  })
  matched = { key, at }
  return at
}
let seen_ = null // the one that's marked
function drawPlace() {
  const pos = place()
  const shows = feed.id
    && own() && texts.length && (reads() || server.play || left.at > 0 || pos > 1 && pos <= texts.length)
  const e = shows ? match()[pos] || null : null
  if (e === seen_ && (!e || e.classList.contains("lit"))) return
  if (seen_) seen_.classList.remove("lit")
  if (e) {
    e.classList.add("lit")
    if (reads() && Date.now() - touched > 5000) {
      const r = e.getBoundingClientRect()
      if (r.top < 70 || r.bottom > innerHeight - 190) {
        { ends = false; e.scrollIntoView({ block: "center", behavior: "smooth" }) }
      }
    }
  }
  seen_ = e
}

// A tap on what's being read goes there.
function tapped(item, event) {
  if (
    getSelection().toString()
      || event.target.closest("a, button") || !own() || !ids.includes(item.id) || !(reads() || server.play)
  ) {
    return
  }
  const at = match(), leaf = leaves(things.get(item.n).el).filter(e => e.contains(event.target)).pop()
  const to = at.findIndex((e, i) => i > 0 && e === leaf)
  if (to > 0) press(to)
}

let asking_more = false
function older() {
  if (asking_more || !feed.earlier) return
  asking_more = true
  tell("more").then(() => { asking_more = false })
}
$("older").onclick = older
// it's there before you are
const near = () => { if (!ends && order.length && $("older").getBoundingClientRect().bottom > -600) older() }
$("end").onclick = () => to_end(true)
let top_ = 0
for (const target of [window, main]) target.addEventListener("scroll", () => {
  const top = scroller().scrollTop // only going up leaves the end, not a picture that makes it longer
  if (at_end()) ends = true
  else if (top < top_ - 2) ends = false
  top_ = top
  near()
  $("end").hidden = ends || !feed.id && live.text == null
}, { passive: true })
// A picture that has come in makes it longer.
new ResizeObserver(() => { if (ends && feed.id) to_end() }).observe($("chat"))

function drawChat() {
  if (!feed.id) return
  const elsewhere = !!going
  $("chat").hidden = $("sent").hidden = elsewhere
  drawWork()
  drawPlace()
}
