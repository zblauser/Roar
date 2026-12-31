// Markdown. It's put together from elements and never read as HTML, whatever is in it.
const INLINE = new RegExp([
  /(`+)([\s\S]*?[^`])\1(?!`)/, // `code`
  /\*\*([\s\S]+?)\*\*/, // **bold**
  /~~([\s\S]+?)~~/, // ~~struck~~
  /\*([^\s*](?:[^*\n]*[^\s*])?)\*/, // *slanted*
  /\b_([^\s_](?:[^_\n]*[^\s_])?)_\b/, // _slanted_
  /!?\[([^\]]*)\]\(<?([^\s)>]+)>?(?:\s+"[^"]*")?\)/, // [a link](to) or a ![picture](of)
  /(https?:\/\/[^\s<>)\]"]*[^\s<>)\]"'.,;:!?])/, // https://…
].map(r => r.source).join("|"), "g")
function inline(text) {
  const out = document.createDocumentFragment()
  let at = 0
  for (const m of text.matchAll(INLINE)) {
    if (m.index > at) out.append(text.slice(at, m.index))
    at = m.index + m[0].length
    if (m[1]) out.append(el("code", "", m[2].replace(/^ (.*) $/, "$1")))
    else if (m[3]) out.append(el("b", "", inline(m[3])))
    else if (m[4]) out.append(el("s", "", inline(m[4])))
    else if (m[5] || m[6]) out.append(el("em", "", inline(m[5] || m[6])))
    else out.append(link(m[8] || m[9], m[8] ? m[7] || m[8] : m[9]))
  }
  if (at < text.length) out.append(text.slice(at))
  return out
}
function link(to, text) {
  if (!/^(https?:|mailto:)/i.test(to)) { // a file, which is opened if it's there: see opens()
    const c = el("code", "", text)
    c.dataset.to = to
    return c
  }
  const a = el("a", "", inline(text === to ? to.replace(/^https?:\/\/(www\.)?/, "").replace(/\/$/, "") : text))
  a.href = to
  a.target = "_blank"
  a.rel = "noreferrer noopener"
  return a
}

const ITEM = /^(\s*)([-*+]|\d{1,9}[.)])\s+(.*)$/
const FENCE = /^\s*(`{3,}|~{3,})\s*([\w+#.-]*)/
const RULE = /^\s*([-*_])(\s*\1){2,}\s*$/
const HEAD = /^\s{0,3}(#{1,6})\s+(.*?)\s*#*$/, SPLIT = /^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$/
const cells = line => line.trim().replace(/^\||\|$/g, "").split(/(?<!\\)\|/).map(c => c.trim().replace(/\\\|/g, "|"))
const starts = (lines, i) => FENCE.test(lines[i])
  || HEAD.test(lines[i]) || RULE.test(lines[i]) || /^\s*>/.test(lines[i]) || ITEM.test(lines[i])
  || (
    lines[i].includes("|")
      && i + 1 < lines.length && lines[i + 1].includes("-") && lines[i + 1].includes("|") && SPLIT.test(lines[i + 1])
  )
function markdown(lines) {
  const out = []
  for (let i = 0; i < lines.length;) {
    const line = lines[i]
    if (!line.trim()) { i++; continue }
    let m
    if ((m = FENCE.exec(line))) {
      const some = [], stop = new RegExp("^\\s*" + m[1][0] + "{" + m[1].length + ",}\\s*$")
      for (i++; i < lines.length && !stop.test(lines[i]); i++) some.push(lines[i])
      i++
      const text = some.join("\n")
      out.push(
        el(
          "div", "code", el("header", "", el("span", "", m[2] || "text"), button("Copy", COPY, b => copy(text, b))),
          written(text, m[2])
        )
      )
    } else if ((m = HEAD.exec(line))) {
      out.push(el("h" + Math.min(5, m[1].length + 1), "", inline(m[2])))
      i++
    } else if (RULE.test(line)) {
      out.push(el("hr"))
      i++
    } else if (/^\s*>/.test(line)) {
      const some = []
      for (; i < lines.length && lines[i].trim() && (/^\s*>/.test(lines[i]) || !starts(lines, i)); i++) {
        some.push(lines[i].replace(/^\s*> ?/, ""))
      }
      out.push(el("blockquote", "", ...markdown(some)))
    } else if ((m = ITEM.exec(line))) {
      const base = m[1].length, counted = /\d/.test(m[2]), list = el(counted ? "ol" : "ul")
      if (counted && parseInt(m[2]) !== 1) list.start = parseInt(m[2])
      while (i < lines.length && (m = ITEM.exec(lines[i])) && m[1].length <= base + 1 && /\d/.test(m[2]) === counted) {
        const some = [m[3]], deep = m[1].length + m[2].length + 1
        for (i++; i < lines.length; i++) {
          const next = lines[i], indent = next.search(/\S/)
          if (indent < 0) { // a gap belongs to it if what comes after does
            const after = lines.slice(i + 1).find(l => l.trim())
            if (!after || after.search(/\S/) <= base) break
            some.push("")
          } else if (indent > base + 1 || (!ITEM.test(next) && indent > base)) {
            some.push(next.slice(Math.min(indent, deep)))
          } else if (some[some.length - 1].trim() && !starts(lines, i)) some.push(next) // goes on without an indent
          else break
        }
        const li = el("li"), task = /^\[([ xX])\]\s+/.exec(some[0])
        if (task) {
          some[0] = some[0].slice(task[0].length)
          li.className = "task"
          li.append(task[1] === " " ? "\u2610 " : "\u2611 ")
        }
        const kids = markdown(some)
        if (kids[0] && kids[0].tagName === "P") li.append(...kids.shift().childNodes)
        li.append(...kids)
        list.append(li)
        while (
          i < lines.length
            && !lines[i].trim() && ITEM.test(lines[i + 1] || "") && ITEM.exec(lines[i + 1])[1].length <= base + 1
        ) {
          i++
        }
      }
      out.push(list)
    } else if (starts(lines, i)) { // a table
      const row = (line, tag) => el("tr", "", ...cells(line).map(c => el(tag, "", inline(c))))
      const head = row(line, "th"), body = el("tbody")
      for (i += 2; i < lines.length && lines[i].includes("|") && lines[i].trim(); i++) body.append(row(lines[i], "td"))
      out.push(el("div", "grid", el("table", "", el("thead", "", head), body)))
    } else {
      const some = [line.trim()]
      for (i++; i < lines.length && lines[i].trim() && !starts(lines, i); i++) some.push(lines[i])
      const p = el("p")
      some.forEach(
        (l, k) => {
          p.append(inline(l.trim()))
          if (k < some.length - 1) p.append(/ {2}$|\\$/.test(l) ? el("br") : " ")
        }
      )
      out.push(p)
    }
  }
  return out
}
