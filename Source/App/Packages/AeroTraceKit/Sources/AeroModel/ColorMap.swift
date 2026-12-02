import Foundation

/// The colour maps of a results colouring (`Documentation/reports/app-results.md`, section 3.4). One function gives the
/// colours of the GPU's table and of the legend, so the legend shows exactly the surface's colours. Colours are sRGB
/// components 0…1. Display only: a map turns the core's values into colours and nothing else.
public enum ColorMap: String, CaseIterable, Identifiable, Sendable {
    /// Moreland's diverging map (2009), computed from the paper's algorithm: ParaView's default.
    case coolToWarm
    /// The matplotlib map (CC0) through R's `viridis(10)` control points, written from memory (section 3.4).
    case viridis
    case grey
    /// Google's Turbo rainbow (Mikhailov, 2019; Apache-2.0) by its published polynomial approximation (Ruofei Du),
    /// written from memory; offered at the user's request (2026-12-02, D-028). Bright in the middle and dark at both
    /// ends, so not uniform in lightness: never the default.
    case turbo

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .coolToWarm: return "Cool to warm"
        case .viridis: return "Viridis"
        case .grey: return "Grey"
        case .turbo: return "Rainbow (Turbo)"
        }
    }

    /// The colour of a vertex without a finite value: in no map.
    public static let noValue = SIMD3<Double>(1, 0, 1)

    /// Entries in the GPU's table and the legend's image.
    public static let tableSize = 256

    /// The map's colour at t (clamped to 0…1).
    public func color(at t: Double) -> SIMD3<Double> {
        let t = t.isFinite ? Swift.min(Swift.max(t, 0), 1) : 0
        switch self {
        case .coolToWarm:
            return Moreland.interpolate(Moreland.cool, Moreland.warm, t)
        case .viridis:
            let points = Self.viridisPoints
            let x = t * Double(points.count - 1)
            let i = Swift.min(Int(x), points.count - 2)
            let f = x - Double(i)
            return points[i] * (1 - f) + points[i + 1] * f
        case .grey:
            return SIMD3(repeating: t)
        case .turbo:
            // Copyright 2019 Google LLC, SPDX-License-Identifier: Apache-2.0 (Documentation/THIRD_PARTY_LICENSES.md).
            let p = SIMD4(1, t, t * t, t * t * t), q = SIMD2(t * t * t * t, t * t * t * t * t)
            func channel(_ a: SIMD4<Double>, _ b: SIMD2<Double>) -> Double { (a * p).sum() + (b * q).sum() }
            return SIMD3(channel(SIMD4(0.13572138, 4.61539260, -42.66032258, 132.13108234), SIMD2(-152.94239396, 59.28637943)),
                         channel(SIMD4(0.09140261, 2.19418839, 4.84296658, -14.18503333), SIMD2(4.27729857, 2.82956604)),
                         channel(SIMD4(0.10667330, 12.64194608, -60.58204836, 110.36276771), SIMD2(-89.90310912, 27.34824973)))
                .clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 1))
        }
    }

    /// `count` colours from t = 0 to t = 1: entry i is `color(at: i / (count − 1))`.
    public func table(_ count: Int = ColorMap.tableSize) -> [SIMD3<Double>] {
        precondition(count >= 2)
        return (0..<count).map { color(at: Double($0) / Double(count - 1)) }
    }

    /// What the GPU draws at t from a table: linear between its entries, t clamped (the field shader's rule).
    public static func sample(_ table: [SIMD3<Double>], at t: Double) -> SIMD3<Double> {
        let t = t.isFinite ? Swift.min(Swift.max(t, 0), 1) : 0
        let x = t * Double(table.count - 1)
        let i = Swift.min(Int(x), table.count - 2)
        let f = x - Double(i)
        return table[i] * (1 - f) + table[i + 1] * f
    }

    /// R's `viridis(10)`: #440154 #482878 #3E4A89 #31688E #26828E #1F9E89 #35B779 #6DCD59 #B4DE2C #FDE725.
    static let viridisPoints: [SIMD3<Double>] = [
        (0x44, 0x01, 0x54), (0x48, 0x28, 0x78), (0x3E, 0x4A, 0x89), (0x31, 0x68, 0x8E), (0x26, 0x82, 0x8E),
        (0x1F, 0x9E, 0x89), (0x35, 0xB7, 0x79), (0x6D, 0xCD, 0x59), (0xB4, 0xDE, 0x2C), (0xFD, 0xE7, 0x25),
    ].map { SIMD3(Double($0.0), Double($0.1), Double($0.2)) / 255 }

    /// CIELAB lightness L* (0…100) of an sRGB colour, D65 (for the maps' tests and Moreland's algorithm).
    public static func lightness(_ rgb: SIMD3<Double>) -> Double { Moreland.lab(rgb).x }
}

