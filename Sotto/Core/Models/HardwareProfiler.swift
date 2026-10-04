import Foundation

/// What this Mac can comfortably run, and which tier we recommend.
struct HardwareProfile: Equatable {
    var isAppleSilicon: Bool
    var chipName: String
    var memoryGB: Int
    var performanceCores: Int
    var totalCores: Int
    var freeDiskBytes: Int64

    static var current: HardwareProfile {
        HardwareProfile(
            isAppleSilicon: sysctlInt("hw.optional.arm64") == 1,
            chipName: sysctlString("machdep.cpu.brand_string") ?? "Mac",
            memoryGB: Int((sysctlInt64("hw.memsize") ?? 8 << 30) >> 30),
            performanceCores: sysctlInt("hw.perflevel0.physicalcpu") ?? sysctlInt("hw.physicalcpu") ?? 4,
            totalCores: sysctlInt("hw.physicalcpu") ?? 4,
            freeDiskBytes: freeDisk())
    }

    /// Short human chip label: "Apple M2 Pro" or "Intel Core i5".
    var shortChip: String {
        if isAppleSilicon { return chipName }
        if let r = chipName.range(of: #"Core\(TM\) i\d"#, options: .regularExpression) {
            return "Intel " + chipName[r].replacingOccurrences(of: "(TM)", with: "")
        }
        return "Intel Mac"
    }

    /// Threads for inference: performance cores, capped so the UI stays smooth.
    var inferenceThreads: Int { max(2, min(8, isAppleSilicon ? performanceCores : totalCores)) }

    /// Intel iGPUs are slower than AVX2 for ggml, so GPU offload is Apple Silicon only.
    var useGPU: Bool { isAppleSilicon }
}

struct Recommendation: Equatable {
    let tier: ModelTier.ID
    let reason: String
}

enum HardwareProfiler {
    static func recommend(for p: HardwareProfile) -> Recommendation {
        let chip = p.shortChip
        if !p.isAppleSilicon {
            return Recommendation(tier: .light, reason: "Your \(chip) with \(p.memoryGB) GB runs Light the fastest. Bigger models would make you wait.")
        }
        let isPro = p.performanceCores >= 6 || p.chipName.contains("Pro") || p.chipName.contains("Max") || p.chipName.contains("Ultra")
        if p.memoryGB >= 24 || (isPro && p.memoryGB >= 16) {
            return Recommendation(tier: .studio, reason: "Your \(chip) with \(p.memoryGB) GB has room for Studio, our most accurate models.")
        }
        if p.memoryGB >= 8 {
            return Recommendation(tier: .balanced, reason: "Your \(chip) with \(p.memoryGB) GB handles Balanced with near-instant results.")
        }
        return Recommendation(tier: .light, reason: "With \(p.memoryGB) GB of memory, Light keeps everything else on your Mac fast.")
    }

    /// Whether a tier is a sensible choice at all on this machine (disk + memory).
    static func fits(_ tier: ModelTier, on p: HardwareProfile) -> Bool {
        p.memoryGB >= tier.minimumRAMGB && p.freeDiskBytes > tier.totalBytes + 500_000_000
    }
}

private func sysctlInt(_ name: String) -> Int? {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
}

private func sysctlInt64(_ name: String) -> Int64? {
    var value: Int64 = 0
    var size = MemoryLayout<Int64>.size
    return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
}

private func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buf = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
    return String(cString: buf).trimmingCharacters(in: .whitespaces)
}

private func freeDisk() -> Int64 {
    let values = try? URL(fileURLWithPath: NSHomeDirectory())
        .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    return values?.volumeAvailableCapacityForImportantUsage ?? 0
}
