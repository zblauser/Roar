// Pictures and files, by themselves.
const big = $("big")
let closing = null // what to do then
function show(...what) {
  const x = button("Close", CLOSE, close)
  big.replaceChildren(...what, x)
  big.hidden = false
  document.documentElement.style.overflow = "hidden"
}
function show_file(page, then) {
  closing = then
  big.className = "file"
  big.replaceChildren(page)
  big.hidden = false
  if (innerWidth < 1200) document.documentElement.style.overflow = "hidden"
}
function close() {
  const then = closing
  closing = null
  if (then) then()
  big.className = ""
  big.hidden = true
  big.replaceChildren()
  document.documentElement.style.overflow = ""
}
big.onclick = e => {
  if (!closing && e.target === big || !closing && e.target.tagName === "IMG" && view.scale < 1.05) close()
}
function look_at(src) {
  const img = el("img")
  img.src = src
  show(img)
}
const PICTURE = /\.(png|jpe?g|gif|webp|heic)$/i
// Any other file is shown by look.js, which comes when there's something for it to do.
let looking = null
const load_look = () => looking = looking || (async () => {
  const r = await fetch("look"), s = el("script")
  if (!r.ok) throw new Error()
  s.src = URL.createObjectURL(await r.blob())
  await new Promise((done, no) => { s.onload = done; s.onerror = no; document.head.append(s) })
})().catch(e => { looking = null; throw e })
const with_look = f => typeof Look === "undefined"
  ? load_look().then(f, () => say("It can't be reached right now", true)) : f()
const open_file = (at, f) => with_look(() => Look.open(at, f))
const SOUND = /\.(mp3|m4a|aac|wav|aiff?|flac|ogg|oga|opus|caf)$/i, FILM = /\.(mp4|m4v|mov|webm)$/i
function opens(e, at, f) {
  e.classList.add("opens")
  e.setAttribute("role", "button")
  e.onclick = event => { event.stopPropagation(); open_file(at, f) }
}
function written(text, language) { // code in a message, which gets its colors a moment later
  const pre = el("pre", "", text)
  if (language) pre.dataset.lang = language
  return pre
}
function color_code() {
  const some = () => document.querySelectorAll("#chat .code pre[data-lang]")
  if (!some().length && !document.querySelector("#chat .card, #chat .opens")) return
  setTimeout(() => load_look().then(() => {
    for (const pre of some()) { Look.color(pre, pre.dataset.lang); delete pre.dataset.lang }
  }, () => {}), typeof Look === "undefined" ? 500 : 0)
}
function thumb(at, w, h, tall) {
  const img = el("img"), b = el("button", "", img)
  img.loading = "lazy"
  img.decoding = "async"
  img.alt = "Picture"
  if (w && h) { // its place is there before it is
    img.width = w
    img.height = h
    img.style.aspectRatio = w + " / " + h
    if (tall) {
      img.style.height = "auto"
      img.style.width = Math.min(w, Math.round(w * Math.min(1, innerHeight * .6 / h))) + "px"
    }
  }
  img.src = `${at}/small`
  img.onerror = () => b.remove()
  b.onclick = e => { e.stopPropagation(); look_at(`${at}/large`) }
  return b
}
