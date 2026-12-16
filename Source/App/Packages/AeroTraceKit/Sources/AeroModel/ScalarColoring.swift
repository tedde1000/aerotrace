import Foundation

/// The range a colouring maps onto its colour map (`Documentation/reports/app-results.md`, section 3.3): automatic, the
/// core's minimum and maximum of the field on the surface render mesh (never the info's range, fact 2), or manual.
public struct ColorRange: Equatable, Sendable {
    public var lower: Double
    public var upper: Double

    public init(lower: Double, upper: Double) {
        self.lower = lower
        self.upper = upper
    }

    /// The core's minimum and maximum (a field without finite values has 0 and 0: zero width, and every vertex is
    /// flagged as without a value).
    public static func automatic(minimum: Double, maximum: Double) -> ColorRange {
        ColorRange(lower: minimum, upper: Swift.max(minimum, maximum))
    }

    /// A manual range: both numbers finite and From below To, or why not.
    public static func manual(from: Double?, to: Double?) throws -> ColorRange {
        guard let from, let to, from.isFinite, to.isFinite else { throw ColorRangeError.notNumbers }
        guard from < to else { throw ColorRangeError.notIncreasing }
        return ColorRange(lower: from, upper: to)
    }

    /// −m…m with m the largest magnitude of `range` (the "± largest" button); nil when m is 0.
    public static func symmetric(around range: ColorRange) -> ColorRange? {
        let m = Swift.max(abs(range.lower), abs(range.upper))
        guard m > 0, m.isFinite else { return nil }
        return ColorRange(lower: -m, upper: m)
    }

    /// One value for every vertex (density 1.225 to 1.225): no division, the map's middle colour.
    public var isZeroWidth: Bool { !(upper > lower) }

    /// Where a value lies on the map: 0 at `lower`, 1 at `upper`, beyond them outside (the GPU clamps after
    /// interpolating); 0.5 for a zero-width range. Computed in Double on the CPU, so the GPU never divides.
    public func coordinate(_ value: Double) -> Double {
        isZeroWidth ? 0.5 : (value - lower) / (upper - lower)
    }

    /// The legend's five values, lower to upper in equal steps, the ends exact.
    public var legendValues: [Double] {
        if isZeroWidth { return [lower] }
        return (0...4).map { i in i == 0 ? lower : i == 4 ? upper : lower + (upper - lower) * Double(i) / 4 }
    }
}

public enum ColorRangeError: Error, Equatable, LocalizedError, Sendable {
    case notNumbers
    case notIncreasing

    public var errorDescription: String? {
        switch self {
        case .notNumbers: return "From and To must be numbers."
        case .notIncreasing: return "From must be below To."
        }
    }
}

/// What the GPU gets for one field and range: a map coordinate and a value flag per vertex, and the counts the legend
/// shows. Display bookkeeping on the core's values: nothing is smoothed, averaged or derived.
public struct ScalarColoring: Equatable, Sendable {
    /// Per vertex: `range.coordinate(value)`, unclamped; 0 where there is no value.
    public var coordinates: [Float]
    /// Per vertex: 1 where the core's value is finite, 0 where it is not (NaN, ±∞).
    public var flags: [Float]
    public var range: ColorRange
    public var noValueCount = 0
    public var belowCount = 0
    public var aboveCount = 0

    public init(values: [Float], range: ColorRange) {
        self.range = range
        coordinates = [Float](repeating: 0, count: values.count)
        flags = [Float](repeating: 0, count: values.count)
        for (i, value) in values.enumerated() {
            guard value.isFinite else {
                noValueCount += 1
                continue
            }
            let v = Double(value)
            flags[i] = 1
            coordinates[i] = Float(range.coordinate(v))
            if !range.isZeroWidth {
                if v < range.lower { belowCount += 1 } else if v > range.upper { aboveCount += 1 }
            }
        }
    }

    public var vertexCount: Int { flags.count }
    /// No vertex has a finite value: the whole surface takes the no-value colour.
    public var hasNoFiniteValue: Bool { noValueCount == vertexCount }
}

/// A slice's plane (`Documentation/reports/app-results.md`, section 12.2, item 3): normal to X, Y or Z, at a position
/// along that axis, through the wall's centre in the other two.
public enum SliceAxis: String, CaseIterable, Identifiable, Sendable {
    case x, y, z

    public var id: String { rawValue }
    public var title: String { rawValue.uppercased() }
    public var index: Int { self == .x ? 0 : self == .y ? 1 : 2 }

    public var normal: SIMD3<Double> {
        var n = SIMD3<Double>.zero
        n[index] = 1
        return n
    }

    /// The slider's range: the volume's bounds along the axis (the info's bounds).
    public func range(boundsMin: [Double], boundsMax: [Double]) -> ClosedRange<Double>? {
        guard boundsMin.count == 3, boundsMax.count == 3, boundsMin[index] < boundsMax[index] else { return nil }
        return boundsMin[index]...boundsMax[index]
    }

    /// The wall's centre along the axis, from bounds laid out xmin, xmax, ymin, ymax, zmin, zmax.
    public func start(wallBounds b: [Double]) -> Double {
        guard b.count == 6 else { return 0 }
        return (b[2 * index] + b[2 * index + 1]) / 2
    }

    /// The plane's origin: the wall's centre with this axis's coordinate at `position`.
    public func origin(position: Double, wallBounds b: [Double]) -> SIMD3<Double> {
        var o = b.count == 6 ? SIMD3((b[0] + b[1]) / 2, (b[2] + b[3]) / 2, (b[4] + b[5]) / 2) : .zero
        o[index] = position
        return o
    }
}

/// Which iteration a run's result files hold (section 3.2, step 3; fact 6): SU2 writes them every N iterations and once
/// more when it stops, so a run that ended with exit code 0 and no signal holds its last iteration's files.
public enum ResultsProvenance {
    public static func line(record: RunRecord, status: SolverStatus?) -> RunLabels.Line {
        if claimsLastIteration(record) {
            let after = status.map { "after \($0.iterations) iterations (the core's count)" } ?? "after its last iteration"
            return RunLabels.Line(severity: "info", text: "SU2 wrote these fields when it stopped, \(after).")
        }
        return RunLabels.Line(severity: "warning", text: "These are the last result files SU2 wrote; they may be from an "
                              + "earlier iteration than its last.")
    }

    /// Exit code 0, no signal, and an outcome in which SU2 stopped by itself or on SIGTERM.
    public static func claimsLastIteration(_ record: RunRecord) -> Bool {
        guard let exit = record.exit, exit.code == 0, !exit.signalled else { return false }
        return record.outcome == .finished || record.outcome == .cancelled
    }
}
