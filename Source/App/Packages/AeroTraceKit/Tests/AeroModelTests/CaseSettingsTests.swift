import Foundation
import Testing
@testable import AeroModel

// P7's model (`Documentation/reports/app-flow-solver.md`, sections 3.2 and 4).

private let swedish = Locale(identifier: "sv_SE")

private func value(_ data: Data, _ path: [String]) throws -> JSONValue? {
    var current: JSONValue? = try JSONDecoder().decode(JSONValue.self, from: data)
    for key in path {
        guard case .object(let object)? = current else { return nil }
        current = object[key]
    }
    return current
}

/// P7 brings the first fields with large values and tiny ones (section 2, fact 6): what a field shows, it reads back.
@Test func numberFieldsReadBackLargeAndTinyValues() {
    for value in [101_325, 1000, 11000, 1.7894e-5, 1e-5, 1.225000018124288, 2e9] {
        for locale in [swedish, Locale(identifier: "en_US")] {
            let shown = NumberEntry.format(value, locale: locale)
            let read = NumberEntry.parse(shown, locale: locale)
            #expect(read != nil && !NumberEntry.differs(read!, from: value), "\(value) shown as \(shown), read \(String(describing: read))")
        }
    }
    #expect(NumberEntry.parse(NumberEntry.format(101_325, locale: swedish), locale: swedish) == 101_325)
    #expect(NumberEntry.parse("1e-5", locale: swedish) == 1e-5)
    #expect(NumberEntry.parse("1,5e-5", locale: swedish) == 1.5e-5)
    #expect(NumberEntry.parse("0,000017894", locale: swedish) == 1.7894e-5)
    #expect(NumberEntry.differs(1e-6, from: 1e-5))
    #expect(NumberEntry.differs(1.79e-5, from: 1.7894e-5))
}

@Test func everySettingIsInTheCoresDefaultCaseWithItsKind() throws {
    let settings = try CaseSettings.parse(normalizedCase: Data(Fixtures.defaultCase.utf8))
    #expect(settings.values.count == CaseSetting.allCases.count)
    #expect(settings.number(.speed) == 30 && settings.number(.alphaDeg) == 0)
    #expect(settings.fluidMode == .standardAtmosphere && settings.number(.dynamicViscosity) == 1.7894e-5)
    #expect(settings.choice(.physics) == "inviscid" && settings.number(.iterations) == 1000)
    #expect(settings.number(.residualReduction) == 4 && settings.number(.coefficientTolerance) == 1e-5)
    #expect(settings.number(.coefficientWindow) == 100 && settings.number(.outputEvery) == 250)
    #expect(settings.number(.cfl) == 10 && settings.flag(.cflAdaptive) && settings.flag(.secondOrder))
    #expect(settings.choice(.limiter) == "venkatakrishnan" && settings.number(.linearIterations) == 10)
    #expect(CaseSetting.cfl.issuePath == "case.solver.numerics.cfl")
    #expect(CaseSetting.fluidMode.issuePath == "case.fluid.mode")
    #expect(CaseSetting.allCases.filter { $0.group == .flow }.count == 3)
    #expect(CaseSetting.fluidValues(.manual) == [.temperature, .pressure, .density, .dynamicViscosity])
}

