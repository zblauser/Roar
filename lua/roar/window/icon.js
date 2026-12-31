#!/usr/bin/osascript -l JavaScript
// The icon the user picked for Rex, as the cover on a phone's lock screen.
// It comes out of the Rex on this Mac each time, so it's never in this repo and always the one
// in use. Prints a square picture as a data: address, or fails when there's no Rex here.
//
//   icon.js [NAME]     NAME instead of the user's choice: default, bright, twilight, vibe, shell, spook
ObjC.import("AppKit")

const ID = "com.superlogical.rex", SIZE = 512

function run([name]) {
  const app = $.NSWorkspace.sharedWorkspace.URLForApplicationWithBundleIdentifier(ID)
  if (app.isNil()) throw new Error("there's no Rex here")
  const rex = $.NSBundle.bundleWithURL(app)
  const pick = name || ObjC.unwrap(
    $.NSUserDefaults.alloc.initWithSuiteName(ID).stringForKey("Workspace.appIcon")
  ) || "default"
  // cuts off its shiny edge
  let icon = rex.imageForResource(pick[0].toUpperCase() + pick.slice(1) + "AppIcon"), rim = 0.02
  if (icon.isNil()) { icon = rex.imageForResource("App Icon"); rim = 0.114 } // the first one has room around it
  if (icon.isNil()) throw new Error("Rex has no such icon")

  const map = $.NSBitmapImageRep.alloc.initWithBitmapDataPlanesPixelsWidePixelsHighBitsPerSampleSamplesPerPixelHasAlphaIsPlanarColorSpaceNameBytesPerRowBitsPerPixel(
    null, SIZE, SIZE, 8, 4, true, false, $.NSCalibratedRGBColorSpace, 0, 0)
  const to = $.NSGraphicsContext.graphicsContextWithBitmapImageRep(map)
  to.imageInterpolation = $.NSImageInterpolationHigh
  $.NSGraphicsContext.saveGraphicsState
  $.NSGraphicsContext.setCurrentContext(to)
  const draw = (into, from) => icon.drawInRectFromRectOperationFraction(
    into, from, $.NSCompositingOperationSourceOver, 1
  )
  const { width: w } = icon.size, at = part => w * (rim + part * (1 - 2 * rim))
  // A cover is square and the icon's corners are round: under each goes the color from just
  // inside of it.
  const corner = SIZE * 0.25
  for (const x of [0, 1]) for (const y of [0, 1]) {
    draw(
      $.NSMakeRect(x * (SIZE - corner), y * (SIZE - corner), corner, corner),
      $.NSMakeRect(at(x ? 0.89 : 0.08), at(y ? 0.89 : 0.08), at(0.03) - at(0), at(0.03) - at(0))
    )
  }
  draw($.NSMakeRect(0, 0, SIZE, SIZE), $.NSMakeRect(at(0), at(0), at(1) - at(0), at(1) - at(0)))
  $.NSGraphicsContext.restoreGraphicsState
  const jpeg = map.representationUsingTypeProperties($.NSBitmapImageFileTypeJPEG, $({ NSImageCompressionFactor: 0.85 }))
  return "data:image/jpeg;base64," + ObjC.unwrap(jpeg.base64EncodedStringWithOptions(0))
}
