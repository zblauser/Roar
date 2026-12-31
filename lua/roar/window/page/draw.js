// All of it -----------------------------------------------------------------------------

let drawn = "", lit = null, lines = [], label = ""
function drawText() {
  drawChat()
  if (feed.id) drawSent()
  const shown = own() && !going && !feed.id && !as_is() ? texts : []
  const key = JSON.stringify(
    [shown.length && server.reading, shown.length, feed.id ? 0 : said, !!going, shown.length && server.prompt]
  )
  if (key !== drawn) {
    const again = drawn && JSON.parse(drawn)[0] === (shown.length && server.reading)
    drawn = key
    if (!again) lit = null
    const bubble = s => Object.assign(document.createElement("li"), { className: "you", textContent: s.text })
    const old = again ? lines : []
    lines = shown.map((t, i) => {
      if (old[i]) return old[i]
      const li = document.createElement("li")
      li.textContent = t
      li.dataset.to = i + 1
      return li
    })
    const all = [...lines]
    for (const s of feed.id ? [] : [...said].reverse()) all.splice(Math.min(s.after, lines.length), 0, bubble(s))
    $("text").replaceChildren(...all)
    $("you").hidden = !shown.length || !server.prompt
    $("you").textContent = server.prompt || ""
    if (!again) $("you").classList.remove("whole")
  }
  const pos = place(), over = !now && server.pos > texts.length, li = over ? null : lines[pos - 1] || null
  if (li !== lit || (li && !li.className)) {
    if (lit) lit.className = ""
    if (li) li.className = "now"
    if (!lit) below = false
    if (
      li && !lit && pos > 1
    ) scroller().scrollTop += li.getBoundingClientRect().top - $("pane").getBoundingClientRect().bottom - 12
    else if (li && !lit) scroller().scrollTop = 0
    else if (li && Date.now() - touched > 5000) li.scrollIntoView({ block: "center", behavior: "smooth" })
    lit = li
  }
  $("text").className = reads() ? "reads" : ""
  $("dots").hidden = !!going || server.doing !== "working" || busy()
  drawMenu()
  $("none").hidden = live.text != null
    || shown.length > 0 || things.size > 0 || said.length > 0 || !$("asks").hidden || !$("dots").hidden
  $("none").textContent = going
    ? "Getting its last reply" : !server.v ? "" : server.has_pane ? "Play reads the last reply here"
    : "Tap the name above to choose one"
}

function draw() {
  drawSay()
  drawPanes()
  drawText()
  drawTrack()
  const pos = place(), playing = reads(), n = texts.length, usable = n > 0 && (own() || playing)
  const waiting = !playing && !!server.play && server.here // for the tap that lets it make sound
  $("player").className = waiting ? "asks" : ""
  const is = playing ? "Pause" : waiting ? "Tap to listen" : "Play"
  if (is !== label) { // not during a tap on it
    $("play").innerHTML = (playing ? PAUSE : PLAY) + `<b>${label = is}</b>`
    $("play").setAttribute("aria-label", is)
  }
  $("play").disabled = !server.has_pane && !n
  $("prev").disabled = !usable || (pos <= 1 && !server.earlier)
  $("next").disabled = !usable || (pos >= n && !server.later)
  const over = !now && server.pos > n
  $("where").textContent = usable ? `${pos} of ${n}` : ""
  $("bar").firstChild.style.width = usable ? 100 * (over ? 1 : (pos - 1) / n) + "%" : 0
  $("speed").textContent = speed + "×"
  $("auto").hidden = !server.has_pane
  $("auto").setAttribute("aria-checked", !!server.auto)
  $("state").textContent = !reachable
    ? "Reconnecting" : server.asks != null ? "Needs you" : server.there && own() ? "On the computer"
    : server.play && !server.here
      ? (server.beside ? "On another page" : "On another device") : server.doing === "working" ? "Working" : ""
  $("state").className = reachable && server.asks != null ? "asks" : ""
  const other = !own() && server.from.title && (server.play || now)
  const goes = message ? "" : cut_off() ? "rex" : other ? "follow" : server.fresh ? "fresh" : ""
  const note = $("note")
  note.hidden = !message && !goes
  note.textContent = message
    ? message.text : goes === "rex" ? "Rex is asleep. Go back to it: this works best inside Rex" : other
    ? (playing ? "Reading " : "Paused in ") + server.from.title : "New reply"
  note.className = message ? (message.bad ? "bad" : "") : "goes"
  note.dataset.goes = goes
}

if (first) { take(first.news); if (server.v) follow() }
draw()
if (desk) box.focus()
if (wide.matches) look()
tell("hello", { agent: navigator.userAgent, host: location.hostname })
listen()
look_back()
