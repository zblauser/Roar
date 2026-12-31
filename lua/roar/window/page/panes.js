// Other panes ------------------------------------------------------------------------

const wide = matchMedia("(min-width: 900px)") // the list is always there then
let choosing = false // the list of agents is open, to pick a pane from
let panes = null     // what's in it
let going = null     // the one that was picked, until its reply is here

async function look() {
  try {
    const r = await fetch("do?" + who(), { method: "POST", body: JSON.stringify({ what: "panes" }) })
    const all = (await r.json()).panes
    panes = Array.isArray(all) ? all : []
  } catch { panes = panes || [] }
  draw()
}
setInterval(() => { if ((choosing || wide.matches) && !document.hidden && reachable) look() }, 4000)
wide.onchange = () => { if (wide.matches) look(); draw() }

function choose(yes) {
  choosing = yes
  message = null
  if (yes) look()
  draw()
}

function pick(p) {
  choose(false)
  if (p.block !== server.block) going = p
  unlock(true)
  tell("pane", { block: p.block, session: p.session }).then(a => { if (!a || a.error) { going = null; draw() } })
  if (going) halt()
  draw()
}

let listed = ""
let brand = null
function drawPanes() {
  const name = going ? going.title : server.pane || (server.has_pane ? "Terminal" : server.v ? "Choose a pane" : "Roar")
  $("pane").firstChild.textContent = document.title = name
  $("pane").className = server.elsewhere ? (server.elsewhere === "blocked" ? "blocked" : "new") : ""
  $("pane").setAttribute("aria-expanded", choosing)
  $("list").hidden = !choosing && !wide.matches
  $("shade").hidden = !choosing
  if ($("list").hidden) return
  const states = (
    panes || []
  ).map(p => p.status === "blocked" ? "Needs you" : server.from && p.block === server.from.block && reads() ? "Reading"
    : p.status === "busy" ? "Working" : p.new && p.block !== server.block ? "New" : "")
  const all = JSON.stringify([panes, states, server.block])
  if (all === listed) return
  listed = all
  const el = (tag, text, css) => Object.assign(
    document.createElement(tag), { textContent: text || "", className: css || "" }
  )
  const several = (panes || []).some(p => p.session !== panes[0].session)
  const rows = (panes || []).map((p, i) => {
    const li = el("li"), b = el("button"), title = el("b", p.title)
    if (p.block === server.block) li.className = "now"
    if (several && p.place) title.append(el("small", p.place))
    b.append(title)
    if (states[i] === "Working") {
      const dots = el("i", "", "dots")
      dots.setAttribute("aria-label", "Working")
      dots.append(el("i"), el("i"), el("i"))
      b.append(dots)
    } else b.append(el("i", states[i], { New: "new", "Needs you": "asks" }[states[i]]))
    if (p.text) b.append(el("u", p.text))
    b.onclick = () => pick(p)
    li.append(b)
    return li
  })
  if (!brand) {
    { brand = el("li", "", "brand"); brand.append(Object.assign(new Image(), { src: "roar.svg", alt: "" }), "Roar") }
  }
  $("panes").replaceChildren(
    brand, ...rows.length ? rows : [el("p", panes ? "Nothing is open in Rex" : "Looking for your panes")]
  )
}
