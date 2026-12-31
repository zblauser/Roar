// Makes sound files of texts, one after the other, for as long as its input is open:
//
//   osascript -l JavaScript speak.js
//
// Each line of its input is one, as JSON: { text, out, voice, rate }, with the last two as `say`
// takes them, or left out. `out` ends in .aiff. The file is there once it's whole; an empty one
// with .no after its name says that it didn't work.
//
// `say` makes the same files with the same voices, but it starts anew each time, and has to load
// the voice: that takes more than a second. Here that's only so for the first one.
ObjC.import("AppKit")
ObjC.bindFunction("poll", ["int", ["void *", "unsigned int", "int"]])

const files = $.NSFileManager.defaultManager
const latin = $.NSISOLatin1StringEncoding
const input = $.NSFileHandle.fileHandleWithStandardInput
// 0, for reading
const asked = $.NSMutableData.dataWithData($.NSData.alloc.initWithBase64EncodedStringOptions("AAAAAAEAAAA=", 0))
let left = "" // of a line that isn't all here yet; as bytes, since a character can be cut in two
function lines() {
  if ($.poll(asked.mutableBytes, 1, 60000) <= 0) return []
  const data = input.availableData
  if (Number(data.length) === 0) return null // the end
  const parts = (left + ObjC.unwrap($.NSString.alloc.initWithDataEncoding(data, latin))).split("\n")
  left = parts.pop()
  return parts.map(
    (line) => ObjC.unwrap(
      $.NSString.alloc.initWithDataEncoding($(line).dataUsingEncoding(latin), $.NSUTF8StringEncoding)
    )
  )
}

const all = {}
function voice_id(name) {
  if (!Object.keys(all).length)
    for (const v of ObjC.unwrap($.NSSpeechSynthesizer.availableVoices)) {
      all[ObjC.unwrap($.NSSpeechSynthesizer.attributesForVoice(v).objectForKey("VoiceName"))] = v
    }
  return all[name]
}
let voice = { key: null }
function with_voice(name, rate) {
  const key = name + "\n" + rate
  if (voice.key === key) return voice.speaker
  const id = name ? voice_id(name) : $()
  if (id === undefined) return null
  const speaker = $.NSSpeechSynthesizer.alloc.initWithVoice(id)
  if (speaker.isNil()) return null
  if (rate) speaker.rate = Number(rate)
  voice = { key, speaker }
  return speaker
}

function make({ text, out, voice, rate }) {
  const speaker = with_voice(voice || "", rate || ""), part = out.replace(/\.aiff$/, ".part.aiff")
  if (!speaker || !speaker.startSpeakingStringToURL(text, $.NSURL.fileURLWithPath(part))) return false
  while (speaker.speaking) $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.01))
  files.removeItemAtPathError(out, null)
  return files.moveItemAtPathToPathError(part, out, null)
}

function run() {
  for (let some = lines(); some; some = lines()) {
    for (const line of some) {
      let what = {}
      try {
        what = JSON.parse(line)
        if (make(what)) continue
      } catch (error) {}
      if (what.out) files.createFileAtPathContentsAttributes(what.out + ".no", $.NSData.data, $())
    }
  }
}