/// Moreland, "Diverging Color Maps for Scientific Visualization" (2009): interpolation in Msh (the polar form of
/// CIELAB) between two saturated colours through a white midpoint, with the paper's hue adjustment.
enum Moreland {
    static let cool = SIMD3<Double>(59, 76, 192) / 255
    static let warm = SIMD3<Double>(180, 4, 38) / 255
    /// D65 white.
    private static let white = SIMD3<Double>(0.95047, 1.0, 1.08883)

    private static func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    private static func encoded(_ c: Double) -> Double { c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055 }

    /// sRGB → CIELAB (L, a, b).
    static func lab(_ rgb: SIMD3<Double>) -> SIMD3<Double> {
        let r = linear(rgb.x), g = linear(rgb.y), b = linear(rgb.z)
        let xyz = SIMD3(0.4124564 * r + 0.3575761 * g + 0.1804375 * b,
                        0.2126729 * r + 0.7151522 * g + 0.0721750 * b,
                        0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / white
        func f(_ t: Double) -> Double { t > 216.0 / 24389.0 ? cbrt(t) : t * 841.0 / 108.0 + 4.0 / 29.0 }
        let fx = f(xyz.x), fy = f(xyz.y), fz = f(xyz.z)
        return SIMD3(116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    /// CIELAB → sRGB, clamped to 0…1.
    static func rgb(_ lab: SIMD3<Double>) -> SIMD3<Double> {
        let fy = (lab.x + 16) / 116, fx = fy + lab.y / 500, fz = fy - lab.z / 200
        func finv(_ t: Double) -> Double { t > 6.0 / 29.0 ? t * t * t : 108.0 / 841.0 * (t - 4.0 / 29.0) }
        let xyz = SIMD3(finv(fx), finv(fy), finv(fz)) * white
        let r = 3.2404542 * xyz.x - 1.5371385 * xyz.y - 0.4985314 * xyz.z
        let g = -0.9692660 * xyz.x + 1.8760108 * xyz.y + 0.0415560 * xyz.z
        let b = 0.0556434 * xyz.x - 0.2040259 * xyz.y + 1.0572252 * xyz.z
        return SIMD3(encoded(Swift.max(r, 0)), encoded(Swift.max(g, 0)), encoded(Swift.max(b, 0)))
            .clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 1))
    }

    /// (M, s, h).
    static func msh(_ rgb: SIMD3<Double>) -> SIMD3<Double> {
        let l = lab(rgb)
        let m = simd_length3(l)
        let s = m > 0 ? acos(Swift.min(Swift.max(l.x / m, -1), 1)) : 0
        return SIMD3(m, s, atan2(l.z, l.y))
    }

    static func rgb(msh: SIMD3<Double>) -> SIMD3<Double> {
        let (m, s, h) = (msh.x, msh.y, msh.z)
        return rgb(SIMD3(m * cos(s), m * sin(s) * cos(h), m * sin(s) * sin(h)))
    }

    /// The hue an unsaturated colour of magnitude `m` takes next to a saturated one (the paper's AdjustHue).
    private static func adjustHue(_ saturated: SIMD3<Double>, _ m: Double) -> Double {
        let (ms, ss, hs) = (saturated.x, saturated.y, saturated.z)
        if ms >= m { return hs }
        let spin = ss * (m * m - ms * ms).squareRoot() / (ms * sin(ss))
        return hs > -Double.pi / 3 ? hs + spin : hs - spin
    }

    private static func angleBetween(_ a: Double, _ b: Double) -> Double {
        var d = abs(a - b).truncatingRemainder(dividingBy: 2 * Double.pi)
        if d > Double.pi { d = 2 * Double.pi - d }
        return d
    }

    /// The paper's InterpolateColor.
    static func interpolate(_ first: SIMD3<Double>, _ second: SIMD3<Double>, _ t: Double) -> SIMD3<Double> {
        var a = msh(first), b = msh(second), t = t
        if a.y > 0.05 && b.y > 0.05 && angleBetween(a.z, b.z) > Double.pi / 3 {
            let middle = Swift.max(a.x, b.x, 88)
            if t < 0.5 {
                b = SIMD3(middle, 0, 0)
                t *= 2
            } else {
                a = SIMD3(middle, 0, 0)
                t = 2 * t - 1
            }
        }
        if a.y < 0.05 && b.y > 0.05 {
            a.z = adjustHue(b, a.x)
        } else if b.y < 0.05 && a.y > 0.05 {
            b.z = adjustHue(a, b.x)
        }
        return rgb(msh: a * (1 - t) + b * t)
    }

    private static func simd_length3(_ v: SIMD3<Double>) -> Double { (v * v).sum().squareRoot() }
}