@Test func aMissingOrMistypedSettingIsAParseFailure() {
    #expect(throws: CoreReportError.self) {
        try CaseSettings.parse(normalizedCase: Data(#"{"flow":{"speed":30}}"#.utf8))
    }
    let mistyped = Fixtures.defaultCase.replacingOccurrences(of: #""cflAdaptive":true"#, with: #""cflAdaptive":1"#)
    #expect(throws: CoreReportError.self) { try CaseSettings.parse(normalizedCase: Data(mistyped.utf8)) }
}

@Test func aChangeKeepsEveryOtherKeyAtEveryLevel() throws {
    var stored = Fixtures.defaultCase.replacingOccurrences(of: #""linearIterations":10}"#,
                                                           with: #""linearIterations":10,"future":"n"}"#)
    stored = stored.replacingOccurrences(of: #""outputEvery":250}"#, with: #""outputEvery":250,"futureSolver":1}"#)
    stored = stored.replacingOccurrences(of: #"{"schema":1,"#, with: #"{"schema":1,"futureRoot":[1],"#)
    let edited = try CaseSettingsChange(.cfl, 5).apply(to: Data(stored.utf8))
    #expect(try value(edited, ["solver", "numerics", "cfl"]) == .number(5))
    #expect(try value(edited, ["solver", "numerics", "linearIterations"]) == .number(10))
    #expect(try value(edited, ["solver", "numerics", "future"]) == .string("n"))
    #expect(try value(edited, ["solver", "futureSolver"]) == .number(1))
    #expect(try value(edited, ["futureRoot"]) == .array([.number(1)]))
    #expect(try value(edited, ["solver", "convergence", "coefficientWindow"]) == .number(100))
    #expect(try value(edited, ["flow", "speed"]) == .number(30))
    // Two groups' keys and a choice and a flag in one change.
    let several = CaseSettingsChange([.limiter: .string("none"), .secondOrder: .bool(false), .speed: .number(40)])
    #expect(several.groups == [.solver, .flow])
    let twice = try several.apply(to: edited)
    #expect(try value(twice, ["solver", "numerics", "limiter"]) == .string("none"))
    #expect(try value(twice, ["solver", "numerics", "secondOrder"]) == .bool(false))
    #expect(try value(twice, ["solver", "numerics", "cfl"]) == .number(5))
    #expect(try value(twice, ["flow", "speed"]) == .number(40))
}

@Test func aChangeCreatesMissingObjectsAndRefusesWhatIsNoObject() throws {
    let created = try CaseSettingsChange(.coefficientWindow, 50).apply(to: Data(#"{"schema":1}"#.utf8))
    #expect(try value(created, ["solver", "convergence", "coefficientWindow"]) == .number(50))
    #expect(try value(created, ["schema"]) == .number(1))
    #expect(throws: CaseEditError.self) { try CaseSettingsChange(.cfl, 5).apply(to: Data(#"{"solver":3}"#.utf8)) }
    #expect(throws: CaseEditError.self) {
        try CaseSettingsChange(.cfl, 5).apply(to: Data(#"{"solver":{"numerics":[]}}"#.utf8))
    }
    #expect(throws: CaseEditError.self) { try CaseSettingsChange(.speed, .infinity).apply(to: Data("{}".utf8)) }
    #expect(throws: CaseEditError.self) { try CaseSettingsChange([.cflAdaptive: .number(1)]).apply(to: Data("{}".utf8)) }
    #expect(throws: CaseEditError.self) { try CaseSettingsChange([.physics: .bool(true)]).apply(to: Data("{}".utf8)) }
    #expect(throws: CaseEditError.self) { try CaseSettingsChange(.speed, 1).apply(to: Data("[]".utf8)) }
}

@Test func flowConditionsFromTheCoresDerivedValues() throws {
    let conditions = try FlowConditions.parse(Data(Fixtures.derivedDefault.utf8))
    #expect(conditions.mach == 0.08815906555980654 && conditions.reynolds == 2053783.703440105)
    #expect(conditions.dynamicPressure == 551.2500081559295 && conditions.referenceLength == 1)
    #expect(conditions.density == 1.225000018124288 && conditions.speedOfSound == 340.293988026089)
    #expect(conditions.speed == 30 && conditions.kinematicViscosity == 1.4607185727372237e-05)
    // The switch to Manual writes the values in effect with the mode, nothing else.
    let manual = try conditions.manualFluid.apply(to: Data(Fixtures.defaultCase.utf8))
    let settings = try CaseSettings.parse(normalizedCase: manual)
    #expect(settings.fluidMode == .manual && settings.number(.temperature) == 288.15)
    #expect(settings.number(.density) == 1.225000018124288 && settings.number(.dynamicViscosity) == 1.789380278077583e-05)
    #expect(settings.number(.altitude) == 0 && settings.number(.speed) == 30)
    #expect(throws: CoreReportError.self) { try FlowConditions.parse(Data(#"{"fluid":{},"mach":0.1}"#.utf8)) }
}

@Test func solverCapabilitiesFromTheCore() throws {
    let caps = try SolverCapabilities.parse(capabilities: Data(Fixtures.capabilitiesWithPresets.utf8))
    #expect(caps.physics.map(\.id) == ["inviscid", "laminar", "ransSA", "ransSST"])
    #expect(caps.physics.map(\.viscous) == [false, true, true, true])
    #expect(caps.physics.first?.label == "Inviscid (Euler)")
    #expect(caps.timeModes == ["steady"] && caps.limiters == ["none", "venkatakrishnan"])
    #expect(SolverCapabilities.limiterLabel("venkatakrishnan") == "Venkatakrishnan")
    #expect(SolverCapabilities.limiterLabel("other") == "other")
    #expect(try SolverCapabilities.parse(capabilities: Data(Fixtures.capabilities.utf8)).physics.count == 1)
    #expect(throws: CoreReportError.self) { try SolverCapabilities.parse(capabilities: Data(#"{"physics":[]}"#.utf8)) }
}
