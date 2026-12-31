// To and from server.lua -------------------------------------------------------------

const who = () => new URLSearchParams({
  p: me, on, ready: unlocked && !asking ? 1 : 0, hidden: document.hidden ? 1 : 0,
})

// What was pressed counts, also when the connection is gone for a moment: it's tried
// until it gets through, or something newer takes its place. One at a time, so that Next
// and then Pause don't get there the other way around.
const latest = {}, line = {}
async function tell(what, more) {
  const passing = ["at", "log", "view"].includes(what)
  const kind = ["play", "pause", "go", "turn", "pane", "fresh"].includes(what) ? "reading" : what
  const mine = latest[kind] = (latest[kind] || 0) + 1
  let a = null, late = reachable ? {} : { meanwhile: true }, done
  telling++
  const before = line[kind]
  line[kind] = new Promise(r => { done = r })
  await before
  for (let wait = 300; ; wait = Math.min(wait * 1.6, 3000)) {
    try {
      const r = await fetch("do?" + who(), { method: "POST", body: JSON.stringify({ what, ...more, ...late }) })
      a = r.ok ? await r.json() : { error: await r.text() }
      break
    } catch { lost() }
    if (passing) break
    late = { meanwhile: true }
    await new Promise(done => setTimeout(done, wait))
    if (mine !== latest[kind]) break
  }
  done()
  telling--
  if (a && a.v) sure = Math.max(sure, a.v)
  if (a && a.error && !a.keyboard) say(a.error, true)
  follow()
  return a
}

async function listen() {
  let wait = 300
  for (;;) {
    try {
      const have = { v: server.v || 0, reading: server.reading || "", count: texts.length, screen: live.v }
      Object.assign(have, { chat: feed.id, cv: feed.v }, order.length ? { from: order[0] } : {})
      const r = await fetch(`state?${who()}&${new URLSearchParams(have)}`, { signal: AbortSignal.timeout(30000) })
      if (r.status === 404) return gone()
      const news = await r.json(), back = !reachable
      if (back && now && sounding()) await tell("at", { ...now, on: true, meanwhile: true })
      reachable = true
      wait = 300
      take(news)
      if (back && now) ahead()
      follow()
      if (params.has("talk")) { // Talk was what opened the page
        params.delete("talk")
        history.replaceState(null, "", "?" + params)
        startTalk()
      }
    } catch {
      lost()
      await new Promise(done => { hurry = done; setTimeout(done, wait) })
      wait = Math.min(wait * 1.6, 4000)
    }
  }
}

const own = () => !server.from || server.from.block === server.block // is the reading this pane's?
const like = s => (s || "").replace(/\s+/g, " ").trim().slice(0, 60)

function take(news) {
  const was = server
  // There's a newer version of this page. It's loaded again when that doesn't interrupt anything.
  edition = edition || news.edition
  if (news.edition !== edition && !reads() && !box.value && !shots.length && !(news.talk || {}).busy) {
    return location.reload()
  }
  if (news.texts) {
    texts = Array.isArray(news.texts) ? news.texts : []
    ids = Array.isArray(news.ids) ? news.ids : []
  }
  server = news
  if (Array.isArray(news.cuts) && String(news.cuts) !== String(cuts)) {
    const grown = cuts.every((n, i) => n === news.cuts[i]) // with more at the end what's here still fits
    cuts = news.cuts
    if (!grown) clear(news.reading)
  }
  if (news.reading !== clipped) clear(news.reading)
  if (news.style !== was.style) $("theme").textContent = news.style || ""
  if (news.block !== was.block) {
    said = []
    if (going && going.block === news.block) going = null
    put(drafts()[news.block] || "")
  } else if (!news.chat && news.reading !== was.reading) {
    // The reading has one of them now, and those before it.
    said = said.slice(said.findLastIndex(s => like(s.text) === like(news.prompt)) + 1)
    for (const s of said) s.after = texts.length
  }
  takeChat(news.chat)
  takeScreen(news.screen)
  heard()
}

// A terminal as it looks now, for a pane without a conversation, or a menu that has no numbers.
let live = { v: 0, text: null }
// then it's the text, with the place in it
const listening = () => own() && texts.length > 0 && (reads() || !!server.play)
const as_is = () => live.text != null && !going && !listening()
function takeScreen(s) {
  if (!s) { live = { v: 0, text: null }; return }
  if (s.text == null) return
  const stay = ends || live.text == null
  live = { v: s.v, text: s.text }
  if ($("screen").textContent !== s.text) $("screen").textContent = s.text
  if (stay && !$("screen").hidden) to_end()
}

let hurry = () => {} // try again now
let losing = 0, away_ = 0
function lost() {
  if (!reachable) return
  reachable = false
  away_ = Date.now()
  clearTimeout(losing)
  losing = setTimeout(draw, 1500) // a moment without a connection is nothing to tell
}
// A phone gets here through Rex, which iOS puts to sleep half a minute after you've left it. So
// a page that was moved to Safari is soon cut off, and only one inside Rex isn't.
setInterval(() => { if (!reachable) draw() }, 2000)
const cut_off = () => !reachable && pocket && Date.now() - away_ > 4000

function gone() {
  halt()
  server = {}
  texts = []
  say("This page is out of date. Close it and press Play in Rex again.", true, true)
}

// Do as server.lua says: it knows what was pressed in Rex, here or anywhere.
function follow() {
  if (!telling && reachable && server.v >= sure) {
    if (server.play && server.here) {
      const other = !now || now.reading !== server.reading || now.pos !== server.pos
      const mine = left.reading === server.reading && left.pos === server.pos // or else it was left somewhere else
      if (other || (loaded !== now && !loading)) start(server.pos, mine ? undefined : server.at)
      else if (audio.paused && !asking && loaded === now && !loading && !cut()) sound()
      else if (sounding() && !server.sounding) tell("at", { ...now, on: true })
    } else {
      hold()
      lull()
    }
  }
  draw()
}
