// Sound -------------------------------------------------------------------------

const audio = new Audio()
audio.preload = "auto"
// An iPhone has a mode for playing, which its silent switch leaves alone, and one for
// talking. Left to itself it may stay in the second.
const mode = type => { try { if (navigator.audioSession) navigator.audioSession.type = type } catch {} }
mode("playback")

const SPEEDS = [1, 1.25, 1.5, 2]
let speed = SPEEDS.includes(kept.get("speed")) ? kept.get("speed") : 1
audio.defaultPlaybackRate = audio.playbackRate = speed

// Silence, as a file: something to play while there's nothing to say. It unlocks
// the player during a tap, and keeps the page awake in the background.
const silence = (() => {
  const rate = 8000, n = rate * 10, view = new DataView(new ArrayBuffer(44 + n * 2))
  const word = (at, s) => [...s].forEach((c, i) => view.setUint8(at + i, c.charCodeAt(0)))
  word(0, "RIFF"); view.setUint32(4, 36 + n * 2, true); word(8, "WAVEfmt "); view.setUint32(16, 16, true)
  view.setUint16(20, 1, true)
  view.setUint16(22, 1, true)
  view.setUint32(24, rate, true)
  view.setUint32(28, rate * 2, true)
  view.setUint16(32, 2, true); view.setUint16(34, 16, true); word(36, "data"); view.setUint32(40, n * 2, true)
  return URL.createObjectURL(new Blob([view], { type: "audio/wav" }))
})()
const silent = () => audio.src === silence
// or between two pieces
const sounding = () => !audio.paused && !audio.ended && !silent() || !!(now && loaded === now && loading)
// Reading, or about to.
const reads = () => sounding() || !!(server.play && server.here && unlocked && !asking)

let halting = false // the pause that's coming is ours, and not something else taking the sound over
function halt() { if (!audio.paused) { halting = true; audio.pause() } }
function hold() { // not a section that's still on its way either
  if (loading && now && loaded === now) { left = { ...now, at: where().at }; loaded = null }
  if (loading) { loading = false; turn++ }
  if (sounding()) halt()
}

// How long a clip plays: a WAV file by its size, an m4a by what its mvhd part says.
function duration(sound) {
  const view = new DataView(sound), last = sound.byteLength - 24
  if (last < 20) return 0
  if (view.getUint32(0) === 0x52494646) return (sound.byteLength - 44) / view.getUint32(28, true)
  for (let i = 4; i < last; i++) {
    if (view.getUint32(i) === 0x6d766864 && view.getUint8(i + 4) === 0) {
      return view.getUint32(i + 20) / view.getUint32(i + 16)
    }
  }
  return 0
}

const clips = new Map() // ["section.piece"] = a promise of its address here, for one reading at a time
let clipped = "", lengths = [], parts = [] // how long the sections are, in seconds, and [section][piece]
let piece = 1 // the one of this section that the player has
const pieces = pos => cuts[pos - 1] || 1
const before = (pos, k) => (parts[pos] || []).slice(1, k).reduce((all, s) => all + (s || 0), 0)
function clear(reading) {
  for (const url of clips.values()) url.then(URL.revokeObjectURL, () => {})
  clips.clear()
  clipped = reading
  lengths = []
  parts = []
}
function clip(reading, pos, k = 1) {
  if (reading !== clipped) clear(reading)
  const which = pos + "." + k
  if (!clips.has(which)) {
    const got = fetch(`clip/${reading}/${which}`).then(async r => {
      if (r.status === 404) throw null // by now it reads something else, and will say so
      if (!r.ok) throw new Error(await r.text())
      const sound = await r.arrayBuffer()
      if (reading !== clipped) throw null
      const all = parts[pos] = parts[pos] || []
      all[k] = duration(sound)
      if (all.filter(Boolean).length === pieces(pos)) lengths[pos] = before(pos, pieces(pos) + 1)
      return URL.createObjectURL(new Blob([sound], { type: r.headers.get("content-type") }))
    })
    got.catch(() => { if (clips.get(which) === got) clips.delete(which) })
    clips.set(which, got)
  }
  return clips.get(which)
}

// Fetch the rest of the reading, one section after the other. In a pocket the phone is
// soon out of reach, and plays what it has by then.
let fetching = 0
async function ahead() {
  const mine = ++fetching, reading = server.reading
  for (let pos = place(); pos <= texts.length; pos++) {
    for (let k = 1; k <= pieces(pos); k++) {
      if (mine !== fetching || reading !== server.reading) return
      try { await clip(reading, pos, k) } catch { return }
      drawTrack()
    }
  }
}

