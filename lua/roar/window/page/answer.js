// What you answer ----------------------------------------------------------------------

const box = $("box")
let posting = false // what's in it is on its way

// A half-written answer waits for you, one for each pane.
const drafts = () => kept.get("drafts") || {}
function draft(block, text) {
  const all = drafts()
  if (text.trim()) all[block] = text
  else delete all[block]
  kept.set("drafts", all)
}
// Change what's in the box of a pane, which may not be the one in view any more.
function change(block, f) {
  if (block === server.block) put(f(box.value))
  else draft(block, f(drafts()[block] || ""))
}
function put(text) {
  box.value = text
  box.oninput()
  box.scrollTop = box.scrollHeight
}
function grow() { // as tall as it takes, up to five lines
  box.style.height = "0"
  box.style.height = Math.max(23, Math.min(box.scrollHeight, 115)) + "px"
}
const join = (a, b) => [a.trimEnd(), b].filter(Boolean).join(" ")

function sent(text, pictures, end) { // `end` is how far the conversation went before
  const there = end != null && order.some(
    n => n > end && things.get(n).item.kind === "you" && like(things.get(n).item.text) === like(text)
  )
  const one = { text, pictures, after: texts.length }
  if (!there) said.push(one) // else the log was quicker
  message = null
  ends = true
  draw()
  below = true
  scroller().scrollTo({ top: 1e6, behavior: "smooth" })
  return one
}

// It leaves the box at once, and comes back if it couldn't be typed. Until that's known it's
// remembered, in case this page doesn't live to see it.
async function post() {
  const text = box.value.trim(), some = shots.filter(s => s.name)
  if (!text && !some.length || posting || shots.length > some.length) return
  posting = true
  const block = server.block, id = String(Math.random()).slice(2)
  kept.set("leaving", { id, block, text })
  put("")
  shots = []
  drawShots()
  const one = sent(text, some.map(s => s.url), last())
  const a = await tell("words", { text, files: some.map(s => s.name), block, id })
  posting = false
  settled(id)
  if (!a || a.error) {
    said = said.filter(s => s !== one)
    give_back(block, text)
    if (block === server.block) { shots = [...some, ...shots]; drawShots() }
  }
  draw()
}
const settled = id => { if ((kept.get("leaving") || {}).id === id) kept.set("leaving", null) }
const give_back = (block, text) => change(block, was =>
  was.trim() === text || was.startsWith(text + "\n") ? was : [text, was.trim()].filter(Boolean).join("\n"))

// What an earlier page sent, and didn't hear about.
async function look_back() {
  const one = kept.get("leaving")
  if (!one) return
  const a = await tell("typed", { id: one.id })
  if (!a || a.error) return // the next page asks again
  settled(one.id)
  if (!a.typed && one.text) give_back(one.block, one.text)
}

// Pictures to go with it. They're made smaller here, so a photo doesn't take long on its way.
let shots = [] // { url = to look at, name = what server.lua calls it, once it has it }
$("add").onclick = () => $("file").click()
$("file").onchange = async () => {
  const files = [...$("file").files]
  $("file").value = ""
  for (const file of files) attach(file)
}
async function attach(file) {
  const shot = { url: "" }
  shots.push(shot) // its place, at once
  drawShots()
  try {
    const image = await createImageBitmap(file, { imageOrientation: "from-image" })
    const k = Math.min(1, 1568 / Math.max(image.width, image.height)), c = document.createElement("canvas")
    c.width = Math.round(image.width * k)
    c.height = Math.round(image.height * k)
    const g = c.getContext("2d")
    g.fillStyle = "#fff"
    g.fillRect(0, 0, c.width, c.height)
    g.drawImage(image, 0, 0, c.width, c.height)
    const sharp = /png/.test(file.type) && c.width * c.height < 1.2e6 // a screenshot
    const blob = await new Promise(done => c.toBlob(done, sharp ? "image/png" : "image/jpeg", .85))
    shot.url = c.toDataURL("image/jpeg", .6)
    drawShots()
    if (!shots.includes(shot)) return // taken out meanwhile
    const r = await fetch("upload?" + who(), { method: "POST", body: blob })
    if (!r.ok) throw new Error(await r.text())
    shot.name = (await r.json()).name
  } catch (e) {
    shots = shots.filter(s => s !== shot)
    say("That picture didn't go through", true)
  }
  drawShots()
}
function drawShots() {
  $("with").hidden = !shots.length
  $("with").replaceChildren(...shots.map(s => {
    const b = document.createElement("button"), img = document.createElement("img"), x = document.createElement("i")
    b.setAttribute("aria-label", "Take it out")
    if (s.url) img.src = s.url
    x.textContent = s.name ? "\u2715" : "\u2026"
    b.append(img, x)
    b.onclick = () => { shots = shots.filter(one => one !== s); drawShots() }
    return b
  }))
  draw()
}
box.addEventListener("paste", e => {
  const files = [...(e.clipboardData || {}).files || []].filter(f => /^image/.test(f.type))
  if (files.length) { e.preventDefault(); files.forEach(attach) }
})

box.oninput = () => {
  draft(server.block, box.value)
  grow()
  draw()
}
$("say").onclick = e => { if (e.target === $("say")) box.focus() }
box.onkeydown = e => {
  if (e.key === "Enter" && desk && !e.shiftKey && !e.isComposing) { e.preventDefault(); post() }
}

// A phone's keyboard covers the lower half of the page, and the phone pushes the rest up:
// keep to the part that's left, for as long as it's there.
const view = window.visualViewport, body = document.body
const scroller = () => body.className ? main : document.scrollingElement
let below = false // you've just sent something, and it's to be in view at the end
function fit() {
  if (view.scale > 1.01) return
  const covered = document.activeElement === box && document.documentElement.clientHeight - view.height > 100
  const at = scroller().scrollTop, changes = covered !== !!body.className
  body.className = covered ? "short" : ""
  body.style.height = covered ? view.height + "px" : ""
  body.style.paddingBottom = covered ? 0 : ""
  if (covered) scrollTo(0, 0)
  if (changes) scroller().scrollTop = below ? 1e6 : at
}
if (view) for (const what of ["resize", "scroll"]) view.addEventListener(what, fit)
