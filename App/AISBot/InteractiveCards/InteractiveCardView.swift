import SwiftUI

// MARK: - Interaktive Antwort-Karten im Chat (Optionen, Checklisten, Termin-Slots, App 1.5)

struct InteractiveCardView: View {
    let message: Message
    let card: InteractiveCard

    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @State private var draftSelection: Set<String> = []
    @State private var busy = false

    private var icon: String {
        if card.isChecklist { return "checklist" }
        if card.isSlots { return "calendar.badge.clock" }
        return "hand.tap"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .appFont(14, weight: .semibold)
                    .foregroundStyle(theme.accent)
                Text(card.title)
                    .appFont(15, weight: .semibold)
                    .foregroundStyle(theme.textPrimary)
                Spacer(minLength: 8)
                if card.isChecklist {
                    Text("\(card.checkedCount)/\(card.items.count)")
                        .appFont(12, weight: .semibold).monospacedDigit()
                        .foregroundStyle(theme.textSecondary)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(theme.hover, in: Capsule())
                } else if card.isSubmitted {
                    Label("Beantwortet", systemImage: "checkmark.circle.fill")
                        .appFont(12, weight: .medium)
                        .foregroundStyle(theme.success)
                }
            }

            if card.isChecklist {
                checklistBody
            } else {
                choiceBody
            }
        }
        .padding(14)
        .themedCard(theme)
        .frame(maxWidth: theme.contentMaxWidth, alignment: .leading)
        .opacity(busy ? 0.75 : 1)
    }

    private var checklistBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(card.items) { item in
                let checked = item.checked == true
                Button {
                    Task { await toggleChecklist(item.id) }
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                            .appFont(17)
                            .foregroundStyle(checked ? theme.success : theme.textTertiary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.label)
                                .appFont(14.5)
                                .strikethrough(checked)
                                .foregroundStyle(checked ? theme.textSecondary : theme.textPrimary)
                            if let sub = item.subtitle, !sub.isEmpty {
                                Text(sub).appFont(12.5).foregroundStyle(theme.textTertiary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(busy || !store.canWrite(message.chatId))
            }
        }
    }

    private var choiceBody: some View {
        let submitted = Set(card.selectedIds ?? [])
        let isMulti = card.multi == true
        return VStack(alignment: .leading, spacing: 7) {
            ForEach(card.items) { item in
                let picked = card.isSubmitted ? submitted.contains(item.id) : draftSelection.contains(item.id)
                Button {
                    guard !card.isSubmitted else { return }
                    if isMulti {
                        if draftSelection.contains(item.id) { draftSelection.remove(item.id) } else { draftSelection.insert(item.id) }
                    } else {
                        Task { await submitSelection([item.id]) }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: picked ? "checkmark.circle.fill" : (card.isSlots ? "clock" : "circle"))
                            .appFont(15, weight: .medium)
                            .foregroundStyle(picked ? theme.accent : theme.textTertiary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.label)
                                .appFont(14.5, weight: picked ? .semibold : .regular)
                                .foregroundStyle(theme.textPrimary)
                            if let sub = item.subtitle, !sub.isEmpty {
                                Text(sub).appFont(12.5).foregroundStyle(theme.textSecondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(picked ? theme.accent.opacity(0.14) : theme.hover.opacity(0.6))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(picked ? theme.accent.opacity(0.5) : theme.surfaceBorder, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .disabled(busy || card.isSubmitted || !store.canWrite(message.chatId))
            }

            if isMulti, !card.isSubmitted {
                HStack {
                    Spacer()
                    Button("Auswahl bestätigen") {
                        Task { await submitSelection(Array(draftSelection)) }
                    }
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .disabled(draftSelection.isEmpty || busy)
                }
                .padding(.top, 4)
            }
        }
    }

    private func toggleChecklist(_ itemID: String) async {
        guard let svc = store.v15Service(for: message.chatId) else { return }
        busy = true
        defer { busy = false }
        do {
            let updated = try await svc.interactCard(messageID: message.id, itemID: itemID, selectedIDs: nil)
            store.upsert(updated)
        } catch {
            store.report(error)
        }
    }

    private func submitSelection(_ ids: [String]) async {
        guard !ids.isEmpty, let svc = store.v15Service(for: message.chatId) else { return }
        busy = true
        defer { busy = false }
        do {
            let updated = try await svc.interactCard(messageID: message.id, itemID: nil, selectedIDs: ids)
            store.upsert(updated)
        } catch {
            store.report(error)
        }
    }
}

// MARK: - Probelauf-Vorschaukarte im Chat (Dry-Run, App 1.5)

struct DryRunCardView: View {
    let preview: DryRunPreview
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @State private var expanded = true
    @State private var acting = false
    /// Nach „Routine aktivieren“ bzw. „Jetzt echt ausführen“: erledigt, kein zweiter echter Lauf per Doppeltipp
    @State private var done: Done?

    private enum Done { case activated, running }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "flask.fill")
                    .appFont(14, weight: .semibold)
                    .foregroundStyle(theme.accent)
                Text("Probelauf: \(preview.title)")
                    .appFont(15, weight: .semibold)
                    .foregroundStyle(theme.textPrimary)
                Spacer()
                Text("Nichts gesendet")
                    .appFont(11.5, weight: .semibold)
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(theme.accent.opacity(0.14), in: Capsule())
            }

            if let summary = preview.summary, !summary.isEmpty {
                MarkdownView(text: summary)
                    .appFont(14)
                    .foregroundStyle(theme.textPrimary)
            }

            if !preview.actions.isEmpty {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right").appFont(11, weight: .bold)
                        Text("Abgefangene Aktionen (\(preview.actions.count))")
                            .appFont(13, weight: .semibold)
                    }
                    .foregroundStyle(theme.textSecondary)
                }
                .buttonStyle(.plain)

                if expanded {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(preview.actions) { act in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(act.title)
                                    .appFont(13.5, weight: .medium)
                                    .foregroundStyle(theme.textPrimary)
                                if let d = act.details, !d.isEmpty {
                                    Text(d)
                                        .appFont(12.5)
                                        .foregroundStyle(theme.textSecondary)
                                        .lineLimit(4)
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(theme.groupedBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
            }

            if let rid = preview.routineId {
                Group {
                    if let done {
                        Label(done == .running ? "Routine aktiv · läuft jetzt echt" : "Routine aktiviert",
                              systemImage: "checkmark.circle.fill")
                            .appFont(13.5, weight: .semibold)
                            .foregroundStyle(theme.success)
                            .accessibilityAddTraits(.isStaticText)
                    } else {
                        // Schmale iPhones und große Schrift: untereinander statt abgeschnitten
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { actionButtons(rid) }
                            VStack(alignment: .leading, spacing: 8) { actionButtons(rid) }
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .themedCard(theme)
        .frame(maxWidth: theme.contentMaxWidth, alignment: .leading)
    }

    @ViewBuilder private func actionButtons(_ rid: String) -> some View {
        Button {
            Task { await activateAndRun(rid, runNow: false) }
        } label: {
            Label("Routine aktivieren", systemImage: "checkmark.circle")
                .lineLimit(1)
        }
        .buttonStyle(PillButtonStyle(kind: .primary))
        .fixedSize()
        .disabled(acting)

        Button {
            Task { await activateAndRun(rid, runNow: true) }
        } label: {
            Label("Jetzt echt ausführen", systemImage: "play.fill")
                .lineLimit(1)
        }
        .buttonStyle(PillButtonStyle(kind: .secondary))
        .fixedSize()
        .disabled(acting)
    }

    private func activateAndRun(_ rid: String, runNow: Bool) async {
        guard !acting, done == nil else { return }
        acting = true
        defer { acting = false }
        if await store.activateRoutine(id: rid, runNow: runNow) {
            withAnimation(.smooth(duration: 0.2)) { done = runNow ? .running : .activated }
        }
    }
}
