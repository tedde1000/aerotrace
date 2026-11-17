import AeroApp
import AeroServices
import AppKit
import Combine
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    private var volumeEvents: AnyPublisher<Notification, Never> {
        let center = NSWorkspace.shared.notificationCenter
        return Publishers.Merge3(center.publisher(for: NSWorkspace.didMountNotification),
                                 center.publisher(for: NSWorkspace.didUnmountNotification),
                                 center.publisher(for: NSWorkspace.didRenameVolumeNotification))
            .eraseToAnyPublisher()
    }

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(model.availableSections, selection: $model.selection) { section in
                Label(section.title, systemImage: section.systemImage).tag(section)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .navigationTitle(model.project?.manifest.name ?? "AeroTrace")
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { StatusLine() }
        .alert(item: $model.alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message))
        }
        .onReceive(volumeEvents) { _ in model.refreshStorage(checkAccess: true) }
        .task(id: model.checkIntervalSeconds) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(model.checkIntervalSeconds))
                if Task.isCancelled { break }
                model.timerTick()
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.selection {
        case .home: HomeView()
        case .projects: ProjectsView()
        case .geometry: GeometryView()
        case .simulation: SimulationView()
        case .results: RunsView(title: "Results")
        case .analysis: RunsView(title: "Analysis")
        case .settings: SettingsView()
        }
    }
}

/// Workspace and project storage, the file log and a failed write, along the bottom of the window.
struct StatusLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 14) {
            StorageBadge(label: "Workspace", status: model.workspaceStatus)
            if let status = model.projectStatus { StorageBadge(label: "Project", status: status) }
            Text(model.log.fileStatus).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            Spacer()
            if let failure = model.saveFailure {
                Label("Not saved: \(failure)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    .lineLimit(1)
                Button("Save Again") { model.saveAgain() }
            }
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

struct StorageBadge: View {
    let label: String
    let status: StorageStatus

    var body: some View {
        Label("\(label): \(status.summary)", systemImage: icon)
            .foregroundStyle(color)
            .lineLimit(1)
            .help(status.path ?? "")
    }

    private var icon: String {
        switch status.state {
        case .ok: return "checkmark.circle"
        case .lowSpace: return "exclamationmark.triangle"
        default: return "xmark.octagon"
        }
    }

    private var color: Color {
        switch status.state {
        case .ok: return .secondary
        case .lowSpace: return .orange
        default: return .red
        }
    }
}
