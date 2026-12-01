import Foundation

/// The keys of `case.json` that the Flow, Fluid and Solver groups edit (`Documentation/reports/app-flow-solver.md`,
/// section 3.2): where each one lives, what kind of value it holds and how the Simulation section names it, with the
/// units the core defines (`case.hpp`). Integer keys are numbers here: the core refuses a fraction (section 2, fact 3).
public enum CaseSetting: String, CaseIterable, Identifiable, Sendable {
    case speed, alphaDeg, betaDeg
    case fluidMode, altitude, temperatureOffset, temperature, pressure, density, dynamicViscosity
    case physics, iterations, residualReduction, coefficientTolerance, coefficientWindow
    case cfl, cflAdaptive, secondOrder, limiter, linearIterations, outputEvery

    public enum Kind: Sendable { case number, flag, choice }
    public enum Group: String, Sendable { case flow, fluid, solver }

    public var id: String { rawValue }

    /// The key's path in `case.json`.
    public var path: [String] {
        switch self {
        case .speed, .alphaDeg, .betaDeg: return ["flow", rawValue]
        case .fluidMode: return ["fluid", "mode"]
        case .altitude, .temperatureOffset, .temperature, .pressure, .density, .dynamicViscosity: return ["fluid", rawValue]
        case .physics, .iterations, .outputEvery: return ["solver", rawValue]
        case .residualReduction, .coefficientTolerance, .coefficientWindow: return ["solver", "convergence", rawValue]
        case .cfl, .cflAdaptive, .secondOrder, .limiter, .linearIterations: return ["solver", "numerics", rawValue]
        }
    }

    /// The path as the core's issues name it ("case.solver.numerics.cfl").
    public var issuePath: String { "case." + path.joined(separator: ".") }

    public var kind: Kind {
        switch self {
        case .fluidMode, .physics, .limiter: return .choice
        case .cflAdaptive, .secondOrder: return .flag
        default: return .number
        }
    }

    public var group: Group {
        switch path[0] {
        case "flow": return .flow
        case "fluid": return .fluid
        default: return .solver
        }
    }

    public var label: String {
        switch self {
        case .speed: return "Speed (m/s)"
        case .alphaDeg: return "Angle of attack α (°)"
        case .betaDeg: return "Sideslip angle β (°)"
        case .fluidMode: return "Mode"
        case .altitude: return "Altitude (m)"
        case .temperatureOffset: return "Temperature offset (K)"
        case .temperature: return "Temperature (K)"
        case .pressure: return "Pressure (Pa)"
        case .density: return "Density (kg/m³)"
        case .dynamicViscosity: return "Dynamic viscosity (Pa·s)"
        case .physics: return "Physics"
        case .iterations: return "Iterations (maximum)"
        case .residualReduction: return "Residual reduction (orders of magnitude)"
        case .coefficientTolerance: return "Coefficient tolerance (change of CL and CD over the window)"
        case .coefficientWindow: return "Coefficient window (iterations)"
        case .cfl: return "Start CFL number"
        case .cflAdaptive: return "Adaptive CFL (raised up to 20× while converging)"
        case .secondOrder: return "Second order"
        case .limiter: return "Limiter"
        case .linearIterations: return "Linear-solver iterations"
        case .outputEvery: return "Write results every (iterations)"
        }
    }

    /// Whether `value` is of this setting's kind (numbers finite).
    public func accepts(_ value: JSONValue) -> Bool {
        switch (kind, value) {
        case (.number, .number(let n)): return n.isFinite
        case (.flag, .bool), (.choice, .string): return true
        default: return false
        }
    }

    /// The keys shown for a fluid mode: the atmosphere's two or the four manual values.
    public static func fluidValues(_ mode: FluidMode) -> [CaseSetting] {
        mode == .standardAtmosphere ? [.altitude, .temperatureOffset] : [.temperature, .pressure, .density, .dynamicViscosity]
    }
}

