import AppKit
import UniformTypeIdentifiers
import Observation

/// The user's profile photo, stored locally as a 512px square PNG in Application Support.
@MainActor @Observable
final class AvatarStore {
    private(set) var image: NSImage?

    private var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sotto", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("avatar.png")
    }

    init() { image = NSImage(contentsOf: url) }

    /// Opens a picker, centre-crops to a square, and saves.
    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.prompt = "Use photo"
        panel.message = "Choose a profile photo"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let picked = panel.url, let source = NSImage(contentsOf: picked) else { return }
        set(source)
    }

    func set(_ source: NSImage) {
        guard let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let side = min(cg.width, cg.height)
        let crop = CGRect(x: (cg.width - side) / 2, y: (cg.height - side) / 2, width: side, height: side)
        guard let square = cg.cropping(to: crop) else { return }
        let out = 512
        guard let ctx = CGContext(data: nil, width: out, height: out, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.interpolationQuality = .high
        ctx.draw(square, in: CGRect(x: 0, y: 0, width: out, height: out))
        guard let scaled = ctx.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: scaled)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        image = NSImage(cgImage: scaled, size: NSSize(width: out, height: out))
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
        image = nil
    }
}