// Play what's in the player. False when the browser wants a tap first.
async function sound() {
  halting = false
  try {
    await audio.play()
    unlocked = true
    asking = false
    makeCover()
    if (audio.paused) return false // Pause was pressed just then, and that counts
    stopped = false
    return true
  } catch (e) {
    if (e.name === "NotAllowedError") asking = true
    else if (e.name !== "AbortError") throw e
    return false
  }
}

let left = {} // where in a section it was paused: { reading, pos, at }
const where = () => loaded && loaded === now
  ? { pos: now.pos, at: before(now.pos, piece) + (loading || silent() ? 0 : audio.currentTime) }
  : { pos: left.pos, at: left.at }
async function start(pos, from) { // `from`: seconds into it; where it was left, unless said
  const mine = ++turn, reading = server.reading
  if (from === undefined && left.reading === reading && left.pos === pos) from = left.at
  left = {}
  now = { reading, pos }
  if (!silent()) halt() // what it had is no longer what's to be heard
  loading = true
  draw()
  const wait = setTimeout(() => { if (mine === turn && loading) lull() }, 300)
  try {
    let k = 1, at = from || 0, url
    for (;; k++) { // the piece that's in
      url = await clip(reading, pos, k)
      if (mine !== turn) return
      const long = (parts[pos] || [])[k]
      if (!(at && long && at >= long && k < pieces(pos))) break
      at -= long
    }
    loading = false
    piece = k
    audio.loop = false
    audio.src = url
    if (at) audio.currentTime = at
    loaded = now
    const ok = await sound()
    if (mine !== turn) return
    tell("at", { reading, pos, on: ok })
    ahead()
  } catch (e) {
    if (mine !== turn) return
    loading = false
    if (e && reachable) say(e.message, true)
    lull()
  } finally { clearTimeout(wait) }
  draw()
}

// The next piece of the same section. It's there already, as a rule; if not, silence keeps the
// page awake until it is.
async function next() {
  const mine = turn, { reading, pos } = now
  const wait = setTimeout(() => {
    if (mine !== turn || !pocket) return
    audio.loop = true
    audio.src = silence
    audio.play().catch(() => {})
  }, 400)
  piece++
  loading = true
  try {
    const url = await clip(reading, pos, piece)
    if (mine !== turn) return
    clearTimeout(wait)
    loading = false
    audio.loop = false
    audio.src = url
    await sound()
  } catch (e) {
    if (mine !== turn) return
    loading = false
    if (e && reachable) say(e.message, true)
    lull()
  } finally { clearTimeout(wait) }
  draw()
}

audio.onended = () => {
  if (!now || loaded !== now) return
  if (piece < pieces(now.pos)) return next()
  const { reading, pos } = now
  tell("ended", { reading, pos })
  if (reading === server.reading && pos < texts.length) start(pos + 1)
  else { now = null; lull(); draw() }
}
// Paused, and not by us: something else took the sound just now, or it's at the end. The event
// that says so is on its way, and until then the server's word isn't to be followed. In case it
// never comes, that's for a moment only.
let running = false
function cut() {
  if (!running || halting) return false
  setTimeout(() => { running = false; follow() }, 500)
  return true
}
audio.onemptied = () => { running = false }
audio.onpause = () => {
  const ours = halting
  halting = false
  running = false
  if (!ours && audio.paused && !audio.ended) { // a call, some music, or the headphones came out
    stopped = true
    if (now && loaded === now && server.play) tell("pause", where())
  }
  draw()
}
audio.onplaying = () => { // also when that's over, and the phone lets it go on
  running = !audio.paused
  if (running) stopped = false
  if (!silent() && typeof Look !== "undefined") Look.hush() // one at a time
  follow()
}

// A phone puts a page to sleep moments after it's closed, unless it's making sound. So
// once it may, the page always does: when there's nothing to say it plays silence, for
// up to two hours. What you play in Rex then comes out right away, with no page to open.
let resting = 0
function lull() {
  if (!pocket || !unlocked || stopped || mic || sounding() || (silent() && !audio.paused)) return
  if (now && loaded === now) left = { ...now, at: where().at }
  audio.src = silence
  loaded = null
  audio.loop = true
  halting = false
  audio.play().catch(() => {})
  clearTimeout(resting)
  resting = setTimeout(() => { if (silent()) { stopped = true; halt() } }, 2 * 3600000)
}
document.addEventListener("visibilitychange", () => {
  if (document.hidden) lull()
  else hurry()
  tell("view", { sound: !unlocked ? "not tapped yet" : sounding() ? "reading" : audio.paused ? "quiet" : "silence on" })
})
