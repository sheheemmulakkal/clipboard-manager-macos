import Foundation

/// A colour written as text: `#F2B544`, `#FB4`, `#F2B544CC`, `rgb(242, 181, 68)`, `rgba(…)` or `hsl(39, 87%, 61%)`.
public struct ColorValue: Equatable, Sendable {
    public var red: Int
    public var green: Int
    public var blue: Int
    public var alpha: Double

    public init(red: Int, green: Int, blue: Int, alpha: Double = 1) {
        self.red = Self.clamp(red)
        self.green = Self.clamp(green)
        self.blue = Self.clamp(blue)
        self.alpha = min(max(alpha, 0), 1)
    }

    public init?(parsing raw: String) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("#") {
            guard let parsed = Self.parseHex(String(s.dropFirst())) else { return nil }
            self = parsed
        } else if s.hasPrefix("rgb") {
            guard let numbers = Self.numbers(in: s, prefixes: ["rgba(", "rgb("]), numbers.count == 3 || numbers.count == 4,
                  numbers[0...2].allSatisfy({ $0 >= 0 && $0 <= 255 }) else { return nil }
            self.init(red: Int(numbers[0].rounded()), green: Int(numbers[1].rounded()), blue: Int(numbers[2].rounded()),
                      alpha: numbers.count == 4 ? numbers[3] : 1)
        } else if s.hasPrefix("hsl") {
            guard let numbers = Self.numbers(in: s, prefixes: ["hsla(", "hsl("]), numbers.count == 3 || numbers.count == 4,
                  numbers[1] >= 0, numbers[1] <= 100, numbers[2] >= 0, numbers[2] <= 100 else { return nil }
            let (r, g, b) = Self.hslToRGB(h: numbers[0], s: numbers[1] / 100, l: numbers[2] / 100)
            self.init(red: r, green: g, blue: b, alpha: numbers.count == 4 ? numbers[3] : 1)
        } else {
            return nil
        }
    }

    // MARK: Output formats

    public var hex: String {
        let base = String(format: "#%02X%02X%02X", red, green, blue)
        return alpha < 1 ? base + String(format: "%02X", Int((alpha * 255).rounded())) : base
    }

    public var rgbString: String {
        alpha < 1
            ? "rgba(\(red), \(green), \(blue), \(Self.trim(alpha)))"
            : "rgb(\(red), \(green), \(blue))"
    }

    public var hslString: String {
        let (h, s, l) = hsl
        return "hsl(\(h), \(s)%, \(l)%)"
    }

    public var swiftUI: String {
        let parts = [red, green, blue].map { Self.trim(Double($0) / 255, places: 3) }
        let base = "Color(red: \(parts[0]), green: \(parts[1]), blue: \(parts[2])"
        return alpha < 1 ? base + ", opacity: \(Self.trim(alpha)))" : base + ")"
    }

    /// Hue in degrees, saturation and lightness in percent, rounded.
    public var hsl: (Int, Int, Int) {
        let r = Double(red) / 255, g = Double(green) / 255, b = Double(blue) / 255
        let maxC = max(r, g, b), minC = min(r, g, b)
        let l = (maxC + minC) / 2
        let d = maxC - minC
        guard d > 0 else { return (0, 0, Int((l * 100).rounded())) }
        let s = d / (1 - abs(2 * l - 1))
        var h: Double
        switch maxC {
        case r: h = ((g - b) / d).truncatingRemainder(dividingBy: 6)
        case g: h = (b - r) / d + 2
        default: h = (r - g) / d + 4
        }
        h *= 60
        if h < 0 { h += 360 }
        return (Int(h.rounded()) % 360, Int((s * 100).rounded()), Int((l * 100).rounded()))
    }

    /// Relative luminance, for choosing readable text over the swatch.
    public var isLight: Bool {
        (0.299 * Double(red) + 0.587 * Double(green) + 0.114 * Double(blue)) / 255 > 0.6
    }

    // MARK: Parsing helpers

    private static func parseHex(_ h: String) -> ColorValue? {
        guard h.allSatisfy(\.isHexDigit) else { return nil }
        let expanded: String
        switch h.count {
        case 3, 4: expanded = h.map { "\($0)\($0)" }.joined()
        case 6, 8: expanded = h
        default: return nil
        }
        guard let value = UInt64(expanded, radix: 16) else { return nil }
        if expanded.count == 8 {
            return ColorValue(red: Int((value >> 24) & 0xFF), green: Int((value >> 16) & 0xFF),
                              blue: Int((value >> 8) & 0xFF), alpha: Double(value & 0xFF) / 255)
        }
        return ColorValue(red: Int((value >> 16) & 0xFF), green: Int((value >> 8) & 0xFF), blue: Int(value & 0xFF))
    }

    private static func numbers(in s: String, prefixes: [String]) -> [Double]? {
        guard let prefix = prefixes.first(where: { s.hasPrefix($0) }), s.hasSuffix(")") else { return nil }
        let inner = s.dropFirst(prefix.count).dropLast()
        let parts = inner.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" }).map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: "% "))
        }.filter { !$0.isEmpty }
        let values = parts.compactMap(Double.init)
        return values.count == parts.count ? values : nil
    }

    private static func hslToRGB(h: Double, s: Double, l: Double) -> (Int, Int, Int) {
        let c = (1 - abs(2 * l - 1)) * s
        let hp = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
        let (r1, g1, b1): (Double, Double, Double)
        switch hp {
        case 0..<1: (r1, g1, b1) = (c, x, 0)
        case 1..<2: (r1, g1, b1) = (x, c, 0)
        case 2..<3: (r1, g1, b1) = (0, c, x)
        case 3..<4: (r1, g1, b1) = (0, x, c)
        case 4..<5: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        let m = l - c / 2
        return (Int(((r1 + m) * 255).rounded()), Int(((g1 + m) * 255).rounded()), Int(((b1 + m) * 255).rounded()))
    }

    private static func clamp(_ v: Int) -> Int { min(max(v, 0), 255) }

    private static func trim(_ v: Double, places: Int = 2) -> String {
        var s = String(format: "%.\(places)f", v)
        while s.contains("."), s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }
}
