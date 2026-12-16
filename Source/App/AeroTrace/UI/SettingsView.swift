import AeroApp
import AeroModel
import AeroServices
import SwiftUI

/// Generated from the settings registry: search, controls by kind, source, reset and project overrides
/// (`Documentation/reports/app-shell.md`, section 5).
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""

    var body: some View {
        let _ = model.settingsGeneration
        let matches = model.registry.search(query)
        Form {
            if matches.isEmpty {
                Text("No setting matches \"\(query)\".").foregroundStyle(.secondary)
            }
            ForEach(SettingCategory.allCases, id: \.self) { category in
                let definitions = matches.filter { $0.category == category }
                if !definitions.isEmpty {
                    Section(category.title) {
                        ForEach(definitions) { SettingRow(definition: $0) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .searchable(text: $query, placement: .toolbar, prompt: "Search settings")
    }
}

struct SettingRow: View {
    @Environment(AppModel.self) private var model
    let definition: SettingDefinition

    var body: some View {
        let _ = model.settingsGeneration
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(definition.title)
                Spacer()
                SettingControl(definition: definition,
                               value: model.settings.value(definition.key),
                               set: { model.setSetting(definition.key, to: $0) })
                if model.settings.userValue(definition.key) != nil {
                    Button("Reset") { model.resetSetting(definition.key) }
                        .help("Back to the default, \(definition.defaultValue.map { "\($0)" } ?? "unset")")
                }
            }
            Text(definition.description).font(.caption).foregroundStyle(.secondary)
            if definition.scope == .globalAndProject, let project = model.project {
                let override = project.manifest.settings[definition.key]
                HStack {
                    Toggle("Different value for this project", isOn: Binding(
                        get: { override != nil },
                        set: { on in
                            model.setProjectOverride(definition.key,
                                                     to: on ? model.settings.value(definition.key) : nil)
                        }))
                    if override != nil {
                        Spacer()
                        SettingControl(definition: definition, value: override,
                                       set: { model.setProjectOverride(definition.key, to: $0) })
                    }
                }
                .font(.callout)
            }
        }
        .padding(.vertical, 2)
    }
}

struct SettingControl: View {
    let definition: SettingDefinition
    let value: SettingValue?
    let set: (SettingValue) -> Void

    var body: some View {
        switch definition.kind {
        case .bool:
            Toggle("", isOn: Binding(get: { value?.boolValue ?? false }, set: { set(.bool($0)) }))
                .labelsHidden()
        case .integer:
            HStack(spacing: 4) {
                IntegerField(value: value?.integerValue ?? 0, commit: { set(.integer($0)) })
                if let unit = definition.unit { Text(unit).foregroundStyle(.secondary) }
            }
        case .choice(let choices):
            Picker("", selection: Binding(get: { value?.stringValue ?? "" }, set: { set(.string($0)) })) {
                ForEach(choices, id: \.value) { Text($0.title).tag($0.value) }
            }
            .labelsHidden()
            .fixedSize()
        case .directory:
            HStack {
                Text(value?.stringValue ?? "Not set").lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(value == nil ? .secondary : .primary)
                Button("Choose…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.canCreateDirectories = true
                    if panel.runModal() == .OK, let url = panel.url { set(.string(url.path)) }
                }
            }
        }
    }
}

/// A number field that commits on Return; the store refuses values out of range with an alert.
struct IntegerField: View {
    let value: Int
    let commit: (Int) -> Void
    @State private var text = ""

    var body: some View {
        TextField("", text: $text)
            .frame(width: 70)
            .multilineTextAlignment(.trailing)
            .onAppear { text = String(value) }
            .onChange(of: value) { _, new in text = String(new) }
            .onSubmit {
                if let number = Int(text.trimmingCharacters(in: .whitespaces)) { commit(number) } else { text = String(value) }
            }
    }
}
