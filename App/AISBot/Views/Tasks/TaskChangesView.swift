import SwiftUI

// MARK: - Dateiänderungen, Diff-Vorschau & Rückgängig im Aufgaben-Detail (App 1.5)

struct TaskChangesSection: View {
    let task: BotTask
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme

    @State private var report: TaskChangesReport?
    @State private var expandedPaths: Set<String> = []
    @State private var confirmRollback = false
    @State private var rollingBack = false

    var body: some View {
        Group {
            if let report, report.available, !report.changes.isEmpty || report.rolledBackAt != nil {
                GroupedSection(headerTitle(report), footer: footerText(report)) {
                    ForEach(report.changes) { ch in
                        VStack(alignment: .leading, spacing: 6) {
                            Button {
                                withAnimation(.snappy(duration: 0.2)) {
                                    if expandedPaths.contains(ch.path) { expandedPaths.remove(ch.path) } else { expandedPaths.insert(ch.path) }
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    statusBadge(ch.status)
                                    Text(ch.path)
                                        .appFont(13.5, weight: .medium)
                                        .foregroundStyle(theme.textPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    if ch.diff != nil {
                                        Image(systemName: expandedPaths.contains(ch.path) ? "chevron.down" : "chevron.right")
                                            .appFont(11, weight: .semibold)
                                            .foregroundStyle(theme.textTertiary)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if expandedPaths.contains(ch.path), let diff = ch.diff, !diff.isEmpty {
                                diffBox(diff)
                            }
                        }
                        .groupedRow(vertical: 9)
                    }

                    if report.canRollback == true {
                        HStack {
                            Spacer()
                            Button(role: .destructive) { confirmRollback = true } label: {
                                if rollingBack {
                                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Stelle wieder her …") }
                                } else {
                                    Label("Änderungen rückgängig machen", systemImage: "arrow.uturn.backward")
                                }
                            }
                            .buttonStyle(PillButtonStyle(kind: .destructive))
                            .disabled(rollingBack)
                        }
                        .groupedRow(vertical: 10)
                    }
                }
            }
        }
        .task(id: task.updatedAt) { await load() }
        .confirmationDialog("Dateiänderungen rückgängig machen?", isPresented: $confirmRollback, titleVisibility: .visible) {
            Button("Rückgängig machen", role: .destructive) { Task { await doRollback() } }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Neu angelegte Dateien im Aufgabenordner werden entfernt und geänderte Dateien auf den Stand vor dem Start zurückgesetzt.")
        }
    }

    private func headerTitle(_ r: TaskChangesReport) -> String {
        if r.changes.isEmpty { return String(localized: "Dateiänderungen") }
        return String(localized: "Dateiänderungen (\(r.summary.total))")
    }

    private func footerText(_ r: TaskChangesReport) -> String? {
        if let at = r.rolledBackAt {
            return String(localized: "Zurückgesetzt am \(Formatting.dayTime(at)).")
        }
        return nil
    }

    private func statusBadge(_ status: String) -> some View {
        let (sym, col): (String, Color) = switch status {
        case "added": ("+", theme.success)
        case "deleted": ("−", theme.danger)
        default: ("~", theme.warning)
        }
        return Text(sym)
            .appFont(12, weight: .bold)
            .foregroundStyle(col)
            .scaledFrame(width: 20, height: 20)
            .background(col.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func diffBox(_ diff: String) -> some View {
        let lines = Array(diff.split(separator: "\n", omittingEmptySubsequences: false).prefix(120))
        return ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    let s = String(line)
                    Text(s)
                        .appFont(11.5, design: .monospaced)
                        .foregroundStyle(lineColor(s))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(10)
        }
        .background(theme.groupedBackground.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func lineColor(_ line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") { return theme.success }
        if line.hasPrefix("-") && !line.hasPrefix("---") { return theme.danger }
        if line.hasPrefix("@@") { return theme.accent }
        return theme.textSecondary
    }

    private func load() async {
        guard !task.isNotStarted, store.supportsTaskDiffs, let svc = store.v15Service else { return }
        report = try? await svc.taskChanges(taskID: task.id)
    }

    private func doRollback() async {
        guard let svc = store.v15Service else { return }
        rollingBack = true
        defer { rollingBack = false }
        do {
            let res = try await svc.rollbackTask(taskID: task.id)
            store.showToast(String(localized: "\(res.restored) wiederhergestellt, \(res.removed) entfernt"))
            await load()
        } catch {
            store.report(error)
        }
    }
}
