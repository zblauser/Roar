// Talk ---------------------------------------------------------------------------------

let mic = null   // the phone's microphone while it's on
let over = null  // the last Talk whose end was seen to

// 16 kHz samples, as whisper wants them, a twelfth of a second at a time.
const worklet = URL.createObjectURL(new Blob([`registerProcessor("mic", class extends AudioWorkletProcessor {
  constructor() {
    super()
    this.step = sampleRate / 16000; this.need = this.step; this.sum = 0; this.out = new Int16Array(1280); this.n = 0
    this.port.onmessage = () => {
      this.port.postMessage(this.out.slice(0, this.n))
      this.n = 0
      this.port.postMessage(null)
    }
  }
  process([[input]]) {
    for (const x of input || []) {
      let left = 1
      while (left > 0) {
        const take = Math.min(left, this.need)
        this.sum += x * take; this.need -= take; left -= take
        if (this.need > 1e-6) continue
        this.out[this.n++] = Math.max(-1, Math.min(1, this.sum / this.step)) * 32767
        this.sum = 0; this.need += this.step
        if (this.n === this.out.length) { this.port.postMessage(this.out.slice()); this.n = 0 }
      }
    }
    return true
  }
})`], { type: "text/javascript" }))

async function startTalk(tapped) {
  message = null
  if (mic) return
  if (server.talk && server.talk.busy) return say("You're talking to another pane already", true)
  if (server.play && server.here) { // it isn't to hear itself
    server.play = false
    hold()
    tell("pause", where())
  }
  if (typeof Look !== "undefined") Look.hush()
  // During the first tap also let the player make sound: the answer may be read by itself.
  const first = tapped && !unlocked && unlock(true)
  if (!first) halt()
  const m = mic = { heap: [], levels: [] }
  draw()
  let spare
  try {
    mode("play-and-record")
    spare = new AudioContext()
    spare.resume()
    if (first) {
      await Promise.race([first, new Promise(done => setTimeout(done, 500))])
      halt()
    }
    m.stream = await navigator.mediaDevices.getUserMedia({
      audio: { channelCount: 1, echoCancellation: true, noiseSuppression: true, autoGainControl: true } })
    // A phone changes its sound around when a microphone comes on, so one made after
    // that is best. The spare one, made during the tap, is for when that may not start.
    const runs = async c => {
      await Promise.race([c.resume(), new Promise(done => setTimeout(done, 700))])
      return c.state === "running"
    }
    m.context = new AudioContext()
    if (!await runs(m.context) && await runs(spare)) [m.context, spare] = [spare, m.context]
    if (m.context.state !== "running") { // it does want a tap
      await hush(m)
      return say("Tap the microphone to talk")
    }
    await m.context.audioWorklet.addModule(worklet)
    m.node = new AudioWorkletNode(m.context, "mic")
    m.node.port.onmessage = e => {
      if (!e.data) return m.rest()
      m.heap.push(e.data)
      let sum = 0
      for (const x of e.data) sum += x * x
      const db = 10 * Math.log10(sum / e.data.length / 1073741824 + 1e-9)
      m.levels.push(Math.max(0, Math.min(1, (db + 58) / 48)) ** 1.6)
      drawWave(m.levels)
      pump(m)
    }
    m.context.createMediaStreamSource(m.stream).connect(m.node).connect(m.context.destination) // it plays nothing
    if (navigator.wakeLock) navigator.wakeLock.request("screen").then(l => { m.lock = l }, () => {})
  } catch (e) {
    await hush(m)
    tell("log", { text: "no microphone: " + e.name + ": " + e.message })
    return useKeyboard(
      e.name === "NotAllowedError" ? "The microphone isn't allowed here" : "The microphone didn't start"
    )
  } finally {
    if (spare) spare.close().catch(() => {})
  }
  const a = await tell("talk")
  if (a && a.id) { m.id = a.id; pump(m) }
  else {
    await hush(m)
    if (a && a.keyboard) useKeyboard(a.error)
  }
  draw()
}

// Send what the microphone heard, in order.
async function pump(m) {
  if (!m.id || m.busy) return
  m.busy = true
  while (m.heap.length && !m.lost) {
    const some = m.heap.splice(0), all = new Int16Array(some.reduce((n, x) => n + x.length, 0))
    let at = 0
    for (const x of some) { all.set(x, at); at += x.length }
    try { await fetch(`mic?${who()}&talk=${m.id}`, { method: "POST", body: all.buffer }) }
    catch {
      m.heap.unshift(all)
      lost()
      await new Promise(done => setTimeout(done, 400))
    }
  }
  m.busy = false
  if (m.empty) m.empty()
}

