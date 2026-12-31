// Pictures as files. Making a PNG with a table of 16 colors is up to this: macOS makes only bigger ones.

ObjC.bindFunction("adler32", ["unsigned long", ["unsigned long", "void *", "unsigned int"]])
ObjC.bindFunction("crc32", ["unsigned long", ["unsigned long", "void *", "unsigned int"]])
ObjC.bindFunction("kill", ["int", ["int", "int"]])
let halves = true // two pixels to a byte, unless this macOS won't
try {
  const many = (n) => Array(n).fill("void *")
  ObjC.import("Accelerate")
  ObjC.bindFunction("vImageTableLookUp_ARGB8888", ["long", [...many(6), "unsigned int"]])
  ObjC.bindFunction("vImageConvert_Planar8toIndexed4", ["long", [...many(4), "int", "unsigned int"]])
} catch (e) { halves = false }

let files = 0

// Bytes, for a file.
const DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
function bytes(list) {
  let s = ""
  for (let i = 0; i < list.length; i += 3) {
    const n = list[i] << 16 | (list[i + 1] || 0) << 8 | (list[i + 2] || 0)
    s += DIGITS[n >> 18] + DIGITS[n >> 12 & 63] + (
      i + 1 < list.length ? DIGITS[n >> 6 & 63] : "="
    ) + (i + 2 < list.length ? DIGITS[n & 63] : "=")
  }
  return $.NSData.alloc.initWithBase64EncodedStringOptions(s, 0)
}
const long = (n) => [n >>> 24, n >>> 16 & 255, n >>> 8 & 255, n & 255]
const ascii = (s) => Array.from(s, (c) => c.charCodeAt(0))
function chunk(png, name, data) {
  const all = $.NSMutableData.alloc.init
  all.appendData(bytes(ascii(name)))
  all.appendData(data)
  png.appendData(bytes(long(Number(data.length))))
  png.appendData(all)
  png.appendData(bytes(long(Number($.crc32(0, all.bytes, Number(all.length))))))
}

// With 0, 0 at the top left, draw with `paint` in this context.
function draw_in(context, h, paint) {
  $.CGContextSaveGState(context)
  $.NSGraphicsContext.saveGraphicsState
  $.NSGraphicsContext.setCurrentContext($.NSGraphicsContext.graphicsContextWithCGContextFlipped(context, true))
  const turn = $.NSAffineTransform.transform
  turn.translateXByYBy(0, h)
  turn.scaleXByYBy(1, -1)
  turn.concat
  paint()
  $.NSGraphicsContext.currentContext.flushGraphics
  $.NSGraphicsContext.restoreGraphicsState
  $.CGContextRestoreGState(context)
}
function shift(x, y) {
  const move = $.NSAffineTransform.transform
  move.translateXByYBy(x, y)
  move.concat
}

// What vImage wants to know about pixels in memory, from the byte `skip` on.
function buffer(at, skip, w, h, row) {
  const b = $.NSMutableData.dataWithLength(8)
  $.NSValue.valueWithPointer(at).getValue(b.mutableBytes)
  // 5: a character for each byte
  const place = Array.from($.NSString.alloc.initWithDataEncoding(b, 5).js, (c) => c.charCodeAt(0))
  for (let i = 0; skip && i < 8; i++) { skip += place[i]; place[i] = skip & 255; skip >>= 8 }
  const number = (n) => [n & 255, n >>> 8 & 255, n >>> 16 & 255, n >>> 24, 0, 0, 0, 0]
  return $.NSMutableData.dataWithData(bytes([...place, ...number(h), ...number(w), ...number(row)]))
}

// The memory to draw pictures of one size in, kept for the next one, as most have the same few.
let desks = {}
function desk(w, h) {
  const key = w + "x" + h
  if (desks[key]) return desks[key]
  if (Object.keys(desks).length >= 12) desks = {}
  const d = { pixels: $.NSMutableData.dataWithLength((w + 1) * h) }
  d.context = $.CGBitmapContextCreate(d.pixels.mutableBytes, w + 1, h, 8, w + 1, $.CGColorSpaceCreateDeviceGray(), 0)
  if (halves) {
    const row = 1 + Math.ceil(w / 2)
    d.half = $.NSMutableData.dataWithLength(row * h)
    d.from = buffer(d.pixels.mutableBytes, 1, w, h, w + 1)
    d.to = buffer(d.half.mutableBytes, 1, w, h, row)
  }
  return desks[key] = d
}
// What's before a picture's data in the file: its size and its table of colors.
let heads = {}
function head(w, h, set, depth) {
  const key = [w, h, set, depth].join()
  if (heads[key]) return heads[key]
  if (Object.keys(heads).length >= 40) heads = {}
  const png = $.NSMutableData.alloc.init
  png.appendData(bytes([137, 80, 78, 71, 13, 10, 26, 10]))
  chunk(png, "IHDR", bytes([...long(w), ...long(h), depth, 3, 0, 0, 0]))
  chunk(png, "PLTE", depth === 4 ? few[set].table : bytes(tables[set]))
  return heads[key] = png
}
const END = bytes([0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130]) // the IEND chunk, always the same

