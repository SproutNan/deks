import AppKit

// A vector rendition of the on-screen label for Finder.
let image = NSImage(size: NSSize(width: 512, height: 512))
image.lockFocus()
let background = NSBezierPath(roundedRect: NSRect(x: 44, y: 44, width: 424, height: 424),
                              xRadius: 99, yRadius: 99)
NSGradient(starting: NSColor(srgbRed: 0.27, green: 0.37, blue: 0.62, alpha: 1),
           ending: NSColor(srgbRed: 0.06, green: 0.08, blue: 0.16, alpha: 1))!
    .draw(in: background, angle: -75)
let display = NSBezierPath(roundedRect: NSRect(x: 116, y: 173, width: 280, height: 206),
                           xRadius: 25, yRadius: 25)
display.lineWidth = 16
NSColor.white.withAlphaComponent(0.85).setStroke()
display.stroke()
NSColor.white.setFill()
NSBezierPath(roundedRect: NSRect(x: 147, y: 128, width: 218, height: 90),
             xRadius: 45, yRadius: 45).fill()
NSColor(srgbRed: 0.05, green: 0.71, blue: 0.6, alpha: 1).setFill()
NSBezierPath(ovalIn: NSRect(x: 176, y: 153, width: 40, height: 40)).fill()
NSColor(srgbRed: 0.1, green: 0.15, blue: 0.28, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 237, y: 162, width: 96, height: 22),
             xRadius: 11, yRadius: 11).fill()
image.unlockFocus()
let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
let png = bitmap.representation(using: .png, properties: [:])!
func length(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
let header = Data("icns".utf8) + length(png.count + 16)
let chunk = Data((bitmap.pixelsWide == 1024 ? "ic10" : "ic09").utf8) + length(png.count + 8)
try (header + chunk + png).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