/// The case schema's fluid modes (they are not in the core's capabilities).
public enum FluidMode: String, CaseIterable, Identifiable, Sendable {
    case standardAtmosphere, manual
    public var id: String { rawValue }
    public var label: String { self == .standardAtmosphere ? "Standard atmosphere (ISA 1976)" : "Manual" }
}

/// The values of every `CaseSetting` in the core's normalised case, where every key is present.
public struct CaseSettings: Equatable, Sendable {
    public var values: [CaseSetting: JSONValue]

    public init(values: [CaseSetting: JSONValue]) { self.values = values }

    public static func parse(normalizedCase: Data) throws -> CaseSettings {
        let root: JSONValue
        do { root = try JSONDecoder().decode(JSONValue.self, from: normalizedCase) } catch {
            throw CoreReportError(report: "normalised case", detail: "not JSON")
        }
        var values: [CaseSetting: JSONValue] = [:]
        for setting in CaseSetting.allCases {
            var value: JSONValue? = root
            for key in setting.path {
                guard case .object(let object)? = value else { value = nil; break }
                value = object[key]
            }
            guard let value, setting.accepts(value) else {
                throw CoreReportError(report: "normalised case",
                                      detail: "\"\(setting.path.joined(separator: "."))\" is missing or not a \(setting.kind)")
            }
            values[setting] = value
        }
        return CaseSettings(values: values)
    }

    public func number(_ setting: CaseSetting) -> Double {
        if case .number(let value)? = values[setting] { return value }
        return .nan
    }

    public func flag(_ setting: CaseSetting) -> Bool {
        if case .bool(let value)? = values[setting] { return value }
        return false
    }

    public func choice(_ setting: CaseSetting) -> String {
        if case .string(let value)? = values[setting] { return value }
        return ""
    }

    public var fluidMode: FluidMode? { FluidMode(rawValue: choice(.fluidMode)) }
}

/// A change to the Flow, Fluid or Solver keys of a stored case, merged along each key's path (D-024): a missing object
/// on the way is created, every other key at every level is kept, unknown ones too.
public struct CaseSettingsChange: Equatable, Sendable {
    public var values: [CaseSetting: JSONValue]

    public init(_ values: [CaseSetting: JSONValue]) { self.values = values }
    public init(_ setting: CaseSetting, _ number: Double) { values = [setting: .number(number)] }
    public init(_ setting: CaseSetting, flag: Bool) { values = [setting: .bool(flag)] }
    public init(_ setting: CaseSetting, choice: String) { values = [setting: .string(choice)] }

    /// The groups the change touches.
    public var groups: Set<CaseSetting.Group> { Set(values.keys.map(\.group)) }

    public func apply(to storedCase: Data) throws -> Data {
        let decoded: JSONValue
        do { decoded = try JSONDecoder().decode(JSONValue.self, from: storedCase) } catch {
            throw CaseEditError(detail: "case.json is not valid JSON.")
        }
        guard case .object(var root) = decoded else { throw CaseEditError(detail: "case.json is not a JSON object.") }
        for (setting, value) in values.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            guard setting.accepts(value) else {
                throw CaseEditError(detail: "\(setting.label) must be \(setting.kind == .number ? "a number" : setting.kind == .flag ? "on or off" : "one of the listed choices").")
            }
            try Self.set(value, at: setting.path[...], in: &root, above: [])
        }
        return try AeroJSON.encoder().encode(JSONValue.object(root))
    }

    private static func set(_ value: JSONValue, at path: ArraySlice<String>, in object: inout [String: JSONValue],
                            above: [String]) throws {
        guard let key = path.first else { return }
        guard path.count > 1 else {
            object[key] = value
            return
        }
        var child: [String: JSONValue] = [:]
        switch object[key] {
        case nil: break
        case .object(let stored)?: child = stored
        default: throw CaseEditError(detail: "\"\((above + [key]).joined(separator: "."))\" in case.json is not an object.")
        }
        try set(value, at: path.dropFirst(), in: &child, above: above + [key])
        object[key] = .object(child)
    }
}

