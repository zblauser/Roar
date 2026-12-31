"use strict"
// What everything else here uses, and what this page knows. ------------------------------

if (!isSecureContext) { // no microphone then, so back to where there is one
  location.hostname = "localhost"
  throw new Error("moving")
}
const $ = id => document.getElementById(id)
const main = $("text").parentNode
const PLAY = '<svg viewBox="0 0 24 24">'
  + '<path d="M7 5v14a1 1 0 0 0 1.53.85l11-7a1 1 0 0 0 0-1.7l-11-7A1 1 0 0 0 7 5z"/></svg>'
const PAUSE = '<svg viewBox="0 0 24 24"><rect x="6" y="4.5" width="4.2" height="15" rx="1.2"/>'
  + '<rect x="13.8" y="4.5" width="4.2" height="15" rx="1.2"/></svg>'
const first = /*first*/null // what it would ask for first, and the name this page has there
const me = first ? first.p : Array.from(
  crypto.getRandomValues(new Uint8Array(8)), b => b.toString(16).padStart(2, "0")
).join("")
const params = new URLSearchParams(location.search), on = params.get("on") || ""
const desk = matchMedia("(hover: hover) and (pointer: fine)").matches // a mouse and keys rather than thumbs
const pocket = navigator.maxTouchPoints > 1 // a phone, which puts pages to sleep
const kept = { // what this device remembers
  get(name) { try { return JSON.parse(localStorage.getItem(name)) } catch { return null } },
  set(name, value) { try { localStorage.setItem(name, JSON.stringify(value)) } catch {} },
}

let server = {}      // what server.lua said last
let edition = 0      // which version of the page this is
let texts = []       // the sections of the reading
let ids = []         // the message each of them is from, as the conversation names it
let cuts = []        // how many pieces each comes in: a voice that takes its time makes one after the other
let now = null       // the section to be heard: { reading, pos }
let loaded = null    // the one the player has
let loading = false  // it's being fetched
let turn = 0         // counts the starts, so that only the latest goes through
let sure = 0         // news older than this is from before something we did
let telling = 0      // how many things we did it hasn't answered yet
let reachable = true
let unlocked = false // browsers let a page make sound once it has been tapped
let asking = false   // it was refused, and waits for that tap
let stopped = false  // no sound until something is played again: a call or some music has it now
let touched = 0      // when the text was last scrolled by hand
let message = null   // { text, bad } to show for a while
let said = []        // what you sent, until a reading has it: { text, after = the section it came after }
