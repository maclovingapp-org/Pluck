// Renders Pluck's app icon and menu-bar glyphs.
// Usage: swift script/assets/render_icons.swift <resources-dir>   (normally Pluck/Resources)
//
// The app icon is a text selection, the thing Pluck acts on: a highlighted run of text between its two
// handles, on Pluck's purple. Everything is drawn here. The background is a gradient in icon.json (a deeper purple in dark mode); the
// highlight and the handles are separate 1024 x 1024 layers, so macOS can make the dark, clear and tinted
// versions itself. The classic sizes in AppIcon.appiconset are Icon Composer's render of the same document.
import AppKit
import CoreGraphics

let resourcesDirectory = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let outputDirectory = resourcesDirectory.appending(path: "Assets.xcassets")
let iconBundle = resourcesDirectory.appending(path: "AppIcon.icon")
let fileManager = FileManager.default

func roundedRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

// MARK: - App icon

func srgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// The mark on the 1024-point canvas (y down). It is point-symmetric about the centre: the start handle's
/// knob sits above the highlight, the end handle's knob below it.
enum Mark {
    static let highlight = CGRect(x: 226, y: 396, width: 572, height: 232)
    static let barWidth: CGFloat = 46
    static let knobRadius: CGFloat = 58
    /// From the highlight's edge to the knob's centre.
    static let knobOffset: CGFloat = 82

    static var startBar: CGRect {
        CGRect(x: highlight.minX - barWidth, y: highlight.minY - knobOffset, width: barWidth, height: highlight.height + knobOffset)
    }
    static var endBar: CGRect { CGRect(x: highlight.maxX, y: highlight.minY, width: barWidth, height: highlight.height + knobOffset) }
    static var startKnob: CGPoint { CGPoint(x: startBar.midX, y: startBar.minY) }
    static var endKnob: CGPoint { CGPoint(x: endBar.midX, y: endBar.maxY) }

    static func handle(bar: CGRect, knob: CGPoint) -> CGPath {
        let circle = CGPath(ellipseIn: CGRect(x: knob.x - knobRadius, y: knob.y - knobRadius, width: knobRadius * 2, height: knobRadius * 2), transform: nil)
        return roundedRect(bar, radius: 6).union(circle)
    }
}

func drawLayer(_ name: String, _ draw: (CGContext) -> Void) throws {
    let size = 1024
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.translateBy(x: 0, y: CGFloat(size))
    context.scaleBy(x: 1, y: -1)
    draw(context)
    let rep = NSBitmapImageRep(cgImage: context.makeImage()!)
    try rep.representation(using: .png, properties: [:])!.write(to: iconBundle.appending(path: "Assets/\(name)"))
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: locations)!
}

try? fileManager.removeItem(at: iconBundle.appending(path: "Assets"))
try fileManager.createDirectory(at: iconBundle.appending(path: "Assets"), withIntermediateDirectories: true)

// The highlight lies in the surface: a pale wash with a soft shade under its top edge and a thin lit lower edge.
try drawLayer("highlight.png") { context in
    let rect = Mark.highlight
    context.clip(to: rect)
    context.drawLinearGradient(gradient([srgb(0xAD9EFF), srgb(0xB5A8FF)], [0, 1]),
                               start: CGPoint(x: 0, y: rect.minY), end: CGPoint(x: 0, y: rect.maxY), options: [])
    context.drawLinearGradient(gradient([srgb(0x3A1FB8, 0.15), srgb(0x3A1FB8, 0)], [0, 1]),
                               start: CGPoint(x: 0, y: rect.minY), end: CGPoint(x: 0, y: rect.minY + 26), options: [])
    context.setFillColor(srgb(0xFFFFFF, 0.35))
    context.fill(CGRect(x: rect.minX, y: rect.maxY - 3, width: rect.width, height: 3))
}

// The handles stand on the surface: white, lit from above, with a short soft shadow.
try drawLayer("handles.png") { context in
    for (bar, knob) in [(Mark.startBar, Mark.startKnob), (Mark.endBar, Mark.endKnob)] {
        let path = Mark.handle(bar: bar, knob: knob)
        context.saveGState()
        // Shadow offsets ignore the flipped transform, so down is negative.
        context.setShadow(offset: CGSize(width: 0, height: -8), blur: 22, color: srgb(0x2A1290, 0.32))
        context.addPath(path)
        context.setFillColor(srgb(0xFFFFFF))
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(path)
        context.clip()
        // The same faint shade low on each knob and each bar, so both handles match.
        for (top, bottom) in [(bar.minY, bar.maxY), (knob.y - Mark.knobRadius, knob.y + Mark.knobRadius)] {
            let isKnob = bottom - top == Mark.knobRadius * 2
            context.saveGState()
            if isKnob {
                context.addEllipse(in: CGRect(x: knob.x - Mark.knobRadius, y: top, width: Mark.knobRadius * 2, height: Mark.knobRadius * 2))
                context.clip()
                context.setFillColor(srgb(0xFFFFFF))
                context.fill(bar.insetBy(dx: -Mark.knobRadius, dy: -Mark.knobRadius))
            }
            context.drawLinearGradient(gradient([srgb(0xE4DDFF, 0), srgb(0xE4DDFF, isKnob ? 0.75 : 0.5)], [0.45, 1]),
                                       start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: bottom), options: [])
            context.restoreGState()
        }
        context.restoreGState()
    }
}

