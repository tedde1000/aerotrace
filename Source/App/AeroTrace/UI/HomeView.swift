import AeroApp
import AeroServices
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var projectName = ""

    var body: some View {
        Form {
            Section("Workspace") {
                LabeledContent("Folder", value: model.workspaceRoot ?? "Not chosen")
                StorageBadge(label: "State", status: model.workspaceStatus)
                Button("Choose Workspace Folder…") { Actions.chooseWorkspace(model) }
            }
            if let project = model.project {
                Section("Open project") {
                    TextField("Name", text: $projectName)
                        .onSubmit { model.renameProject(to: projectName) }
                        .onAppear { projectName = project.manifest.name }
                        .onChange(of: project.manifest.name) { _, name in projectName = name }
                    LabeledContent("Location", value: project.url.path)
                    LabeledContent("Cases", value: "\(project.manifest.cases.count)")
                    if let status = model.projectStatus { StorageBadge(label: "Storage", status: status) }
                    ForEach(Array(model.openIssues.enumerated()), id: \.offset) { _, issue in
                        Label(issue.description, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    Button("Close Project") { model.closeProject() }
                }
            }
            Section("Projects") {
                HStack {
                    Button("New Project…") { Actions.newProject(model) }
                    Button("Open Project…") { Actions.openProject(model) }
                }
                RecentList()
            }
        }
        .formStyle(.grouped)
    }
}

struct RecentList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.recents.isEmpty {
            Text("No recent projects.").foregroundStyle(.secondary)
        }
        ForEach(model.recents) { entry in
            HStack {
                VStack(alignment: .leading) {
                    Text(entry.url.deletingPathExtension().lastPathComponent)
                    Text(entry.url.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if entry.exists {
                    Button("Open") { Task { await model.openProject(entry.url) } }
                } else {
                    Text("Missing").foregroundStyle(.secondary)
                    Button("Forget") { model.forgetRecent(entry.url) }
                }
            }
        }
    }
}

struct ProjectsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section("In the workspace's Projects folder") {
                if !model.workspaceStatus.isUsable {
                    StorageBadge(label: "Workspace", status: model.workspaceStatus)
                } else if model.workspaceProjects.isEmpty {
                    Text("No projects there yet.").foregroundStyle(.secondary)
                }
                ForEach(model.workspaceProjects, id: \.path) { url in
                    HStack {
                        Text(url.deletingPathExtension().lastPathComponent)
                        Spacer()
                        Button("Open") { Task { await model.openProject(url) } }
                    }
                }
            }
            Section("Recent") { RecentList() }
        }
        .formStyle(.grouped)
    }
}

struct GeometryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section("Files in geometry/") {
                if model.geometryFiles.isEmpty {
                    Text("No geometry in this project.").foregroundStyle(.secondary)
                }
                ForEach(model.geometryFiles) { file in
                    LabeledContent(file.name, value: file.bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "size unknown")
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct RunsView: View {
    @Environment(AppModel.self) private var model
    let title: String

    var body: some View {
        Form {
            Section(title) {
                if model.runs.isEmpty {
                    Text("No runs in this project.").foregroundStyle(.secondary)
                }
                ForEach(model.runs) { run in
                    LabeledContent(run.caseName, value: run.runID)
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct SimulationView: View {
    @Environment(AppModel.self) private var model
    @State private var removing: CaseSummary?

    var body: some View {
        Form {
            ForEach(model.cases) { summary in
                CaseSection(summary: summary, onRemove: { removing = summary })
            }
        }
        .formStyle(.grouped)
        .toolbar {
            Button("Add Case", systemImage: "plus") {
                Task { await model.addCase(named: model.suggestedCaseName()) }
            }
            .disabled(model.project == nil)
        }
        .confirmationDialog("Move \"\(removing?.entry.name ?? "")\" to the Trash?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Move to Trash", role: .destructive) {
                if let id = removing?.id { Task { await model.removeCase(id) } }
                removing = nil
            }
        } message: {
            Text("Its case.json, kept meshes and runs go to the Trash with it.")
        }
    }
}

struct CaseSection: View {
    @Environment(AppModel.self) private var model
    let summary: CaseSummary
    let onRemove: () -> Void
    @State private var name = ""

    var body: some View {
        Section {
            TextField("Name", text: $name)
                .onSubmit { Task { await model.renameCase(summary.id, to: name) } }
                .onAppear { name = summary.entry.name }
                .onChange(of: summary.entry.name) { _, value in name = value }
            validation
            if summary.meshes.isEmpty {
                LabeledContent("Kept meshes", value: "None")
            }
            ForEach(summary.meshes) { mesh in
                LabeledContent(mesh.id, value: meshText(mesh))
            }
            LabeledContent("Runs", value: summary.runs.isEmpty ? "None" : "\(summary.runs.count)")
            Button("Remove Case…", role: .destructive, action: onRemove)
                .disabled(model.cases.count < 2)
        } header: {
            Text(summary.entry.id)
        }
    }

    @ViewBuilder private var validation: some View {
        if summary.missing {
            Label("case.json is missing", systemImage: "xmark.octagon").foregroundStyle(.red)
        } else if let error = summary.readError {
            Label("case.json cannot be read: \(error)", systemImage: "xmark.octagon").foregroundStyle(.red)
        } else if let result = summary.validation {
            if let failure = result.failure {
                Label(failure, systemImage: "xmark.octagon").foregroundStyle(.red)
            } else {
                Label(result.ok ? "Valid case (core check), \(result.warnings) warning(s)"
                                : "\(result.errors) error(s), \(result.warnings) warning(s) (core check)",
                      systemImage: result.ok ? "checkmark.circle" : "xmark.octagon")
                    .foregroundStyle(result.ok ? Color.secondary : Color.red)
                ForEach(result.issues, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }

    private func meshText(_ mesh: KeptMesh) -> String {
        var parts: [String] = []
        if let cells = mesh.cells { parts.append("\(cells.formatted()) cells") }
        if let verdict = mesh.verdict { parts.append(verdict) }
        parts.append(ByteCountFormatter.string(fromByteCount: mesh.meshBytes, countStyle: .file))
        parts.append(mesh.key.created.formatted(date: .abbreviated, time: .shortened))
        return parts.joined(separator: " · ")
    }
}
