// Draws the app icon: Aurora's mark (`Shared/AuroraMark.swift`) on black, with
// its lights glowing behind it.
//
//     swiftc -parse-as-library scripts/app_icons/make_icons.swift Shared/AuroraMark.swift -o /tmp/make_icons
//     /tmp/make_icons
//
// Run from the repository root. The mark is the app's own view, rendered here,
// so the icon and the mark in the app can't drift apart. Writes the icon (and
// its tinted form) and docs/logo.png for the README.
//
// Output is 1024×1024 and opaque (App Store icons can't have alpha); iOS rounds
// the corners itself.

import AppKit
import CoreGraphics
import Foundation
import SwiftUI

let side: CGFloat = 1024
let assets = URL(fileURLWithPath: "Aurora/Assets.xcassets")

/// A context with a top-left origin, like UIKit.
func canvas(alpha: Bool = false, side: CGFloat = side, _ draw: (CGContext) -> Void) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let info = alpha ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast
    let ctx = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: info.rawValue)!
    ctx.translateBy(x: 0, y: side)
    ctx.scaleBy(x: 1, y: -1)
    draw(ctx)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

// MARK: - Icons

extension Color {
    init(_ hex: UInt32, _ alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
}

/// The icon's size in points. The system serif thins its strokes as it grows,
/// so the icon is laid out small, where they're sturdy, and rendered up.
let points: CGFloat = 64

struct IconView: View {
    let isTinted: Bool

    var body: some View {
        let lights = isTinted ? [Color(0x8C8C8C), Color(0xB4B4B4), Color(0x8C8C8C)] : AuroraMark.aurora
        let mark = AuroraMark(ink: isTinted ? .white : Color(0xF5F5F7), lights: lights)
            .frame(width: points * 0.66, height: points * 0.66)
        ZStack {
            Color.black
            Ellipse()
                .fill(LinearGradient(colors: lights, startPoint: .leading, endPoint: .trailing))
                .frame(width: points * 0.66, height: points * 0.2)
                .blur(radius: points * 0.09)
                .opacity(isTinted ? 0.25 : 0.6)
                .offset(y: points * 0.21)
            mark
        }
        .frame(width: points, height: points)
    }
}

/// The icon, opaque.
@MainActor func icon(isTinted: Bool) -> Data {
    let renderer = ImageRenderer(content: IconView(isTinted: isTinted))
    renderer.scale = side / points
    let image = renderer.cgImage!
    return canvas { ctx in
        ctx.translateBy(x: 0, y: side); ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    }
}

// MARK: - Writing

func contents(_ images: [String]) -> String {
    """
    {
      "images" : [
    \(images.joined(separator: ",\n"))
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }

    """
}

func appIcon(_ file: String, appearance: String? = nil) -> String {
    let appearances = appearance.map {
        """
              "appearances" : [
                {
                  "appearance" : "luminosity",
                  "value" : "\($0)"
                }
              ],

        """
    } ?? ""
    return """
        {
    \(appearances)      "filename" : "\(file)",
          "idiom" : "universal",
          "platform" : "ios",
          "size" : "1024x1024"
        }
    """
}

func write(_ files: [String: Data], to set: String, contents json: String) throws {
    let dir = assets.appendingPathComponent(set)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (name, data) in files { try data.write(to: dir.appendingPathComponent(name)) }
    try json.write(to: dir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
}

@main
enum MakeIcons {
    @MainActor static func main() throws {
        let plain = icon(isTinted: false)
        try write(["aurora_icon.png": plain, "aurora_icon_tinted.png": icon(isTinted: true)],
                  to: "AppIcon.appiconset",
                  contents: contents([appIcon("aurora_icon.png"),
                                      appIcon("aurora_icon_tinted.png", appearance: "tinted")]))
        print("wrote AppIcon")

        // The README's logo: the icon at half size, its corners rounded as iOS rounds them.
        let logo = canvas(alpha: true, side: 512) { ctx in
            let rect = CGRect(x: 0, y: 0, width: 512, height: 512)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 512 * 0.2237, cornerHeight: 512 * 0.2237, transform: nil))
            ctx.clip()
            // Images draw bottom-up; undo the canvas's flip for this one.
            ctx.translateBy(x: 0, y: 512); ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .high
            ctx.draw(NSBitmapImageRep(data: plain)!.cgImage!, in: rect)
        }
        try logo.write(to: URL(fileURLWithPath: "docs/logo.png"))
        print("wrote docs/logo.png")
    }
}
