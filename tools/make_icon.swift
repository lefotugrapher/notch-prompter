// Draws the Notch Prompter app icon (1024x1024 PNG). Usage: swift make_icon.swift out.png
import AppKit
let S: CGFloat = 1024
let img = NSImage(size: NSSize(width: S, height: S))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
// macOS squircle-ish background with margin
let r = NSRect(x: 100, y: 100, width: 824, height: 824)
let bg = NSBezierPath(roundedRect: r, xRadius: 185, yRadius: 185)
ctx.saveGState(); bg.addClip()
NSGradient(colors: [NSColor(calibratedRed: 0.13, green: 0.13, blue: 0.15, alpha: 1), NSColor(calibratedRed: 0.03, green: 0.03, blue: 0.04, alpha: 1)])!.draw(in: r, angle: -90)
// screen glow
NSGradient(colors: [NSColor(calibratedRed: 0.95, green: 0.65, blue: 0.23, alpha: 0.22), .clear])!.draw(in: NSRect(x: 100, y: 100, width: 824, height: 520), relativeCenterPosition: NSPoint(x: 0, y: -0.6))
ctx.restoreGState()
// the notch, hanging from the top edge
let notch = NSBezierPath()
let nx: CGFloat = 352, nw: CGFloat = 320, top: CGFloat = 924, nh: CGFloat = 96, c: CGFloat = 40
notch.move(to: NSPoint(x: nx - 26, y: top))
notch.line(to: NSPoint(x: nx + nw + 26, y: top))
notch.curve(to: NSPoint(x: nx + nw, y: top - 26), controlPoint1: NSPoint(x: nx + nw, y: top), controlPoint2: NSPoint(x: nx + nw, y: top))
notch.line(to: NSPoint(x: nx + nw, y: top - nh + c))
notch.curve(to: NSPoint(x: nx + nw - c, y: top - nh), controlPoint1: NSPoint(x: nx + nw, y: top - nh), controlPoint2: NSPoint(x: nx + nw, y: top - nh))
notch.line(to: NSPoint(x: nx + c, y: top - nh))
notch.curve(to: NSPoint(x: nx, y: top - nh + c), controlPoint1: NSPoint(x: nx, y: top - nh), controlPoint2: NSPoint(x: nx, y: top - nh))
notch.line(to: NSPoint(x: nx, y: top - 26))
notch.curve(to: NSPoint(x: nx - 26, y: top), controlPoint1: NSPoint(x: nx, y: top), controlPoint2: NSPoint(x: nx, y: top))
NSColor.black.setFill(); notch.fill()
// camera dot in the notch
NSColor(calibratedWhite: 0.18, alpha: 1).setFill()
NSBezierPath(ovalIn: NSRect(x: 497, y: 860, width: 30, height: 30)).fill()
NSColor(calibratedRed: 0.25, green: 0.35, blue: 0.55, alpha: 1).setFill()
NSBezierPath(ovalIn: NSRect(x: 505, y: 868, width: 14, height: 14)).fill()
// script lines: dim, bright current (half spoken), dim
func bar(_ y: CGFloat, _ x0: CGFloat, _ w: CGFloat, _ h: CGFloat, _ col: NSColor) {
    col.setFill(); NSBezierPath(roundedRect: NSRect(x: x0, y: y, width: w, height: h), xRadius: h / 2, yRadius: h / 2).fill()
}
bar(740, 300, 424, 26, NSColor(calibratedWhite: 1, alpha: 0.16))
bar(686, 260, 504, 26, NSColor(calibratedWhite: 1, alpha: 0.26))
bar(590, 200, 290, 58, NSColor(calibratedWhite: 1, alpha: 1))                    // spoken part
bar(590, 510, 314, 58, NSColor(calibratedWhite: 1, alpha: 0.42))                 // not yet
bar(500, 250, 524, 30, NSColor(calibratedRed: 0.95, green: 0.65, blue: 0.23, alpha: 0.95))
bar(444, 290, 444, 26, NSColor(calibratedWhite: 1, alpha: 0.3))
bar(394, 330, 364, 26, NSColor(calibratedWhite: 1, alpha: 0.18))
// mic / listening dot
NSColor(calibratedRed: 1, green: 0.27, blue: 0.27, alpha: 1).setFill()
NSBezierPath(ovalIn: NSRect(x: 470, y: 218, width: 84, height: 84)).fill()
NSColor(calibratedRed: 1, green: 0.27, blue: 0.27, alpha: 0.25).setFill()
NSBezierPath(ovalIn: NSRect(x: 440, y: 188, width: 144, height: 144)).fill()
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
