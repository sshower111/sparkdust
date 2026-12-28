// Draws the app icon: a voice that turns into dust. Flat, without any glow.
// Run from the project folder: swift App/Icon/main.swift
import AppKit

let size = 1024.0
let context = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: size, height: size))

/// From blue on the left to gold on the right.
let colors: [(red: Double, green: Double, blue: Double)] = [(47, 98, 255), (143, 176, 255), (255, 226, 176), (255, 166, 61)]

func fill(_ path: CGPath, at x: Double) {
    let position = (x - 232) / (856 - 232) * Double(colors.count - 1)
    let index = min(Int(position), colors.count - 2), share = position - Double(index)
    let from = colors[index], to = colors[index + 1]
    func mix(_ first: Double, _ second: Double) -> Double { (first + (second - first) * share) / 255 }
    context.setFillColor(CGColor(srgbRed: mix(from.red, to.red), green: mix(from.green, to.green), blue: mix(from.blue, to.blue), alpha: 1))
    context.addPath(path)
    context.fillPath()
}

for (x, height) in [(232.0, 150.0), (352, 330), (472, 480)] {
    fill(CGPath(roundedRect: CGRect(x: x - 37, y: (size - height) / 2, width: 74, height: height), cornerWidth: 37, cornerHeight: 37, transform: nil), at: x)
}
// Distances are measured from the top left.
for (x, y, radius) in [(592.0, 372.0, 36.0), (592, 470, 36), (592, 568, 36), (592, 664, 34), (696, 430, 27), (702, 536, 27), (690, 630, 20),
                       (784, 480, 19), (790, 382, 14), (856, 540, 12)] {
    fill(CGPath(ellipseIn: CGRect(x: x - radius, y: size - y - radius, width: 2 * radius, height: 2 * radius), transform: nil), at: x)
}

let picture = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
try picture.write(to: URL(fileURLWithPath: "App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"))
