import AeroApp
import AeroModel
import SwiftUI

/// The Flow, Fluid and Solver groups of the Simulation section (`Documentation/reports/app-flow-solver.md`, section
/// 3.1): every number a `CaseNumberField`, every option list from the core, every read-out from the core's derived values.

/// One number setting of a case, written once per entry.
private struct SettingField: View {
    @Environment(AppModel.self) private var model
    let summary: CaseSummary
    let setting: CaseSetting
    let value: Double

    var body: some View {
        CaseNumberField(title: setting.label, value: value) {
            await model.changeCaseSettings(summary.id, CaseSettingsChange(setting, $0))
        }
    }
}

private func reynolds(_ value: Double) -> String {
    value.formatted(.number.notation(.scientific).precision(.significantDigits(3)))
}

struct FlowRows: View {
    @Environment(AppModel.self) private var model
    let summary: CaseSummary

    var body: some View {
        Section {
            if let s = summary.settings {
                ForEach([CaseSetting.speed, .alphaDeg, .betaDeg]) { setting in
                    SettingField(summary: summary, setting: setting, value: s.number(setting))
                }
                GroupMessages(summary: summary, failure: model.caseEditFailure(summary.id, .flow), prefix: "case.flow")
                if let c = summary.conditions {
                    LabeledContent("Mach number", value: Fmt.number(c.mach))
                    LabeledContent("Reynolds number (on L = \(Fmt.number(c.referenceLength)) m)", value: reynolds(c.reynolds))
                    LabeledContent("Dynamic pressure", value: "\(Fmt.number(c.dynamicPressure)) Pa")
                } else if let failure = summary.conditionsFailure {
                    Label("No derived values: \(failure)", systemImage: "xmark.octagon").foregroundStyle(.red)
                }
            } else {
                Text("The core's flow settings of this case could not be read.").foregroundStyle(.red)
            }
        } header: {
            Text("Flow")
        } footer: {
            Text("The free stream in wind axes. Mach, Reynolds number and dynamic pressure come from the core; the Reynolds number uses the case's reference length.")
        }
    }
}

struct FluidRows: View {
    @Environment(AppModel.self) private var model
    let summary: CaseSummary

    var body: some View {
        Section {
            if let s = summary.settings {
                Picker("Mode", selection: Binding<FluidMode?>(get: { s.fluidMode }, set: { mode in
                    guard let mode, mode != s.fluidMode else { return }
                    // Typed values first, so Manual starts from what the fields show (section 3.1).
                    Task {
                        await FieldEdits.shared.writeAll()
                        await model.setFluidMode(summary.id, mode)
                    }
                })) {
                    ForEach(FluidMode.allCases) { Text($0.label).tag(Optional($0)) }
                }
                if let mode = s.fluidMode {
                    ForEach(CaseSetting.fluidValues(mode)) { setting in
                        SettingField(summary: summary, setting: setting, value: s.number(setting))
                    }
                }
                GroupMessages(summary: summary, failure: model.caseEditFailure(summary.id, .fluid), prefix: "case.fluid")
                if let c = summary.conditions {
                    if s.fluidMode != .manual {
                        LabeledContent("Temperature (core)", value: "\(Fmt.number(c.temperature)) K")
                        LabeledContent("Pressure (core)", value: "\(Fmt.number(c.pressure)) Pa")
                        LabeledContent("Density (core)", value: "\(Fmt.number(c.density)) kg/m³")
                        LabeledContent("Dynamic viscosity (core)", value: "\(Fmt.number(c.dynamicViscosity)) Pa·s")
                    }
                    LabeledContent("Kinematic viscosity (core)", value: "\(Fmt.number(c.kinematicViscosity)) m²/s")
                    LabeledContent("Speed of sound (core)", value: "\(Fmt.number(c.speedOfSound)) m/s")
                }
            } else {
                Text("The core's fluid settings of this case could not be read.").foregroundStyle(.red)
            }
        } header: {
            Text("Fluid")
        } footer: {
            Text("Air from the 1976 standard atmosphere at an altitude, or four values of your own. Switching to Manual starts from the values in effect.")
        }
    }
}

struct SolverRows: View {
    @Environment(AppModel.self) private var model
    let summary: CaseSummary
    @State private var advanced = false

    var body: some View {
        Section {
            if let caps = model.solverCapabilities, let s = summary.settings {
                let physics = s.choice(.physics)
                Picker("Physics", selection: Binding(get: { physics }, set: { id in
                    if id != physics { change(CaseSettingsChange(.physics, choice: id)) }
                })) {
                    ForEach(caps.physics) { Text($0.label).tag($0.id) }
                    if !caps.physics.contains(where: { $0.id == physics }) { Text(physics).tag(physics) }
                }
                Text(caps.physics.first { $0.id == physics }?.description ?? "This core does not offer this model.")
                    .font(.caption).foregroundStyle(.secondary)
                if caps.timeModes.count == 1 {
                    LabeledContent("Time", value: SolverCapabilities.timeModeLabel(caps.timeModes[0]))
                }
                ForEach([CaseSetting.iterations, .residualReduction]) { setting in
                    SettingField(summary: summary, setting: setting, value: s.number(setting))
                }
                DisclosureGroup("Advanced", isExpanded: $advanced) {
                    SettingField(summary: summary, setting: .cfl, value: s.number(.cfl))
                    ForEach([CaseSetting.cflAdaptive, .secondOrder]) { setting in
                        Toggle(setting.label, isOn: Binding(get: { s.flag(setting) },
                                                            set: { change(CaseSettingsChange(setting, flag: $0)) }))
                    }
                    let limiter = s.choice(.limiter)
                    Picker(CaseSetting.limiter.label, selection: Binding(get: { limiter }, set: { id in
                        if id != limiter { change(CaseSettingsChange(.limiter, choice: id)) }
                    })) {
                        ForEach(caps.limiters, id: \.self) { Text(SolverCapabilities.limiterLabel($0)).tag($0) }
                        if !caps.limiters.contains(limiter) { Text(limiter).tag(limiter) }
                    }
                    ForEach([CaseSetting.linearIterations, .outputEvery, .coefficientTolerance, .coefficientWindow]) { setting in
                        SettingField(summary: summary, setting: setting, value: s.number(setting))
                    }
                }
                GroupMessages(summary: summary, failure: model.caseEditFailure(summary.id, .solver), prefix: "case.solver")
                // The core's under-resolved warning for viscous physics is reported at the mesh's boundary layer.
                GroupMessages(summary: summary, failure: nil, prefix: "case.mesh.boundaryLayer")
            } else if let failure = model.solverCapabilitiesFailure {
                Label("The core's solver options could not be read: \(failure)", systemImage: "xmark.octagon")
                    .foregroundStyle(.red)
            } else if model.solverCapabilities != nil {
                Text("The core's solver settings of this case could not be read.").foregroundStyle(.red)
            } else {
                Text("Reading the core's solver options…").foregroundStyle(.secondary)
            }
        } header: {
            Text("Solver")
        } footer: {
            Text("SU2, steady. Options and their descriptions come from the core. The run stops at the iteration limit or when the residuals have dropped by the given orders and CL and CD have settled.")
        }
    }

    private func change(_ change: CaseSettingsChange) {
        Task { await model.changeCaseSettings(summary.id, change) }
    }
}