// A picture as a PNG with a table of colors, which macOS can read but doesn't write. In the
// file each row begins with a 0, so it's drawn with an empty column at its left.
function table_png(w, h, set, paint) {
  let d = desk(w, h)
  ink = inks[set]
  try {
    draw_in(d.context, h, () => {
      $.NSBezierPath.clipRect($.NSMakeRect(1, 0, w, h))
      shift(1, 0)
      ink.back.set
      $.NSBezierPath.fillRect($.NSMakeRect(0, 0, w, h)) // over the last one
      paint()
    })
  } finally { ink = inks.full }
  let rows = d.pixels, small = halves && !!few[set]
  if (small) {
    halves = Number(
      $.vImageConvert_Planar8toIndexed4(
        d.from.mutableBytes, d.to.mutableBytes, null, few[set].shades.mutableBytes, 0, 0
      )
    ) === 0
    small = halves
    if (small) rows = d.half
  }
  const packed = $.NSMutableData.alloc.init // as zlib has it: two bytes, the data, a checksum
  packed.appendData(bytes([0x78, 0x9c]))
  packed.appendData(rows.compressedDataUsingAlgorithmError(3, null)) // NSDataCompressionAlgorithmZlib
  packed.appendData(bytes(long(Number($.adler32(1, rows.bytes, Number(rows.length))))))
  const png = $.NSMutableData.dataWithData(head(w, h, set, small ? 4 : 8))
  chunk(png, "IDAT", packed)
  png.appendData(END)
  return png
}
function full_png(w, h, paint, exact) {
  const pixels = $.NSMutableData.dataWithLength(4 * w * h)
  // 5: red, green, blue, and nothing
  const context = $.CGBitmapContextCreate(pixels.mutableBytes, w, h, 8, 4 * w, $.CGColorSpaceCreateDeviceRGB(), 5)
  draw_in(context, h, () => {
    // With the theme's background: another device may show the same pane in another theme.
    ink.back.set
    $.NSBezierPath.fillRect($.NSMakeRect(0, 0, w, h))
    paint()
  })
  if (halves && !exact) {
    const all = buffer(pixels.mutableBytes, 0, w, h, 4 * w)
    $.vImageTableLookUp_ARGB8888(all.mutableBytes, all.mutableBytes, ...fewer.map((f) => f.mutableBytes), null, 0)
    if (!Number(all.length)) throw new Error("no picture") // which keeps it in memory until here
  }
  return $.NSBitmapImageRep.alloc.initWithCGImage(
    $.CGBitmapContextCreateImage(context)
  ).representationUsingTypeProperties(4, $())
}

// A picture of this size, drawn by `paint` with one of the sets of colors, as { file, size }.
function picture(w, h, set, paint) {
  const png = set === "full" || set === "photo" ? full_png(w, h, paint, set === "photo") : table_png(w, h, set, paint)
  const file = `${dir}/${me}-${++files}.png`
  if (!png.writeToFileAtomically(file, false)) throw new Error("can't write " + file)
  return { file, size: Number(png.length) }
}
// The files of the last ones are kept, by what's in them: a terminal that has none of its
// pictures any more gets them again without a stroke.
const drawn = new Map(), FILES = 200
function file_of(key, w, h, set, paint) {
  const f = drawn.get(key) || picture(w, h, set, paint)
  drawn.delete(key) // to the end of the line
  drawn.set(key, f)
  if (drawn.size > FILES) {
    const [oldest, { file }] = drawn.entries().next().value
    drawn.delete(oldest)
    remove(file)
  }
  return f
}
const me = $.NSProcessInfo.processInfo.processIdentifier // each voice pane has a painter of its own
const remove = (file) => $.NSFileManager.defaultManager.removeItemAtPathError(file, null)
// What painters that are gone have left there.
function sweep() {
  for (const name of ObjC.deepUnwrap($.NSFileManager.defaultManager.contentsOfDirectoryAtPathError(dir, null)) || []) {
    const [, owner] = name.match(/^(?:(\d+)-)?\d+\.png$/) || [, 0]
    if (owner !== 0 && !(owner && $.kill(Number(owner), 0) === 0)) remove(dir + "/" + name)
  }
}
