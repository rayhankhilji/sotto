// Asset cutter: crop a region from the brand board and (optionally) remove the flat background
// by flood-filling from the crop's edges, so enclosed light areas (faces, shirts) stay opaque.
// usage: cutout <board> <out.png> x y w h [keep|cut] [scale]
import AppKit

let a = CommandLine.arguments
let img = NSImage(contentsOfFile: a[1])!
var full = CGRect(origin: .zero, size: img.size)
let src = img.cgImage(forProposedRect: &full, context: nil, hints: nil)!
let rect = CGRect(x: Double(a[3])!, y: Double(a[4])!, width: Double(a[5])!, height: Double(a[6])!)
let mode = a.count > 7 ? a[7] : "cut"
let scale = a.count > 8 ? Int(a[8])! : 2
let crop = src.cropping(to: rect)!
let w = crop.width, h = crop.height
var px = [UInt8](repeating: 0, count: w * h * 4)
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))

if mode == "cut" {
    // Background = median of border pixels.
    var border: [(Int, Int, Int)] = []
    for x in 0..<w { for y in [0, h - 1] { let i = (y * w + x) * 4; border.append((Int(px[i]), Int(px[i+1]), Int(px[i+2]))) } }
    for y in 0..<h { for x in [0, w - 1] { let i = (y * w + x) * 4; border.append((Int(px[i]), Int(px[i+1]), Int(px[i+2]))) } }
    func med(_ k: (Int,Int,Int)) -> Int { 0 }
    let rs = border.map { $0.0 }.sorted(), gs = border.map { $0.1 }.sorted(), bs = border.map { $0.2 }.sorted()
    let bg = (rs[rs.count/2], gs[gs.count/2], bs[bs.count/2])
    func dist(_ i: Int) -> Int { abs(Int(px[i]) - bg.0) + abs(Int(px[i+1]) - bg.1) + abs(Int(px[i+2]) - bg.2) }
    let tol = 40
    var visited = [Bool](repeating: false, count: w * h)
    var stack: [Int] = []
    for x in 0..<w { stack.append(x); stack.append((h - 1) * w + x) }
    for y in 0..<h { stack.append(y * w); stack.append(y * w + w - 1) }
    var alpha = [UInt8](repeating: 255, count: w * h)
    while let p = stack.popLast() {
        if visited[p] { continue }
        visited[p] = true
        let d = dist(p * 4)
        if d > tol { continue }
        // Soft edge: near-background fully clear, transitional pixels partially.
        alpha[p] = d < 14 ? 0 : UInt8(min(255, (d - 14) * 255 / (tol - 14)))
        let x = p % w, y = p / w
        if x > 0 { stack.append(p - 1) }
        if x < w - 1 { stack.append(p + 1) }
        if y > 0 { stack.append(p - w) }
        if y < h - 1 { stack.append(p + w) }
    }
    for p in 0..<(w * h) where alpha[p] < 255 {
        let i = p * 4, al = Double(alpha[p]) / 255
        // Un-mix the background from semi-transparent edge pixels, then premultiply.
        for c in 0..<3 {
            let bgc = Double([bg.0, bg.1, bg.2][c])
            let v = al > 0.05 ? (Double(px[i + c]) - bgc * (1 - al)) / al : 0
            px[i + c] = UInt8(max(0, min(255, v * al)))
        }
        px[i + 3] = alpha[p]
    }
}

let out = ctx.makeImage()!
// Upscale with high-quality interpolation so it stays crisp-ish on Retina.
let W = w * scale, H = h * scale
let up = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
up.interpolationQuality = .high
up.draw(out, in: CGRect(x: 0, y: 0, width: W, height: H))
let rep = NSBitmapImageRep(cgImage: up.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
