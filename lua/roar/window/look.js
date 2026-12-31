// A file by itself, shown the way its kind is looked at: code as code, music with
// a play button, a table as a table. The page loads this with the first one, and it uses what's there.
"use strict"

const Look = (() => {
  const LANGS = {
    c: "c h cc cpp cxx hpp m mm java kt kts swift go cs js jsx mjs cjs ts tsx dart scala php zig proto glsl metal"
      + " gradle groovy javascript typescript golang",
    rs: "rs rust", json: "json json5 jsonc",
    hash: "py rb sh bash zsh fish pl pm r yml yaml toml ex exs cr nix tcl make makefile mk dockerfile cmake conf env"
      + " gitignore python ruby shell console perl",
    dash: "lua sql hs elm ada", ini: "ini cfg properties plist.ini", css: "css scss less",
    tags: "html htm xml svg vue svelte plist xhtml", diff: "diff patch",
  }
  const lang = {}
  for (const [family, names] of Object.entries(LANGS)) for (const n of names.split(" ")) lang[n] = family
  const WORDS = new Set((
    "abstract alias and as async await begin bool boolean break case catch chan char class const continue "
    + "debugger def default defer del delete do done double elif else elseif elsif end ensure enum esac "
    + "except export extends extern false False fi final finally float fn for foreach from func function "
    + "global go goto guard if impl implements import in include inline instanceof int interface internal is "
    + "lambda let local long loop match mod module mut namespace new nil none None nonlocal not null nullptr "
    + "of operator or override package pass private protected protocol pub public raise range readonly redo "
    + "ref repeat require rescue return self Self short signed sizeof static string struct super switch "
    + "template then this throw throws trait true True try type typedef typeof undefined union unless unsafe "
    + "unsigned until use using val var virtual void volatile when where while with yield select insert "
    + "update create table drop alter values into set join left right inner outer on group order by having "
    + "limit distinct primary key"
  ).split(" "))
  const NUMBER = /\b(?:0[xX][\da-fA-F_]+|\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?)\w*/
  const QUOTED = /"(?:\\.|[^"\\\n])*"?|(?<![\w)\]])'(?:\\.|[^'\\\n])*'?/
  // 'a is no text in Rust, and a key none in JSON
  const STRINGS = { rs: /b?"(?:\\[\s\S]|[^"\\])*"?|b?'(?:[^'\\\n]|\\[^\n]+?)'/, json: /"(?:\\.|[^"\\\n])*"(?!\s*:)/ }
  const COMMENT = {
    c: /\/\/[^\n]*|\/\*[\s\S]*?(?:\*\/|(?![\s\S]))/, hash: /(?<![^\s;(])#[^\n]*/,
    dash: /--\[(?<c>=*)\[[\s\S]*?(?:\]\k<c>\]|(?![\s\S]))|--[^\n]*|\/\*[\s\S]*?(?:\*\/|(?![\s\S]))/,
    ini: /(?<![^\s])[;#][^\n]*/, css: /\/\*[\s\S]*?(?:\*\/|(?![\s\S]))/, tags: /<!--[\s\S]*?(?:-->|(?![\s\S]))/,
  }
  const TEXT = {
    c: /`(?:\\.|[^`\\])*`?/, hash: /"""[\s\S]*?(?:"""|(?![\s\S]))|'''[\s\S]*?(?:'''|(?![\s\S]))/,
    dash: /\[(?<t>=*)\[[\s\S]*?(?:\]\k<t>\]|(?![\s\S]))/,
  }
  COMMENT.rs = COMMENT.json = COMMENT.c
  const NAMES = {
    json: /"(?:\\.|[^"\\\n])*"(?=\s*:)/, css: /[\w-]+(?=\s*:[^:])|[.#@][\w-]+/, tags: /<\/?[\w:-]+|\/?>|[\w:@-]+(?==)/,
    ini: /^[^\n=\[\]]+(?==)|^\[[^\n]*\]/, hash: /^[ \t-]*[\w.-]+(?=:(?:\s|$))/,
  }
  const rules = {}
  function rule(family) { // one expression: comment, text, name, number, word
    if (rules[family]) return rules[family]
    const part = (name, ...some) => {
      const s = some.filter(Boolean).map(r => r.source).join("|")
      return s ? `(?<${name}>${s})` : `(?<${name}>(?!))`
    }
    return rules[family] = new RegExp(
      [
        part("note", COMMENT[family]), part("text", TEXT[family], STRINGS[family] || QUOTED),
        part("name", NAMES[family]), part("num", NUMBER), "(?<word>[A-Za-z_$][\\w$]*)(?<call>\\s*\\()?",
      ].join("|"),
      "gm"
    )
  }
  const safe = s => s.replace(/[&<>]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;" })[c])
  // Its lines as HTML, with everything that's in it made harmless.
  function lines(text, name) {
    const family = lang[(name || "").toLowerCase()]
    if (!family || text.length > 300000) return safe(text).split("\n")
    if (family === "diff") {
      const marks = { "+": "plus", "-": "minus", "@": "name" }
      return text.split("\n").map(l => /^(\+|-|@@)/.test(l) ? `<i class="${marks[l[0]]}">${safe(l)}</i>` : safe(l))
    }
    let out = "", at = 0
    const put = (css, s) => { out += s.split("\n").map(l => l ? `<i class="${css}">${safe(l)}</i>` : "").join("\n") }
    for (const m of text.matchAll(rule(family))) {
      const g = m.groups
      const css = ["note", "text", "name", "num"].find(k => g[k] != null)
        || (WORDS.has(g.word) ? "word" : g.call ? "call" : null)
      if (!css) continue
      const s = g.word != null ? g.word : m[0]
      out += safe(text.slice(at, m.index))
      put(css, s)
      at = m.index + s.length
    }
    return (out + safe(text.slice(at))).split("\n")
  }
  const color = (pre, name) => {
    if (lang[(name || "").toLowerCase()]) pre.innerHTML = lines(pre.textContent, name).join("\n")
  }

  const ending = name => ((/\.([\w]+)$/.exec(name) || [])[1] || name).toLowerCase()
  const KINDS = [
    ["picture", "Picture", "png jpg jpeg gif webp heic"], ["drawing", "Drawing", "svg"],
    ["sound", "Sound", "mp3 m4a aac wav aif aiff flac ogg oga opus caf"],
    ["film", "Video", "mp4 m4v mov webm"], ["pdf", "PDF", "pdf"], ["doc", "Document", "doc docx rtf odt"],
    ["page", "Page", "html htm"],
    ["words", "Text", "md markdown mdx"], ["table", "Table", "csv tsv"],
  ]
  const TYPES = {
    mp3: "audio/mpeg", m4a: "audio/mp4", aac: "audio/aac", wav: "audio/wav", aif: "audio/aiff", aiff: "audio/aiff",
    flac: "audio/flac", ogg: "audio/ogg", oga: "audio/ogg", opus: "audio/ogg", caf: "audio/x-caf",
    mp4: "video/mp4", m4v: "video/mp4", mov: "video/quicktime", webm: "video/webm", pdf: "application/pdf",
    png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", gif: "image/gif", webp: "image/webp", svg: "image/svg+xml",
    html: "text/html", csv: "text/csv", md: "text/markdown", txt: "text/plain",
  }
  function kind(name) {
    const e = ending(name), k = KINDS.find(k => k[2].split(" ").includes(e))
    if (k) return { is: k[0], says: k[1], ending: e }
    return { is: "code", says: lang[e] && e !== name.toLowerCase() ? e.toUpperCase() : "Text", ending: e }
  }

  // All of it, and how far that is.
  async function bytes(at, size, tells) {
    const r = await fetch(at + "/raw")
    if (!r.ok) throw new Error(await r.text())
    const some = [], from = r.body.getReader()
    for (let n = 0; ;) {
      const { done, value } = await from.read()
      if (done) break
      some.push(value)
      n += value.length
      if (tells && size) tells(Math.min(99, Math.round(100 * n / size)) + "%")
    }
    return some
  }

  function table(text, ending) {
    const first = text.slice(0, 4000).split("\n", 1)[0].replace(/"[^"]*"/g, ""), many = c => first.split(c).length
    const by = ending === "tsv" ? "\t" : [",", ";", "\t"].sort((a, b) => many(b) - many(a))[0], rows = []
    let row = [], cell = "", quoted = false
    const end = () => { row.push(cell); cell = ""; if (row.length > 1 || row[0]) rows.push(row); row = [] }
    for (let i = 0; i < text.length; i++) {
      const c = text[i]
      if (quoted) { if (c !== '"') cell += c; else if (text[i + 1] === '"') { cell += c; i++ } else quoted = false }
      else if (c === '"' && !cell) quoted = true
      else if (c === by) { row.push(cell); cell = "" }
      else if (c === "\n") end()
      else if (c !== "\r") cell += c
    }
    if (cell || row.length) end()
    // A column of numbers stands to the right, with its name.
    const wide = rows.slice(0, 200).reduce((n, r) => Math.max(n, r.length), 0), some = rows.slice(1, 60)
    const right = Array.from(
      { length: wide },
      (_, k) => {
        const v = some.map(r => r[k]).filter(Boolean)
        return v.length > 0 && v.every(x => /^\s*[-+$\u20ac\u00a3]*\d[\d.,\s]*%?\s*$/.test(x))
      }
    )
    const line = (r, tag) => el("tr", "", ...right.map((n, k) => el(tag, n ? "n" : "", r[k] || "")))
    const body = el("tbody"), more = el("button", "more")
    let at = 1
    more.onclick = () => { // a part at a time, so a long one opens at once
      body.append(...rows.slice(at, at += 500).map(r => line(r, "td")))
      more.hidden = at >= rows.length
      more.textContent = `${(rows.length - at).toLocaleString()} more rows`
    }
    more.onclick()
    const box = el("div", "grid", el("table", "", el("thead", "", line(rows[0] || [], "th")), body), more)
    box.rows = Math.max(0, rows.length - 1)
    return box
  }
  function code(text, ending) {
    const e = el("div", "lines"), all = lines(text.replace(/\n$/, ""), ending)
    e.style.setProperty("--wide", String(all.length).length + "ch")
    for (let i = 0; i < all.length; i += 200) { // a part at a time, so a long one scrolls
      const part = el("pre"), some = all.slice(i, i + 200)
      part.style.containIntrinsicSize = "auto " + some.length * 20 + "px"
      part.innerHTML = some.map((l, n) => `<b data-n="${i + n + 1}">${l || " "}</b>`).join("")
      e.append(part)
    }
    return e
  }
  // A page of its own, which can neither reach this one nor the network.
  let address = null
  const forget = () => { if (address) URL.revokeObjectURL(address); address = null }
  // A page of somebody's own gets no further than its frame: it can run what's in it, and reach nothing.
  const ALONE = '<!doctype html><meta http-equiv="Content-Security-Policy" content="default-src \'none\'; '
    + "script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; "
    + "media-src data: blob:; connect-src 'none'; form-action 'none'; base-uri 'none'\">"
    + '<meta name="viewport" content="width=device-width, initial-scale=1">'
    + "<style>html{background:#fff;color:#111;font:16px/1.5 -apple-system,system-ui,sans-serif}</style>"
  function framed(text) {
    forget()
    const f = el("iframe")
    f.setAttribute("sandbox", "allow-scripts")
    f.referrerPolicy = "no-referrer"
    address = URL.createObjectURL(new Blob([ALONE, text], { type: "text/html;charset=utf-8" }))
    f.src = address
    return f
  }

  // Sound and video. The tap that asks for it may also start it, though it's here only later.
  let tune = null
  function quiet() { if (tune) { tune.pause(); if (tune.from) URL.revokeObjectURL(tune.from) } tune = null }
  async function play(e, at, f, tells) {
    if (tune !== e) quiet()
    tune = e
    e.controls = true
    e.playsInline = true
    e.onplay = () => { if (e.from) { if (server.play && server.here) press("pause"); halt() } }
    e.src = silence
    e.play().catch(() => {})
    const some = await bytes(at, f.size, tells)
    if (tune !== e) return
    e.from = URL.createObjectURL(new Blob(some, { type: TYPES[ending(f.name)] }))
    e.src = e.from
    await e.play().catch(() => {}) // then the button does
  }

  let turn = 0, whole = null
  async function save(at, f) {
    try {
      whole = whole || await bytes(at, f.size, t => say("Saving, " + t, false, true))
    } catch (e) { return say(e.message || "It can't be reached right now", true) }
    const file = new File(whole, f.name, { type: TYPES[ending(f.name)] || "application/octet-stream" })
    if (pocket && navigator.canShare && navigator.canShare({ files: [file] })) {
      say("")
      try { await navigator.share({ files: [file] }) } catch (e) {
        if (e.name === "NotAllowedError") say("It's here. Tap Save once more", false, true)
      }
      return
    }
    const a = el("a"), to = URL.createObjectURL(file)
    a.href = to
    a.download = f.name
    a.click()
    setTimeout(() => URL.revokeObjectURL(to), 60000)
    say("Saved " + f.name)
  }

  const SAVE = "M12 4v11M7 10.5l5 5 5-5M5 19.5h14", SOURCE = "M8.5 7l-5 5 5 5M15.5 7l5 5-5 5"
  function open(at, f) {
    close()
    const mine = ++turn
    const k = kind(f.name)
    const body = el("div", "body is-" + k.is, el("p", "wait", "\u2026"))
    const size = el("small", "", `${k.says} \u00b7 ${sized(f.size)}`)
    const line = (/(?::|#L)(\d+)[\d:,L-]*$/.exec(f.said || "") || [])[1] // "parse.lua:6" goes there
    let text = null, source = false
    whole = null
    const other = button(
      "Source", SOURCE, () => { source = !source; other.setAttribute("aria-pressed", source); draw() }
    )
    const copies = button("Copy", COPY, b => copy(text, b))
    other.hidden = copies.hidden = true
    const page = el(
      "article",
      "file",
      el(
        "header", "", el("span", "", el("b", "", f.name), size), other, copies,
        button("Save", SAVE, () => save(at, f)), button("Close", CLOSE, close)
      ),
      body
    )
    show_file(page, () => { turn++; quiet(); forget() })
    const fits = what => { if (mine === turn) body.replaceChildren(...[].concat(what)) }
    const none = (why, empty) => fits(
      [el("p", "wait", why), empty ? "" : el("p", "wait", "Save it to open it with an app.")]
    )
    const tells = t => { const p = body.querySelector(".wait"); if (p && mine === turn) p.textContent = t }
    function draw() {
      body.classList.toggle("source", source)
      if (source || k.is === "code") {
        fits(code(text, k.is === "drawing" ? "svg" : k.ending))
        const there = line && body.querySelector(`[data-n="${line}"]`)
        if (there) { there.className = "at"; there.scrollIntoView({ block: "center", inline: "start" }) }
        return
      }
      if (k.is === "words") {
        fits(el("div", "say", ...markdown(text.replace(/^---\n[\s\S]*?\n---\n/, "").split("\n"))))
        return body.querySelectorAll("pre[data-lang]").forEach(pre => color(pre, pre.dataset.lang))
      }
      if (k.is === "table") {
        const t = table(text, k.ending)
        const rows = `${t.rows.toLocaleString()} row${t.rows === 1 ? "" : "s"}`
        const part = f.size > 520000 ? " at its beginning" : ""
        size.textContent = `${k.says} \u00b7 ${sized(f.size)} \u00b7 ${rows}${part}`
        return fits(t)
      }
      if (k.is === "drawing") {
        const img = el("img")
        img.src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(text)
        return fits(img)
      }
      fits(framed(text))
    }
    async function go() {
      if (k.is === "picture") {
        const img = el("img")
        img.src = at + "/large"
        img.alt = f.name
        img.onerror = () => none("This picture can't be shown here.")
        return fits(img)
      }
      if (k.is === "sound" || k.is === "film") {
        const e = el(k.is === "film" ? "video" : "audio"), p = el("p", "wait", "\u2026")
        fits([e, p])
        e.onerror = () => { if (e.from) none("This one can't be played here.") }
        await play(e, at, f, tells)
        return p.remove()
      }
      if (k.is === "pdf") {
        const r = await fetch(at + "/pages")
        if (!r.ok) return none("A PDF can't be shown here.")
        const all = await r.json()
        size.textContent += ` \u00b7 ${all.length} page${all.length === 1 ? "" : "s"}`
        return fits(
          all.map(([w, h], i) => {
            const img = el("img")
            img.loading = "lazy"
            img.alt = "Page " + (i + 1)
            img.style.aspectRatio = w + " / " + h
            img.src = `${at}/page-${i + 1}`
            return img
          })
        )
      }
      const r = await fetch(at + (k.is === "doc" ? "/doc" : "/text")), t = await r.text()
      if (mine !== turn) return
      if (!r.ok) return none(r.status === 415 ? "There's nothing here that can show this kind of file." : t)
      text = t
      if (!t.trim()) return none("There's nothing in it yet.", true)
      copies.hidden = k.is === "doc"
      other.hidden = !["words", "table", "drawing", "page"].includes(k.is)
      draw()
      if (f.size > 520000 && k.is !== "doc" && k.is !== "table") size.textContent += " \u00b7 its beginning"
    }
    go().catch(e => none(e instanceof TypeError ? "It can't be reached right now." : e.message))
  }
  return { open, color, play, quiet, lines, table, hush: () => tune && tune.pause() }
})()
