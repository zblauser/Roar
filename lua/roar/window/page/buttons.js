// The buttons ------------------------------------------------------------------------

// During a tap: let the player make sound from now on. `anew`: not with what it has.
function unlock(anew) {
  if (unlocked && !asking) return
  if (!audio.src || anew) { audio.src = silence; audio.loop = true; loaded = null }
  return sound().then(draw)
}

function press(what) {
  message = null
  if (what === "play") {
    unlock()
    if (server.play && server.here) return
    const again = !!now && now.reading === server.reading
    if (again && loaded === now && now.pos === server.pos) sound()
    tell("play", { again })
  } else if (what === "pause") {
    server.play = false
    hold()
    tell("pause", where())
  } else {
    // Before the first section is the reply before this one, and after the last of that, this.
    const step = what === "prev" && place() <= 1 && server.earlier
      ? -1 : what === "next" && place() >= texts.length && server.later ? 1 : 0
    if (step) {
      unlock(true)
      halt()
      tell("turn", { step })
      return draw()
    }
    const to = Math.max(1, Math.min(texts.length, what === "next" ? place() + 1 : what === "prev" ? place() - 1 : what))
    if (texts.length) go(to)
  }
  draw()
}

function go(to, from = 0) {
  unlock()
  halt()
  tell("go", { to })
  start(to, from)
}
// Keys a phone doesn't have, for a terminal, and answers from its menu.
const KEYS = [
  ["esc", "escape", "Escape"], ["tab", "tab", "Tab"], ["\u2191", "up", "Up"], ["\u2193", "down", "Down"],
  ["\u2190", "left", "Left"], ["\u2192", "right", "Right"], ["\u23ce", "enter", "Return"],
  ["^C", "ctrl+c", "Control C"],
]
for (const [text, key, name] of KEYS) {
  const b = document.createElement("button")
  b.textContent = text
  b.setAttribute("aria-label", name)
  b.onpointerdown = e => e.preventDefault() // the box keeps the keyboard
  b.onclick = () => tell("key", { key, block: server.block, nth: Math.random() })
  $("keys").append(b)
}
let menued = ""
function drawMenu() {
  const m = !going && server.menu || null, asks = !going && server.asks != null
  $("asks").hidden = !asks
  $("keys").hidden = !!going || live.text == null
  if ($("screen").hidden === as_is()) {
    $("screen").hidden = !as_is()
    if (as_is()) to_end()
  }
  if (!asks) { menued = ""; return }
  const key = JSON.stringify([m && m.id, server.asks])
  if (key === menued) return
  menued = key
  const [, about, text, list] = $("asks").children
  about.textContent = m && m.about ? "" : server.asks || ""
  text.hidden = !(m && m.about)
  text.textContent = m && m.about || ""
  list.replaceChildren(...listed_(m && m.options).map(o => {
    const b = el("button", "", o.text, o.more ? el("small", "", o.more) : null)
    b.onclick = () => {
      for (const one of list.querySelectorAll("button")) one.disabled = one !== b
      tell(
        "choose", { key: o.key, of: m.id, block: server.block }
      ).then(a => { if (!a || a.error) { menued = ""; draw() } })
    }
    return el("li", "", b)
  }))
  if (ends) to_end()
}

const place = () => now && now.reading === server.reading
  ? now.pos : Math.max(1, Math.min(server.pos || 1, texts.length))

$("pane").onclick = () => choose(!choosing)
$("shade").onclick = () => choose(false)
$("play").onclick = () => press(reads() ? "pause" : "play")
$("next").onclick = () => press("next")
$("prev").onclick = () => press("prev")
$("text").onclick = e => {
  const li = e.target.closest("li[data-to]")
  if (li && !getSelection().toString()) press(+li.dataset.to)
}
$("you").onclick = () => $("you").classList.toggle("whole")
$("auto").onclick = () => { unlock(true); tell("auto") }
$("speed").onclick = () => {
  speed = SPEEDS[(SPEEDS.indexOf(speed) + 1) % SPEEDS.length]
  audio.defaultPlaybackRate = audio.playbackRate = speed
  kept.set("speed", speed)
  draw()
}
$("note").onclick = () => {
  const goes = $("note").dataset.goes
  if (goes === "rex") { location.href = "rex://"; return }
  if (goes === "fresh") unlock(true)
  if (goes) tell(goes)
  message = null
  draw()
}
addEventListener("keydown", e => {
  if (e.key === "Escape" && !$("big").hidden) return close()
  if (e.key === "Escape") return choosing ? choose(false) : mic ? endTalk("cancel") : box.blur()
  const key = { " ": "play", ArrowRight: "next", ArrowLeft: "prev" }[e.key]
  if (!key || e.metaKey || e.ctrlKey || e.altKey || $("player").hidden || (e.target === box && (box.value || !desk))) {
    return
  }
  e.preventDefault()
  $(key).click()
})
addEventListener("pagehide", () => hush(mic))
addEventListener("pageshow", e => { if (e.persisted) location.reload() }) // back from where it said goodbye
addEventListener("pagehide", () => navigator.sendBeacon("do?" + who(), JSON.stringify({ what: "bye", ...where() })))