// Turn the microphone off, once all it heard is sent.
async function hush(m) {
  if (!m || m.off) return
  m.off = true
  const within = (ms, f) => Promise.race([new Promise(f), new Promise(done => setTimeout(done, ms))])
  if (m.node) await within(400, done => { m.rest = done; m.node.port.postMessage(0) })
  if (m.stream) m.stream.getTracks().forEach(t => t.stop())
  if (m.context) m.context.close().catch(() => {})
  if (m.lock) m.lock.release().catch(() => {})
  mode("playback")
  if (m.id && (m.busy || m.heap.length)) { pump(m); await within(4000, done => { m.empty = done }) }
  m.lost = true
  if (mic === m) mic = null
  stopped = false // the microphone took the sound, and gives it back
  lull()
}

// Its own microphone key does as well.
function useKeyboard(why) {
  if (why) say(why + ". Your keyboard's own one works too.")
  box.focus()
}

async function endTalk(how) { // "cancel", "keep" or "send"
  message = null
  const m = mic
  if (how === "cancel" && m) m.heap = []
  const before = box.value
  // Its words are for this box, whatever happens to the page or the pane in view until they're here.
  if (how !== "cancel" && server.talk) kept.set("spoken", { id: server.talk.id, before: how === "send" ? before : "" })
  if (m) m.ending = true
  draw()
  await hush(m)
  spoken = last()
  tell(how, how === "send" ? { before } : {})
}

let spoken = null // how far the conversation went when you said Send
// What became of the words, once a Talk has ended.
function heard() {
  const t = server.talk
  if (!t || t.busy || t.id === over) return
  over = t.id
  const one = kept.get("spoken"), mine = one && one.id === t.id // else another page or the pane has it
  if (mine) kept.set("spoken", null)
  if (t.late && !mine) return
  const here = t.block === server.block
  if (t.state === "done" && t.kept) { if (mine) change(t.block, was => join(was, t.text)) }
  else if (t.state === "done") {
    if (mine) change(t.block, was => was.startsWith(one.before) ? was.slice(one.before.length).trimStart() : was)
    if (!here || t.late) return
    if (t.sent) sent(t.said || t.text, [], spoken)
    else say("Typed into the pane")
  } else if (t.state === "failed" && (here || mine)) {
    if (t.code === "pane" && mine) change(t.block, was => join(was, t.text))
    say({ silence: "Didn't hear anything", words: "Didn't catch that" }[t.code] || t.error || "Talk didn't work", true)
  }
}

// How loud it was, the latest on the right.
function drawWave(levels) {
  const c = $("wave"), g = c.getContext("2d"), w = c.clientWidth, h = c.clientHeight, dots = devicePixelRatio
  if (!w) return
  if (c.width !== Math.round(w * dots)) { c.width = Math.round(w * dots); c.height = Math.round(h * dots) }
  g.setTransform(dots, 0, 0, dots, 0, 0)
  g.clearRect(0, 0, w, h)
  g.fillStyle = getComputedStyle($("send")).backgroundColor
  const n = Math.floor((w - 16) / 5)
  for (let i = 0; i < n; i++) {
    const tall = Math.max(3, (levels[levels.length - n + i] || 0) * (h - 6))
    g.beginPath()
    g.roundRect(8 + i * 5, (h - tall) / 2, 3, tall, 1.5)
    g.fill()
  }
}

$("mic").onclick = () => startTalk(true)
$("cancel").onclick = () => endTalk("cancel")
$("keep").onclick = () => endTalk("keep")
$("send").onclick = () => {
  if (server.auto) unlock(true) // the answer is going to be read
  if ($("words").hidden) post()
  else endTalk("send")
}

function drawSay() {
  const t = server.talk && server.talk.busy && server.talk.block === server.block ? server.talk : {}
  const talking = !!mic || !!t.busy
  if (
    mic && mic.id && server.talk && server.talk.id === mic.id && (server.talk.state === "full" || !server.talk.busy)
  ) {
    hush(mic)
  }
  for (const id of ["words", "cancel", "wave", "clock", "keep"]) $(id).hidden = !talking
  const back = box.hidden && !talking
  for (const id of ["box", "mic", "player", "add"]) $(id).hidden = talking
  if (talking) $("with").hidden = true
  else if (shots.length) $("with").hidden = false
  if (back) { grow(); box.scrollTop = box.scrollHeight }
  const writing = t.state === "writing" || !!(mic && mic.ending)
  const ready = !writing && (t.state === "listening" || t.state === "full")
  $("mic").disabled = !server.has_pane
  $("keep").disabled = !ready
  $("send").hidden = !talking && !box.value.trim() && !shots.length
  $("add").disabled = !server.has_pane
  $("send").disabled = talking ? !ready : posting || !server.has_pane || shots.some(s => !s.name)
  if (!talking) return
  const now = t.text || "", s = t.seconds || 0
  const words = [join(box.value, now), !now && (writing ? "Writing it down" : ready ? "Listening" : "Starting")]
  $("words").replaceChildren(
    words[0] + " ", Object.assign(document.createElement("i"), { textContent: words[1] || "" })
  )
  $("words").scrollTop = $("words").scrollHeight
  $("clock").textContent = t.state === "full" ? "Stopped" : Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0")
  if (writing) drawWave([])
  else if (!mic) drawWave([...(t.meter || "")].map(d => d / 7))
}