/// `aero_case_derived_json`: what follows from the case's fluid, flow and reference length (app-flow-solver.md,
/// section 2, fact 1). The Reynolds number is on `referenceLength`, the case's stored reference length.
public struct FlowConditions: Equatable, Sendable {
    public var temperature: Double
    public var pressure: Double
    public var density: Double
    public var dynamicViscosity: Double
    public var kinematicViscosity: Double
    public var speedOfSound: Double
    public var speed: Double
    public var mach: Double
    public var reynolds: Double
    public var dynamicPressure: Double
    public var referenceLength: Double

    public static func parse(_ data: Data) throws -> FlowConditions {
        let root = try ReportReader(data: data, report: "derived values")
        let f = try ReportReader(root.value("fluid"), report: "derived values", prefix: "fluid")
        return FlowConditions(temperature: try f.number("temperature"), pressure: try f.number("pressure"),
                              density: try f.number("density"), dynamicViscosity: try f.number("dynamicViscosity"),
                              kinematicViscosity: try f.number("kinematicViscosity"),
                              speedOfSound: try f.number("speedOfSound"), speed: try root.number("speed"),
                              mach: try root.number("mach"), reynolds: try root.number("reynolds"),
                              dynamicPressure: try root.number("dynamicPressure"),
                              referenceLength: try root.number("referenceLength"))
    }

    /// The change that makes a case's manual fluid values these (the switch to Manual, section 3.1).
    public var manualFluid: CaseSettingsChange {
        CaseSettingsChange([.fluidMode: .string(FluidMode.manual.rawValue), .temperature: .number(temperature),
                            .pressure: .number(pressure), .density: .number(density),
                            .dynamicViscosity: .number(dynamicViscosity)])
    }
}

/// One of the core's physics models (`aero_capabilities_json`, `physics`).
public struct PhysicsOption: Equatable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var description: String
    public var viscous: Bool
    public var turbulent: Bool
}

/// What the core offers for the Solver group (`aero_capabilities_json`).
public struct SolverCapabilities: Equatable, Sendable {
    public var physics: [PhysicsOption]
    public var timeModes: [String]
    public var limiters: [String]

    public static func parse(capabilities: Data) throws -> SolverCapabilities {
        let root = try ReportReader(data: capabilities, report: "capabilities")
        guard case .array(let items)? = root.value("physics"), !items.isEmpty else {
            throw CoreReportError(report: "capabilities", detail: "\"physics\" is missing or empty")
        }
        let physics = try items.enumerated().map { index, item -> PhysicsOption in
            let r = try ReportReader(item, report: "capabilities", prefix: "physics[\(index)].")
            return PhysicsOption(id: try r.string("id"), label: try r.string("label"),
                                 description: try r.string("description"), viscous: try r.bool("viscous"),
                                 turbulent: try r.bool("turbulent"))
        }
        func strings(_ key: String) throws -> [String] {
            guard case .array(let items)? = root.value(key), !items.isEmpty else {
                throw CoreReportError(report: "capabilities", detail: "\"\(key)\" is missing or empty")
            }
            return try items.map { item in
                guard case .string(let text) = item else {
                    throw CoreReportError(report: "capabilities", detail: "\"\(key)\" holds something other than names")
                }
                return text
            }
        }
        return SolverCapabilities(physics: physics, timeModes: try strings("timeModes"), limiters: try strings("limiters"))
    }

    public static func limiterLabel(_ id: String) -> String {
        switch id {
        case "none": return "None"
        case "venkatakrishnan": return "Venkatakrishnan"
        default: return id
        }
    }

    public static func timeModeLabel(_ id: String) -> String { id == "steady" ? "Steady" : id }
}

/// "flow.speed = 40.0" for the app's log.
extension CaseSettingsChange: CustomStringConvertible {
    public var description: String {
        values.sorted { $0.key.rawValue < $1.key.rawValue }.map { setting, value in
            let text: String
            switch value {
            case .number(let n): text = "\(n)"
            case .bool(let b): text = b ? "on" : "off"
            case .string(let s): text = s
            default: text = "\(value)"
            }
            return "\(setting.path.joined(separator: ".")) = \(text)"
        }.joined(separator: ", ")
    }
}
