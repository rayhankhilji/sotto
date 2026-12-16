import Foundation

/// Design's mark "Settle" (design/BRAND.md): a voice line that swings once and settles into a yellow point,
/// and the outlined lowercase wordmark. The geometry is generated from design's SVGs
/// (`Logo.generated.swift`); this parses its path data so SwiftUI and AppKit draw the same shapes.
public enum Logo {
    public struct Point: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    }

    public enum Segment: Equatable, Sendable {
        case move(Point)
        case line(Point)
        case quad(Point, control: Point)
        case cubic(Point, control1: Point, control2: Point)
        case close
    }

    /// Absolute SVG path data: M, L, H, V, Q, C and Z, with implicit repeats. That's all design's files use.
    public static func parse(_ d: String) -> [Segment] {
        var tokens: [String] = []
        var number = ""
        func flush() { if !number.isEmpty { tokens.append(number); number = "" } }
        for ch in d {
            if "MLHVQCZ".contains(ch) {
                flush()
                tokens.append(String(ch))
            } else if ch == " " || ch == "," || ch == "\n" {
                flush()
            } else if ch == "-", !number.isEmpty, number.last != "e" {
                flush()
                number.append(ch)
            } else {
                number.append(ch)
            }
        }
        flush()

        var out: [Segment] = []
        var i = 0
        var command = "M"
        var current = Point(0, 0)
        func next() -> Double {
            defer { i += 1 }
            return Double(tokens[i]) ?? 0
        }
        func point() -> Point { Point(next(), next()) }
        while i < tokens.count {
            if Double(tokens[i]) == nil {
                command = tokens[i]
                i += 1
                if command == "Z" {
                    out.append(.close)
                    continue
                }
            }
            switch command {
            case "M":
                current = point()
                out.append(.move(current))
                command = "L" // further pairs after M are lines
            case "L": current = point(); out.append(.line(current))
            case "H": current = Point(next(), current.y); out.append(.line(current))
            case "V": current = Point(current.x, next()); out.append(.line(current))
            case "Q":
                let c = point()
                current = point()
                out.append(.quad(current, control: c))
            case "C":
                let c1 = point(), c2 = point()
                current = point()
                out.append(.cubic(current, control1: c1, control2: c2))
            default:
                i += 1
            }
        }
        return out
    }

    /// The same path with quadratic curves raised to exact cubics, for drawing APIs that only take cubics
    /// (NSBezierPath).
    public static func cubics(_ d: String) -> [Segment] {
        var current = Point(0, 0)
        var start = Point(0, 0)
        return parse(d).map { segment in
            switch segment {
            case .move(let p):
                current = p
                start = p
                return segment
            case .line(let p), .cubic(let p, _, _):
                current = p
                return segment
            case .quad(let p, let c):
                let c1 = Point(current.x + 2 / 3 * (c.x - current.x), current.y + 2 / 3 * (c.y - current.y))
                let c2 = Point(p.x + 2 / 3 * (c.x - p.x), p.y + 2 / 3 * (c.y - p.y))
                current = p
                return .cubic(p, control1: c1, control2: c2)
            case .close:
                current = start
                return segment
            }
        }
    }
}
