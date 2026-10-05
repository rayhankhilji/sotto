#!/usr/bin/env swift
// Paints Sotto's backdrop art: soft, blurred "painted sky" plates with brush texture and film grain.
// Deterministic (seeded), so the assets are reproducible.
//   swift scripts/art.swift Sotto/Resources/Art
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

struct RNG {
    var state: UInt64
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double((state >> 33) & 0xFFFFFF) / Double(0xFFFFFF)
    }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
}

struct Plate {
    let name: String
    let sky: [(Double, UInt32)]          // vertical gradient stops (0 = top)
    let blobs: [UInt32]                  // colour washes
    let cloud: UInt32                    // cloud tint
    let shade: UInt32                    // cloud underside
    let cloudAmount: Double              // 0…1
    let horizon: Double                  // where clouds gather (0 top … 1 bottom)
    let grain: Double
    let seed: UInt64
}

func color(_ hex: UInt32, _ a: Double = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: CGFloat(a))
}

let W = 1800, H = 1200
let ctx = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
let extent = CGRect(x: 0, y: 0, width: W, height: H)

/// Smooth multi-octave noise from blurred random fields, normalised to roughly 0…1.
func fractalNoise(seed: Double, scales: [(CGFloat, Double)], stretchX: CGFloat = 1.6) -> CIImage {
    var acc: CIImage?
    for (i, (scale, weight)) in scales.enumerated() {
        let rnd = CIFilter.randomGenerator().outputImage!
            .transformed(by: CGAffineTransform(translationX: CGFloat(seed * 97 + Double(i) * 311), y: CGFloat(seed * 53)))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
            .transformed(by: CGAffineTransform(scaleX: scale * stretchX, y: scale))
            .clampedToExtent()
            .applyingGaussianBlur(sigma: Double(scale) * 0.9)
            .cropped(to: extent)
        let weighted = rnd.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: CGFloat(weight), y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: CGFloat(weight), z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(weight), w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
        acc = acc.map { weighted.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: $0]) } ?? weighted
    }
    return acc!.cropped(to: extent)
}

func paint(_ p: Plate) -> CGImage {
    var rng = RNG(state: p.seed)
    // 1. Sky gradient + colour washes, drawn with CoreGraphics.
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let cg = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let grad = CGGradient(colorsSpace: cs, colors: p.sky.map { color($0.1) } as CFArray,
                          locations: p.sky.map { CGFloat(1 - $0.0) })!
    cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: H), options: [])
    for _ in 0..<26 {
        let c = p.blobs[Int(rng.next() * Double(p.blobs.count)) % p.blobs.count]
        let r = rng.range(180, 520)
        let x = rng.range(-0.1, 1.1) * Double(W)
        let y = rng.range(-0.1, 1.1) * Double(H)
        let g = CGGradient(colorsSpace: cs, colors: [color(c, rng.range(0.25, 0.6)), color(c, 0)] as CFArray, locations: [0, 1])!
        cg.saveGState()
        cg.translateBy(x: x, y: y)
        cg.scaleBy(x: rng.range(1.2, 2.4), y: 1)
        cg.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: r, options: [])
        cg.restoreGState()
    }
    var img = CIImage(cgImage: cg.makeImage()!).clampedToExtent().applyingGaussianBlur(sigma: 40).cropped(to: extent)

    // 2. Clouds: fractal noise → soft threshold → tinted, with a horizon-weighted mask.
    if p.cloudAmount > 0 {
        let n = fractalNoise(seed: rng.range(0, 50), scales: [(240, 0.5), (110, 0.32), (44, 0.18)])
        let shaped = n.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 3.2, kCIInputBrightnessKey: -0.18 + p.cloudAmount * 0.2])
            .applyingFilter("CIColorClamp")
        // Vertical mask: clouds gather around the horizon band.
        let mask = CIFilter.linearGradient()
        mask.point0 = CGPoint(x: 0, y: CGFloat(1 - p.horizon) * CGFloat(H) - 420)
        mask.point1 = CGPoint(x: 0, y: CGFloat(1 - p.horizon) * CGFloat(H) + 120)
        mask.color0 = CIColor(red: 0, green: 0, blue: 0)
        mask.color1 = CIColor(red: 1, green: 1, blue: 1)
        let band = mask.outputImage!.cropped(to: extent)
        let alpha = shaped.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: band])
            .clampedToExtent().applyingGaussianBlur(sigma: 10).cropped(to: extent)
        // Shade first (cloud bellies), then the lit tops slightly above: gives the masses volume.
        let shade = CIImage(color: CIColor(cgColor: color(p.shade, 0.55))).cropped(to: extent)
        let shadeMask = alpha.transformed(by: CGAffineTransform(translationX: 0, y: -26)).clampedToExtent()
            .applyingGaussianBlur(sigma: 18).cropped(to: extent)
        img = shade.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: shadeMask])
        let tint = CIImage(color: CIColor(cgColor: color(p.cloud))).cropped(to: extent)
        img = tint.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: alpha])
    }

    // 3. Brush texture: streaky noise, soft-light blended.
    let streak = CIFilter.randomGenerator().outputImage!
        .transformed(by: CGAffineTransform(scaleX: 3, y: 3))
        .clampedToExtent()
        .applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: 40, kCIInputAngleKey: 0.12])
        .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.4])
        .cropped(to: extent)
    let streakSoft = streak.applyingFilter("CIColorMatrix", parameters: [
        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.1)])
    img = streakSoft.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: extent)

    // 4. Film grain.
    let grain = CIFilter.randomGenerator().outputImage!
        .transformed(by: CGAffineTransform(translationX: CGFloat(p.seed % 500), y: 0))
        .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(p.grain))])
        .cropped(to: extent)
    img = grain.applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: extent)

    return ctx.createCGImage(img, from: extent)!
}

