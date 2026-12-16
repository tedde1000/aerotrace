import AeroModel
import SwiftUI

/// A number field that writes once per entry: on Return, when it loses focus, when it goes away, or before Mesh
/// (`FieldEdits`); never while the user types (`app-meshing.md`, section 10, finding 1: the value-bound TextField wrote
/// every keystroke, three times). Escape shows the stored value again. After the edit the field shows what the case
/// holds: the new value, or the old one when the core refused the edit.
struct CaseNumberField: View {
    let title: String
    let value: Double
    /// Returns when the edit has been applied or refused.
    let commit: @MainActor (Double) async -> Void
    /// The text typed since the field last showed the stored value; nil while it shows `value`.
    @State private var draft: String?
    /// The value being written: Return and then the loss of focus must not send it twice.
    @State private var pending: Double?
    @State private var id = UUID()
    @FocusState private var focused: Bool

    var body: some View {
        TextField(title, text: Binding(get: { draft ?? NumberEntry.format(value) }, set: { draft = $0 }))
            .multilineTextAlignment(.trailing)
            .focused($focused)
            .onSubmit { Task { await write() } }
            .onExitCommand { draft = nil }
            .onChange(of: focused) { _, now in if !now { Task { await write() } } }
            .onChange(of: draft) { _, typed in
                if typed == nil { FieldEdits.shared.remove(id) } else { FieldEdits.shared.add(id) { await write() } }
            }
            .onDisappear {
                if draft != nil { Task { await write() } } else { FieldEdits.shared.remove(id) }
            }
    }

    /// Writes the typed value once and waits for the edit. Text that is no number, or no change, shows `value` again.
    /// Once `pending` is set the edit is already queued (`AppModel.applyCaseChange` queues it before it suspends), so a
    /// second call for the same value returns at once and Mesh, which waits for queued edits, still sees it.
    private func write() async {
        guard let typed = draft else { return }
        guard let new = NumberEntry.parse(typed), NumberEntry.differs(new, from: value) else {
            draft = nil
            return
        }
        if let pending, !NumberEntry.differs(new, from: pending) { return }
        pending = new
        await commit(new)
        pending = nil
        if draft == typed { draft = nil }
    }
}

/// Number fields holding typed values not written yet. Mesh writes them first, so Gmsh meshes what the fields show: a
/// click on a button does not take the focus from a text field on macOS.
@MainActor final class FieldEdits {
    static let shared = FieldEdits()
    private var writes: [UUID: @MainActor () async -> Void] = [:]

    func add(_ id: UUID, _ write: @escaping @MainActor () async -> Void) { writes[id] = write }
    func remove(_ id: UUID) { writes[id] = nil }

    /// Writes every typed value and waits for each edit.
    func writeAll() async {
        for write in Array(writes.values) { await write() }
    }
}