let iconJSON = """
{
  "fill-specializations" : [
    { "value" : {
      "linear-gradient" : [ "srgb:0.50980,0.39608,1.00000,1.00000", "srgb:0.37255,0.23529,0.92157,1.00000" ],
      "orientation" : { "start" : { "x" : 0.5, "y" : 0 }, "stop" : { "x" : 0.5, "y" : 1 } }
    } },
    { "appearance" : "dark", "value" : {
      "linear-gradient" : [ "srgb:0.34510,0.23529,0.83137,1.00000", "srgb:0.20784,0.10980,0.56863,1.00000" ],
      "orientation" : { "start" : { "x" : 0.5, "y" : 0 }, "stop" : { "x" : 0.5, "y" : 1 } }
    } }
  ],
  "groups" : [
    {
      "layers" : [ { "glass" : false, "image-name" : "handles.png", "name" : "handles" } ],
      "shadow" : { "kind" : "none", "opacity" : 0 },
      "specular" : false,
      "translucency" : { "enabled" : false, "value" : 0 }
    },
    {
      "layers" : [ { "glass" : false, "image-name" : "highlight.png", "name" : "highlight" } ],
      "shadow" : { "kind" : "none", "opacity" : 0 },
      "specular" : false,
      "translucency" : { "enabled" : false, "value" : 0 }
    }
  ],
  "supported-platforms" : { "squares" : [ "macOS" ] }
}

"""
try iconJSON.write(to: iconBundle.appending(path: "icon.json"), atomically: true, encoding: .utf8)

func renderIconComposerImage(size: Int) throws -> CGImage {
    let output = fileManager.temporaryDirectory.appending(path: "pluck-icon-\(UUID().uuidString).png")
    defer { try? fileManager.removeItem(at: output) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool")
    process.arguments = [iconBundle.path, "--export-image", "--output-file", output.path, "--platform", "macOS",
                         "--rendition", "Default", "--width", "\(size)", "--height", "\(size)", "--scale", "1"]
    process.standardOutput = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    // Read the bytes now: the image decodes lazily, after the temporary file is gone.
    guard process.terminationStatus == 0, let data = try? Data(contentsOf: output),
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
        fatalError("ictool could not render \(iconBundle.path)")
    }
    return image
}

/// A classic macOS icon: the rounded square at 824/1024 of the canvas with a soft shadow.
func renderClassicPNG(size: Int, body: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    let scale = CGFloat(size) / 1024
    context.interpolationQuality = .high
    context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 24 * scale,
                      color: NSColor.black.withAlphaComponent(0.28).cgColor)
    context.draw(body, in: CGRect(x: 100 * scale, y: 100 * scale, width: 824 * scale, height: 824 * scale))
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

let iconSet = outputDirectory.appending(path: "AppIcon.appiconset")
try fileManager.createDirectory(at: iconSet, withIntermediateDirectories: true)
let renderedBody = try renderIconComposerImage(size: 1024)
for size in [16, 32, 64, 128, 256, 512, 1024] {
    try renderClassicPNG(size: size, body: renderedBody, to: iconSet.appending(path: "icon_\(size).png"))
}

// MARK: - Menu-bar glyphs (template PDFs, 18 × 18 pt)

enum GlyphVariant { case normal, paused, attention }

func renderGlyph(_ variant: GlyphVariant, to url: URL) {
    var box = CGRect(x: 0, y: 0, width: 18, height: 18)
    let context = CGContext(url as CFURL, mediaBox: &box, nil)!
    context.beginPDFPage(nil)
    context.translateBy(x: 0, y: 18)
    context.scaleBy(x: 1, y: -1)
    context.setFillColor(NSColor.black.cgColor)
    // The app icon's mark: a highlighted run of text between its two handles. One colour only, so the
    // highlight is a lighter tone of it. Edges sit on half points to stay sharp on Retina displays.
    // Paused is dimmed, like an inactive menu extra.
    let dimming: CGFloat = variant == .paused ? 0.45 : 1
    // The attention badge covers the corner, with a clear gap around it so it doesn't read as a third knob.
    let badge = CGRect(x: 11.5, y: 0.5, width: 6, height: 6)
    if variant == .attention {
        context.addRect(box)
        context.addEllipse(in: badge.insetBy(dx: -1.25, dy: -1.25))
        context.clip(using: .evenOdd)
    }
    context.setAlpha(0.4 * dimming)
    context.fill(CGRect(x: 2.5, y: 6, width: 13, height: 6))
    context.setAlpha(dimming)
    for (bar, knobY) in [(CGRect(x: 1, y: 3.75, width: 1.5, height: 8.25), 3.75), (CGRect(x: 15.5, y: 6, width: 1.5, height: 8.25), 14.25)] {
        let knob = CGPath(ellipseIn: CGRect(x: bar.midX - 1.75, y: knobY - 1.75, width: 3.5, height: 3.5), transform: nil)
        context.addPath(CGPath(rect: bar, transform: nil).union(knob))
        context.fillPath()
    }
    if variant == .attention {
        context.resetClip()
        context.fillEllipse(in: badge)
    }
    context.endPDFPage()
    context.closePDF()
}

for (name, variant) in [("MenuBarGlyph", GlyphVariant.normal), ("MenuBarGlyphPaused", .paused), ("MenuBarGlyphAttention", .attention)] {
    let set = outputDirectory.appending(path: "\(name).imageset")
    try fileManager.createDirectory(at: set, withIntermediateDirectories: true)
    renderGlyph(variant, to: set.appending(path: "\(name).pdf"))
}
print("Rendered icons into \(resourcesDirectory.path)")
