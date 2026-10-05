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
    var hills: [Hill] = []
}

/// A rolling hill silhouette, painted back to front.
struct Hill {
    let color: UInt32
    let base: Double      // ridge height, fraction from the bottom
    let amp: Double       // in pts
    let freq: Double      // waves across the width
    let light: UInt32     // sunlit ridge tint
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

    // 3. Rolling hills, each softly lit along its ridge and slightly blurred with distance.
    for (i, hill) in p.hills.enumerated() {
        let cg2 = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let path = CGMutablePath()
        let phase = rng.range(0, 6.28), phase2 = rng.range(0, 6.28)
        path.move(to: CGPoint(x: 0, y: 0))
        var x = 0.0
        while x <= Double(W) {
            let u = x / Double(W)
            let y = hill.base * Double(H) + sin(u * hill.freq * 6.28 + phase) * hill.amp + sin(u * hill.freq * 2.3 * 6.28 + phase2) * hill.amp * 0.35
            path.addLine(to: CGPoint(x: x, y: y))
            x += 6
        }
        path.addLine(to: CGPoint(x: Double(W), y: 0))
        path.closeSubpath()
        cg2.addPath(path)
        cg2.clip()
        let ridgeTop = hill.base * Double(H) + hill.amp * 1.4
        let g = CGGradient(colorsSpace: cs, colors: [color(hill.light), color(hill.color)] as CFArray, locations: [0, 1])!
        cg2.drawLinearGradient(g, start: CGPoint(x: 0, y: ridgeTop), end: CGPoint(x: 0, y: ridgeTop - 220), options: [.drawsAfterEndLocation])
        let layer = CIImage(cgImage: cg2.makeImage()!).clampedToExtent()
            .applyingGaussianBlur(sigma: Double(p.hills.count - i) * 1.6 + 0.6).cropped(to: extent)
        img = layer.applyingFilter("CISourceOverCompositing", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: extent)
    }

    // 4. Brush texture: streaky noise, soft-light blended.
    let streak = CIFilter.randomGenerator().outputImage!
        .transformed(by: CGAffineTransform(scaleX: 3, y: 3))
        .clampedToExtent()
        .applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: 40, kCIInputAngleKey: 0.12])
        .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.4])
        .cropped(to: extent)
    let streakSoft = streak.applyingFilter("CIColorMatrix", parameters: [
        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.1)])
    img = streakSoft.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: extent)

    // 5. Film grain.
    let grain = CIFilter.randomGenerator().outputImage!
        .transformed(by: CGAffineTransform(translationX: CGFloat(p.seed % 500), y: 0))
        .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(p.grain))])
        .cropped(to: extent)
    img = grain.applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: extent)

    return ctx.createCGImage(img, from: extent)!
}

let plates: [Plate] = [
    // Butter sunrise: cream, sun, blossom and haze. Hero banners and light surfaces.
    Plate(name: "sky-butter",
          sky: [(0, 0xBCD6F0), (0.45, 0xF6D9E4), (0.78, 0xFFE9B0), (1, 0xFFF4D6)],
          blobs: [0xF7B8CF, 0xFFD966, 0xB7D3EE, 0xFFF1C9], cloud: 0xFFFDF4, shade: 0xE9C9D6, cloudAmount: 0.78, horizon: 0.6, grain: 0.06, seed: 11),
    // Rolling meadow at golden hour: the welcome screen and onboarding desktop.
    Plate(name: "meadow-hills",
          sky: [(0, 0x9EC6EC), (0.4, 0xD9E6F2), (0.62, 0xFFE7B8), (0.75, 0xFFD98A), (1, 0xFFD98A)],
          blobs: [0xFFE08A, 0xF7C2D4, 0xBFD9F2, 0xFFF3CF], cloud: 0xFFFDF6, shade: 0xC9D7E8, cloudAmount: 0.7, horizon: 0.42, grain: 0.07, seed: 53,
          hills: [Hill(color: 0x8FBF7A, base: 0.36, amp: 34, freq: 1.2, light: 0xCFE3A6),
                  Hill(color: 0x4FA864, base: 0.25, amp: 46, freq: 0.9, light: 0x9CD07E),
                  Hill(color: 0x2E8A4E, base: 0.12, amp: 40, freq: 1.4, light: 0x6CBF6A)]),
    // Haze: cool sky blue and cream for quieter surfaces.
    Plate(name: "sky-haze",
          sky: [(0, 0xA9C8EA), (0.5, 0xD8E6F4), (0.85, 0xFBF3DA), (1, 0xFFF6DE)],
          blobs: [0xB7D3EE, 0xFFF0C2, 0xDCE9F7, 0xF9DCE6], cloud: 0xFFFFFA, shade: 0xBFD1E6, cloudAmount: 0.7, horizon: 0.55, grain: 0.06, seed: 37),
    // Blossom hills: pink dusk over soft green. Paywall and celebrations.
    Plate(name: "blossom-hills",
          sky: [(0, 0xF4B6CB), (0.45, 0xF9D1C4), (0.7, 0xFFE3A8), (1, 0xFFE3A8)],
          blobs: [0xF7B8CF, 0xFFD27A, 0xF9C7D8, 0xB7D3EE], cloud: 0xFFF6F2, shade: 0xE7A9C0, cloudAmount: 0.6, horizon: 0.45, grain: 0.07, seed: 71,
          hills: [Hill(color: 0xA9C98A, base: 0.32, amp: 30, freq: 1.0, light: 0xE3E7A6),
                  Hill(color: 0x63AE6E, base: 0.2, amp: 42, freq: 1.3, light: 0xB2D68A),
                  Hill(color: 0x3B8F57, base: 0.09, amp: 36, freq: 0.8, light: 0x7FC678)]),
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
