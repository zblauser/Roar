// The lock screen, and the buttons on headphones ----------------------------------------
//
// To the phone the whole reading is one track, like a song, with the icon you picked for Rex
// as its cover and the pane's name for its title.

const deck = navigator.mediaSession
if (deck) {
  const does = {
    play: () => press("play"),
    pause: () => { press("pause"); stopped = true; halt() }, // no silence either, so that it shows as paused
    nexttrack: () => press("next"),
    previoustrack: () => press("prev"),
    seekto: ({ seekTime }) => {
      let pos = 1
      while (pos < texts.length && seekTime >= long(pos)) seekTime -= long(pos++)
      if (texts.length) go(pos, seekTime)
    },
  }
  for (const what in does) try { deck.setActionHandler(what, does[what]) } catch {}
}

// How long section `pos` is, in seconds; by its letters while it isn't here yet.
let pace = 15 // letters a second
const long = pos => lengths[pos] || texts[pos - 1].length / pace

let cover = null
async function makeCover() { // once there's something to hear
  if (cover != null) return
  cover = ""
  let icon = ""
  try { icon = await fetch("icon").then(r => r.ok ? r.text() : "") } catch {}
  cover = icon || await drawCover()
  draw()
}

async function drawCover() { // our own, when there's no Rex on the computer to take it from
  const c = document.createElement("canvas"), g = c.getContext("2d"), logo = new Image()
  c.width = c.height = 512
  g.fillStyle = getComputedStyle(document.documentElement).getPropertyValue("--back")
  g.fillRect(0, 0, 512, 512)
  logo.src = "roar.svg"
  try {
    await logo.decode()
    g.drawImage(logo, 76, 76, 360, 360)
  } catch {}
  return c.toDataURL("image/png")
}

let titled = "", tracked = ""
function drawTrack() {
  if (!deck || !window.MediaMetadata) return
  const playing = reads(), title = (server.from && server.from.title) || server.pane || "Rex"
  deck.playbackState = playing ? "playing" : texts.length ? "paused" : "none"
  const named = title + (cover ? " " : "") // first without its picture, which takes a moment
  if (named !== titled) {
    titled = named
    deck.metadata = new MediaMetadata({
      title, artist: "Roar",
      artwork: cover ? [{ src: cover, sizes: "512x512", type: cover.slice(5, cover.indexOf(";")) }] : [],
    })
  }
  const pos = place(), here = lengths.filter(Boolean).length
  const state = [server.reading, texts.length, pos, playing, speed, here, loaded === now].join()
  if (state === tracked || !texts.length || !deck.setPositionState) return
  tracked = state
  let letters = 0, seconds = 0, before = 0, all = 0
  lengths.forEach((s, i) => { if (s && texts[i - 1]) { seconds += s; letters += texts[i - 1].length } })
  if (seconds) pace = letters / seconds
  for (let i = 1; i <= texts.length; i++) {
    if (i < pos) before += long(i)
    all += long(i)
  }
  const over = !now && server.pos > texts.length
  const within = loaded && loaded === now ? where().at : left.pos === pos ? left.at : 0
  const position = over ? all : Math.min(all, before + within)
  try { deck.setPositionState({ duration: all, position, playbackRate: playing ? speed : 0.0001 }) } catch {}
}

// Each time the silence starts over, an iPhone takes that for the place in the reading.
audio.onseeked = () => { if (silent()) { tracked = ""; drawTrack() } }
