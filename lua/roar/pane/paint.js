// Draws the voice pane as pictures, for a terminal that shows them (the Kitty graphics
// protocol, which Rex has on the Mac and on iPhone). face.lua runs it for as long as there's
// something to draw:
//
//   osascript -l JavaScript paint.js FOLDER
//
// A line of JSON in is the pane as it should be (see paint/pane.js), and the line out for it is what
// to write to the terminal, and what's where, in cells: { out, spots, field, from, height, view }.
// FOLDER is for the pictures, which the terminal reads from there.
//
// Rex sends all of it on to the devices that show the pane, a phone over the network too,
// and what's in a terminal once more, uncompressed, whenever a device opens it. So there's
// as little of it as can be:
// - The pane is made of a top, a bottom, and what's between them, which scrolls. That's drawn
//   in tiles, some rows of the terminal each, so scrolling moves pictures and draws none.
// - Nearly all of it is one color on another. Such a picture has a table of 16 colors, and
//   half a byte for each pixel. What has other colors in it is drawn again, on a patch over that.
// - What was drawn before is shown again, not sent again.
// - While nothing happens, it draws what's likely to be wanted next, and sends it to a device
//   that's far away (see ahead). So a tap only has to say what goes where.
//
// It's in parts, in paint/, that share their names as if they were one file.
ObjC.import("AppKit")

const PARTS = ["colors", "shapes", "png", "terminal", "rich", "kinds", "middle", "top", "bottom", "side", "pane"]

function run([folder]) {
  const here = ObjC.deepUnwrap($.NSProcessInfo.processInfo.arguments).find((a) => a.endsWith("paint.js"))
  const PLACE = here.slice(0, -"paint.js".length)
  const read = (part) => $.NSString.stringWithContentsOfFileEncodingError(PLACE + "paint/" + part + ".js", 4, null).js
  new Function("dir", "PLACE", PARTS.map(read).join("\n") + "\nrun()")(folder, PLACE)
}
