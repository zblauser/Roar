#!/usr/bin/osascript -l JavaScript
// A PDF for a phone, whose browser shows only its first page inside another one.
//
//   pages.js FILE              prints how big each page is, "[[612,792],...]"
//   pages.js FILE OUT MOST N   draws page N to OUT, MOST pixels wide, and prints image/jpeg
ObjC.import("AppKit")
ObjC.import("PDFKit")

function run([file, out, most, n]) {
  const doc = $.PDFDocument.alloc.initWithURL($.NSURL.fileURLWithPath(file))
  if (doc.isNil() || doc.isLocked) throw new Error("this PDF can't be opened")
  const size = page => {
    const r = page.boundsForBox($.kPDFDisplayBoxCropBox).size
    return page.rotation % 180 ? [r.height, r.width] : [r.width, r.height]
  }
  if (!out) {
    const all = []
    for (let i = 0; i < Math.min(doc.pageCount, 300); i++) all.push(size(doc.pageAtIndex(i)).map(Math.round))
    return JSON.stringify(all)
  }
  const page = doc.pageAtIndex(n - 1), [w, h] = size(page), wide = Math.round(+most), tall = Math.round(wide * h / w)
  const map = $.NSBitmapImageRep.alloc.initWithBitmapDataPlanesPixelsWidePixelsHighBitsPerSampleSamplesPerPixelHasAlphaIsPlanarColorSpaceNameBytesPerRowBitsPerPixel(
    null, wide, tall, 8, 4, true, false, $.NSCalibratedRGBColorSpace, 0, 0)
  const to = $.NSGraphicsContext.graphicsContextWithBitmapImageRep(map)
  $.NSGraphicsContext.saveGraphicsState
  $.NSGraphicsContext.setCurrentContext(to)
  $.NSColor.whiteColor.set
  $.NSRectFill($.NSMakeRect(0, 0, wide, tall))
  $.CGContextScaleCTM(to.CGContext, wide / w, wide / w)
  page.drawWithBoxToContext($.kPDFDisplayBoxCropBox, to.CGContext)
  $.NSGraphicsContext.restoreGraphicsState
  const jpeg = map.representationUsingTypeProperties($.NSBitmapImageFileTypeJPEG, $({ NSImageCompressionFactor: 0.8 }))
  if (!jpeg.writeToFileAtomically(out, true)) throw new Error("it can't be written")
  return "image/jpeg"
}
