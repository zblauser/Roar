// Text on one line or more, boxes, symbols, and the picture of a chat.

const WEIGHT = { regular: 0, medium: 0.23, semibold: 0.3, bold: 0.4 }
const fonts = {}
const font = (size, weight = "regular") => fonts[size + weight] = fonts[size + weight]
  || (weight === "round" ? rounder(size) : $.NSFont.systemFontOfSizeWeight(size, WEIGHT[weight]))
function rounder(size) { // for the name of this
  const bold = $.NSFont.systemFontOfSizeWeight(size, WEIGHT.bold)
  const d = bold.fontDescriptor.fontDescriptorWithDesign($.NSFontDescriptorSystemDesignRounded)
  return d.isNil() ? bold : $.NSFont.fontWithDescriptorSize(d, size)
}
let styles = {} // a call from JavaScript takes a while, so what's the same is kept
function style_of(size, weight, tint, align, cut, spread) {
  const key = [size, weight, tint, align, cut, spread, Object.values(inks).indexOf(ink)].join()
  if (styles[key]) return styles[key]
  const p = $.NSMutableParagraphStyle.alloc.init
  p.alignment = align
  p.lineBreakMode = cut ? 4 : 0
  p.lineHeightMultiple = cut ? 1 : spread
  const d = $.NSMutableDictionary.alloc.init
  d.setObjectForKey(font(size, weight), $.NSFontAttributeName)
  d.setObjectForKey(ink[tint], $.NSForegroundColorAttributeName)
  d.setObjectForKey(p, $.NSParagraphStyleAttributeName)
  return styles[key] = d
}
const look_of = (
  size, { weight, tint = "text", align = 0, cut = false, spread = 1.18 }
) => style_of(size, weight, tint, align, cut, spread)
const LINES = 1 // NSStringDrawingUsesLineFragmentOrigin
let sizes = {}
function measure(text, size, width, style = {}) {
  const key = [size, width, style.weight, style.cut, style.spread, text].join("|")
  if (!sizes[key]) {
    const r = $(text).boundingRectWithSizeOptionsAttributesContext(
      $.NSMakeSize(width, 1e6), LINES, look_of(size, style), $()
    )
    sizes[key] = { w: Math.ceil(r.size.width), h: Math.ceil(r.size.height) }
  }
  return sizes[key]
}
function write(text, x, y, w, h, size, style = {}) {
  if (beside(x, y, w, h, size / 4)) return
  $(text).drawWithRectOptionsAttributesContext($.NSMakeRect(x, y, w, h), LINES, look_of(size, style), $())
}
// One line, in the middle of the height it gets, and as far to the right as `at` says, 0 to 1.
function label(text, x, y, w, h, size, { at = 0, ...style } = {}) {
  const m = measure(text, size, w, { ...style, cut: true }), used = Math.min(m.w, w)
  write(text, x + (w - used) * at, y + (h - m.h) / 2, used + 1, m.h, size, { ...style, cut: true })
  return used
}


const rounded = (x, y, w, h, r) => $.NSBezierPath.bezierPathWithRoundedRectXRadiusYRadius(
  $.NSMakeRect(x, y, w, h), r, r
)
function box(x, y, w, h, r, fill) { if (!beside(x, y, w, h)) { ink[fill].set; rounded(x, y, w, h, r).fill } }
function edge(x, y, w, h, r, tint, thick) {
  if (beside(x, y, w, h)) return
  const p = rounded(x + thick / 2, y + thick / 2, w - thick, h - thick, r)
  p.lineWidth = thick
  ink[tint].set
  p.stroke
}
// One of the system's own symbols, in the middle of a place.
const symbols = {}
function symbol(name, cx, cy, size, tint, weight = "medium") {
  if (beside(cx - size, cy - size, 2 * size, 2 * size, size)) return true
  const key = [name, size, tint, weight, Object.values(inks).indexOf(ink)].join()
  let image = symbols[key]
  if (!image) {
    const plain = $.NSImage.imageWithSystemSymbolNameAccessibilityDescription(name, $())
    if (plain.isNil()) return false
    const looks = $.NSImageSymbolConfiguration.configurationWithPointSizeWeight(size, WEIGHT[weight])
      .configurationByApplyingConfiguration($.NSImageSymbolConfiguration.configurationWithPaletteColors($([ink[tint]])))
    image = symbols[key] = plain.imageWithSymbolConfiguration(looks)
  }
  const { width, height } = image.size
  image.drawInRectFromRectOperationFractionRespectFlippedHints(
    $.NSMakeRect(cx - width / 2, cy - height / 2, width, height), $.NSZeroRect, 2, 1, true, $()
  )
  return true
}

const EMOJI = /\p{Extended_Pictographic}/u

// The picture of a chat: a symbol, an emoji, or else the first letter of its name.
const letters = (text) => Array.from(new Intl.Segmenter().segment(text), (s) => s.segment)
const initial = (name) => ((name || "").match(/[\p{L}\p{N}]/u) || ["\u203a"])[0].toUpperCase()
function badge(icon, name, x, y, d, back, tint) {
  box(x, y, d, d, d * 0.3, back)
  if (ink === inks.one && EMOJI.test(icon || "")) return // there's a patch over it
  if (icon && /^[a-z0-9.]+$/.test(icon) && symbol(icon, x + d / 2, y + d / 2, d * 0.45, tint, "semibold")) return
  const text = icon ? letters(icon).slice(0, /^[\x21-\x7e]/.test(icon) ? 2 : 1).join("") : initial(name)
  label(
    text, x, y, d, d, d * (/^[\x21-\x7e]{2}/.test(text) ? 0.38 : icon ? 0.52 : 0.45),
    { weight: "semibold", at: 0.5, tint }
  )
}

// The mark on one that a tap gives another picture.
function pencil(x, y, d, size) {
  const cx = x + d - size * 0.22, cy = y + d - size * 0.22
  box(cx - size * 0.62, cy - size * 0.62, size * 1.24, size * 1.24, size * 0.62, "back")
  box(cx - size / 2, cy - size / 2, size, size, size / 2, "press")
  symbol("pencil", cx, cy, size * 0.58, "text", "bold")
}