let plates: [Plate] = [
    // Soft morning sky: hero banners, light surfaces.
    Plate(name: "sky-morning",
          sky: [(0, 0xB9CBE8), (0.45, 0xD9D2EE), (0.8, 0xF2DCCF), (1, 0xF6E6D8)],
          blobs: [0xC9B8F2, 0xF3C9B4, 0xAFC7EC, 0xFBE7D6], cloud: 0xFBF6F1, shade: 0xC8B9E2, cloudAmount: 0.75, horizon: 0.62, grain: 0.06, seed: 11),
    // Lavender dusk: the onboarding desktop wallpaper.
    Plate(name: "sky-dusk",
          sky: [(0, 0x3B3A86), (0.35, 0x7B6BD0), (0.7, 0xD9A2C4), (1, 0xF4C7A3)],
          blobs: [0x8E7BE6, 0xEFA9B9, 0xF7C59B, 0x5A55B8], cloud: 0xFBE3E4, shade: 0x6E5BB8, cloudAmount: 0.82, horizon: 0.7, grain: 0.07, seed: 23),
    // Quiet meadow haze: greens and cream.
    Plate(name: "sky-meadow",
          sky: [(0, 0xBFD3CF), (0.5, 0xDCE3D2), (0.85, 0xEFE6CF), (1, 0xE4D9BC)],
          blobs: [0xA9C7B4, 0xEADBB8, 0xC6D8E4, 0xF1E4CC], cloud: 0xFAF7EE, shade: 0xB5C4B8, cloudAmount: 0.55, horizon: 0.55, grain: 0.06, seed: 37),
    // Night: deep indigo for dark demo backdrops behind the bar.
    Plate(name: "sky-night",
          sky: [(0, 0x141634), (0.5, 0x2A2766), (0.85, 0x5A4396), (1, 0x8A5A9E)],
          blobs: [0x4B3E9C, 0x7A4E9E, 0x2B3F7A, 0xB86E9A], cloud: 0xB7A3E8, shade: 0x221F55, cloudAmount: 0.35, horizon: 0.8, grain: 0.08, seed: 41),
]

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Sotto/Resources/Art", isDirectory: true)
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for p in plates {
    let image = paint(p)
    let rep = NSBitmapImageRep(cgImage: image)
    let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82])!
    try! data.write(to: out.appendingPathComponent("\(p.name).jpg"))
    print("wrote \(p.name).jpg  \(data.count / 1024) KB")
}
