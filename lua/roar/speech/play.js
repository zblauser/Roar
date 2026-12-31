// Plays a sound file on one of the Mac's outputs, given by its id, "name:" and its name, or
// "default", and ends with it:
//
//   osascript -l JavaScript play.js DEVICE FILE [from=SECONDS]
//   osascript -l JavaScript play.js DEVICE - SECONDS     silence, to keep the output open
//
// With `held` after that it also ends when its input is closed, or whoever holds that is gone.
// It says how far it got, in seconds, or "end".
// Never kill it: macOS goes on with the last hundredth of a second of a sound that's cut off
// like that, for good, and a phone that listens to Rex Speaker hears a buzz.
//
// `say` does this by itself, but only on outputs the system plays its own sounds on. Rex
// Speaker isn't one of those.
//
// "default" is what you'd hear at the Mac. macOS may have made Rex Speaker its output, as it
// does with a device that's new, and that has no sound of its own: then it's the output of the
// system's own sounds, or the built-in one.
ObjC.import("AppKit")
ObjC.import("CoreAudio")
ObjC.bindFunction("poll", ["int", ["void *", "unsigned int", "int"]])
ObjC.bindFunction(
  "AudioObjectGetPropertyDataSize", ["int", ["unsigned int", "void *", "unsigned int", "void *", "void *"]]
)
ObjC.bindFunction(
  "AudioObjectGetPropertyData", ["int", ["unsigned int", "void *", "unsigned int", "void *", "void *", "void *"]]
)

// A second of silence: the header of a WAV file, then nothing but zeros.
const HEADER = "UklGRqQ+AABXQVZFZm10IBAAAAABAAEAQB8AAIA+AAACABAAZGF0YYA+AAAA"
const silence = () => $.NSData.alloc.initWithBase64EncodedStringOptions(HEADER + "A".repeat(21332), 0)

// Is there an end to the input? Nothing is ever written to it.
// 0, for reading
const input = $.NSMutableData.dataWithData($.NSData.alloc.initWithBase64EncodedStringOptions("AAAAAAEAAAA=", 0))
const closed = () => $.poll(input.mutableBytes, 1, 0) > 0

// What CoreAudio says about one of its objects, as bytes. The names of its properties are four
// letters, and 1 is the Mac itself.
const memory = (text) => $.NSMutableData.dataWithData($(text).dataUsingEncoding($.NSISOLatin1StringEncoding))
const bytes = (data) => ObjC.unwrap(
  $.NSString.alloc.initWithDataEncoding(data, $.NSISOLatin1StringEncoding)
).split("").map((c) => c.charCodeAt(0))
const number = (list) => list.reduceRight((sum, b) => sum * 256 + b, 0)
function ask(object, what, where = "glob") {
  const swap = (name) => name.split("").reverse().join("")
  const property = memory(swap(what) + swap(where) + "\0\0\0\0").mutableBytes
  const none = memory("\0").mutableBytes
  const size = memory("\0\0\0\0")
  if ($.AudioObjectGetPropertyDataSize(object, property, 0, none, size.mutableBytes) !== 0) return []
  const out = $.NSMutableData.dataWithLength(number(bytes(size)))
  return $.AudioObjectGetPropertyData(object, property, 0, none, size.mutableBytes, out.mutableBytes) === 0
    ? bytes(out) : []
}
// One of its texts: its id, or its name ("lnam"). The answer is a pointer to a string. It's read
// from where it is, since a short text is in the pointer itself, and that has more digits than a
// number here can hold.
function id_of(output, what = "uid ") {
  const pointer = ask(output, what)
  if (!number(pointer)) return ""
  const at = memory(String.fromCharCode(...pointer))
  return ObjC.unwrap($.NSValue.valueWithBytesObjCType(at.bytes, "@").nonretainedObjectValue) || ""
}
const REX = "com.superlogical.rex.speaker"
// All of them, as numbers.
function devices() {
  const all = ask(1, "dev#")
  return all.filter((_, i) => i % 4 === 0).map((_, i) => number(all.slice(4 * i, 4 * i + 4)))
}
const has_output = (one) => ask(one, "stm#", "outp").length > 0
function named(name) { // all of it or its start, as `say` takes it
  const outputs = devices().filter(has_output).map((d) => ({ name: id_of(d, "lnam"), id: id_of(d) }))
  const one = outputs.find((o) => o.name === name) || outputs.find((o) => o.name.startsWith(name))
  return one ? one.id : audible()
}
function audible() {
  if (id_of(number(ask(1, "dOut"))) !== REX) return null
  const outputs = [number(ask(1, "sOut"))]
  // "bltn"
  for (const one of devices()) if (number(ask(one, "tran")) === 0x626c746e && has_output(one)) outputs.push(one)
  return outputs.map(id_of).find((id) => id && id !== REX) || null
}

function run([device, file, ...more]) {
  if (device === "which") return audible() || "default"
  const held = more[more.length - 1] === "held", seconds = Number(more[0]) || 0
  const from = Number((more.find((word) => word.startsWith("from=")) || "").slice(5)) || 0
  const sound = file === "-"
    ? $.NSSound.alloc.initWithData(silence()) : $.NSSound.alloc.initWithContentsOfFileByReference(file, true)
  if (sound.isNil()) throw new Error("can't read " + file)
  if (device === "default") device = audible()
  else if (device.startsWith("name:")) device = named(device.slice(5))
  if (device) sound.playbackDeviceIdentifier = device
  sound.loops = file === "-"
  if (from > 0 && from < sound.duration) sound.currentTime = from
  if (!sound.play) throw new Error("can't play on " + (device || "the default output"))
  const until = seconds ? Date.now() + 1000 * seconds : Infinity
  let cut = false
  while (sound.playing && Date.now() < until && !(cut = held && closed())) {
    $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.05))
  }
  const at = cut ? sound.currentTime.toFixed(2) : "end"
  sound.stop
  return at
}
