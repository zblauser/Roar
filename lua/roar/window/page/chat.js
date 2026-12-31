// The conversation: how each kind of thing in it looks, and keeping it up to date. ----------------

const sized = n => n >= 1e6 ? (n / 1e6).toFixed(1) + " MB" : n >= 1e3 ? Math.round(n / 1e3) + " KB" : n + " bytes"
const listed_ = a => Array.isArray(a) ? a : [] // Lua has one kind of empty table

const makes = {
  you(item) {
    const e = el("div", "turn")
    const own = [] // what was sent from here is in the message by its path
    const text = item.text.replace(
      /\s*\S*\/page\/uploads\/([\w-]+\.(?:jpg|png|gif))/g, (_, name) => { own.push(name); return "" }
    ).trim()
    const pics = listed_(item.pictures).map(p => thumb("picture/" + p.id, p.w, p.h, true))
    if (!pics.length) for (const name of own) pics.push(thumb("sent/" + name, 0, 0, true))
    if (pics.length) e.append(el("div", "pics big mine", ...pics))
    if (text) {
      const b = el("div", "you", text)
      if (text.length > 700 || text.split("\n").length > 14) {
        { b.classList.add("long"); b.onclick = () => in_place(() => b.classList.toggle("whole")) }
      }
      e.append(b)
    }
    return e
  },
  say(item) {
    const e = el(
      "div", "say" + (item.note ? " note" : "") + (item.bad ? " bad" : ""), ...markdown(item.text.split("\n"))
    )
    listed_(item.refs).forEach((f, i) => {
      for (const c of e.querySelectorAll("code")) {
        if (!f.gone && (c.dataset.to || c.textContent) === f.said) opens(c, `ref/${item.n}/${i + 1}`, f)
      }
    })
    if (item.id) e.append(el("div", "foot",
      button("Listen", LISTEN, () => { unlock(true); halt(); tell("read", { part: item.id }) }),
      button("Copy", COPY, b => copy(item.text, b))))
    e.onclick = event => tapped(item, event)
    return e
  },
  work(item, was) {
    const steps = listed_(item.steps), open = was && was.classList.contains("open")
    const label = el("span"), b = el("button", "", icon(OPEN), label), e = el("div", "work" + (open ? " open" : ""), b)
    e.label = label
    const list = () => el("ol", "steps", ...steps.map((s, i) => {
      const what = s.what ? el("span", "", s.what) : null
      if (what && s.file) opens(what, `step/${item.n}/${i + 1}`, { name: s.file, size: s.size })
      return el("li", s.bad ? "bad" : "", el("b", "", s.name), what && " ", what)
    }))
    if (open) e.append(list())
    b.onclick = () => in_place(() => {
      if (e.classList.toggle("open")) b.after(list())
      else e.querySelector(".steps").remove()
    })
    const pics = listed_(item.pictures), first = pics.slice(-4)
    if (pics.length) {
      const row = el("div", "pics", ...first.map(p => thumb("picture/" + p.id, p.w, p.h)))
      if (pics.length > 4) {
        const more = el("button", "more", "+" + (pics.length - 4))
        more.onclick = () => {
          more.remove()
          row.prepend(...pics.slice(0, -4).map(p => thumb("picture/" + p.id, p.w, p.h)))
        }
        row.prepend(more)
      }
      e.append(row)
    }
    return e
  },
  files(item) {
    const files = listed_(item.files), e = el("div", "given")
    const pics = [], cards = []
    files.forEach((f, i) => {
      const at = `file/${item.n}/${i + 1}`
      if (PICTURE.test(f.name) && !f.gone) return pics.push(thumb(at, 0, 0, true))
      const plays = SOUND.test(f.name)
      const small = el("small", "", f.gone ? "It's gone" : sized(f.size))
      const text = el("span", "", el("b", "", f.name), small)
      const b = el("button", "card", icon(plays || FILM.test(f.name) ? START : FILE), text)
      b.disabled = !!f.gone
      b.onclick = () => open_file(at, f)
      if (plays) b.onclick = () => with_look(() => { // right here, under its name
        const e = el("audio"), card = el("div", "card", b.firstChild, text)
        e.onerror = () => { if (e.from) small.textContent = "This one can't be played here" }
        text.append(e)
        b.replaceWith(card)
        Look.play(e, at, f, t => { small.textContent = t }).then(
          () => { small.textContent = sized(f.size) },
          error => { small.textContent = error.message || "It can't be reached right now"; e.remove() }
        )
      })
      cards.push(b)
    })
    if (pics.length) e.append(el("div", "pics big", ...pics))
    e.append(...cards)
    if (item.text) e.append(el("p", "", inline(item.text)))
    return e
  },
  link(item) {
    const a = el(
      "a", "card", icon(OUT),
      el("span", "", el("b", "", item.text), el("small", "", item.url.replace(/^https?:\/\//, "")))
    )
    a.href = item.url
    a.target = "_blank"
    a.rel = "noreferrer noopener"
    return a
  },
  ask(item) {
    return el("div", "ask" + (item.answered ? " answered" : ""), el("b", "", item.text),
      el("ol", "", ...listed_(item.options).map(o => el("li", "", o[0], o[1] ? el("small", "", o[1]) : null))))
  },
  mark(item) { return el("div", "mark", item.text) },
}

// The end of it is where the page stays, unless you've scrolled away from there.
function at_end() {
  const s = scroller()
  return s.scrollHeight - s.scrollTop - s.clientHeight < 90
}
function in_place(opens) { // what you tapped stays where it is, also when that was at the end
  ends = false
  opens()
  const s = scroller()
  if (s.scrollHeight - s.scrollTop - s.clientHeight < 2) ends = true
  $("end").hidden = ends || !feed.id
}
function to_end(smooth) { scroller().scrollTo({ top: 1e9, behavior: smooth ? "smooth" : "instant" }); ends = true }

const last = () => order.length ? order[order.length - 1] : 0
function takeChat(c) {
  if (!c) {
    if (feed.id) {
      feed = { id: "", v: 0 }
      things.clear()
      order = []
      $("chat").replaceChildren()
      $("older").hidden = true
      drawSent()
    }
    return
  }
  const anew = c.id !== feed.id
  const stay = !anew && ends, box = $("chat")
  // What's in view stays where it is when something comes before it, or grows.
  const s = scroller(), hold = stay || anew ? null : [...box.children].find(e => e.getBoundingClientRect().bottom > 60)
  const was = hold && hold.getBoundingClientRect().top
  if (anew || (c.all && !c.items)) { things.clear(); order = []; box.replaceChildren(); if (anew) seen_ = null }
  const items = listed_(c.items), end = last()
  if (c.all && !anew) { // it began again
    const there = new Set(items.map(i => i.n))
    for (const n of [...order]) if (!there.has(n)) { things.get(n).el.remove(); things.delete(n) }
    order = order.filter(n => there.has(n))
  }
  for (const item of items) {
    const old = things.get(item.n), e = makes[item.kind] && makes[item.kind](item, old && old.el)
    if (!e) continue
    if (old) old.el.replaceWith(e)
    else {
      let at = order.length
      while (at > 0 && order[at - 1] > item.n) at--
      box.insertBefore(e, at < order.length ? things.get(order[at]).el : null)
      order.splice(at, 0, item.n)
    }
    things.set(item.n, { item, el: e })
    if (item.kind === "you" && item.n > end && !anew) { // what you've sent has got there
      const i = said.findIndex(s => like(s.text) === like(item.text) || !s.text)
      said = said.slice(i + 1)
    }
  }
  feed = { id: c.id, v: c.v, earlier: c.earlier }
  if (items.length || anew) { dress(); color_code() }
  drawSent()
  $("older").hidden = !c.earlier
  asking_more = false
  if (anew || stay) to_end()
  else if (hold && hold.isConnected) s.scrollTop += hold.getBoundingClientRect().top - was
  setTimeout(near, 50) // that may not have been much
}

// What depends on its neighbors: the last message of a turn has buttons under it.
function dress() {
  let after = null
  for (let i = order.length - 1; i >= 0; i--) {
    const { item, el: e } = things.get(order[i])
    if (item.kind === "mark") continue
    const foot = e.querySelector(":scope > .foot")
    if (foot) foot.hidden = !!after && after !== "you"
    after = item.kind
  }
}

// The tool calls that are going on.
let worked = null
const busy = () => {
  const one = things.get(last())
  return server.doing === "working" && !!one && one.item.kind === "work"
}
function drawWork() {
  for (const { item, el: e } of things.values()) {
    if (item.kind !== "work" || !e.label) continue
    const steps = listed_(item.steps), now_ = busy() && item.n === last(), step = steps[steps.length - 1] || {}
    const text = now_
      ? step.name + (step.what ? " " + step.what : "")
      : `worked${item.took ? " " + item.took : ""} \u00b7 ${steps.length} step${steps.length === 1 ? "" : "s"}`
    if (e.label.textContent !== text) e.label.textContent = text
    const dots = e.querySelector(".dots")
    if (now_ && !dots) e.label.before(el("span", "dots", el("i"), el("i"), el("i")))
    else if (!now_ && dots) dots.remove()
  }
}

let sent_ = ""
function drawSent() {
  const key = feed.id ? JSON.stringify(said.map(s => [s.text, (s.pictures || []).length])) : ""
  if (key === sent_) return
  sent_ = key
  $("sent").replaceChildren(...(feed.id ? said : []).map(s => {
    const e = el("div", "turn")
    if (s.pictures && s.pictures.length) {
      e.append(
        el(
          "div", "pics big mine",
          ...s.pictures.map(url => { const img = el("img"); img.src = url; return el("button", "", img) })
        )
      )
    }
    if (s.text) e.append(el("div", "you", s.text))
    return e
  }))
}
