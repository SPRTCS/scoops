import SwiftUI
import UniformTypeIdentifiers

// MARK: - Braindump-Kachel neben „Heute“ (Seitenleiste, App 1.5)

/// Kompakter Braindump-Button direkt rechts neben der schmaleren „Heute“-Kachel, in passender Kachelform
/// (`RoundedRectangle(cornerRadius: 18)`, `theme.pinnedTile`).
struct BraindumpSidebarTile: View {
    var standalone = false
    /// Untereinander mit „Heute“ (große Schrift): volle Breite statt fester Kachelbreite
    var fillsWidth = false
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        Button { store.showBraindump = true } label: {
            VStack(spacing: standalone ? 6 : 5) {
                Image(systemName: "waveform.badge.plus")
                    .appFont(standalone ? 22 : 18, weight: .semibold)
                    .foregroundStyle(theme.accent)
                Text("Braindump")
                    .appFont(standalone ? 12.5 : 11, weight: .semibold)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            // Wächst mit der Textgröße (Dynamic Type), statt „Braindump“ abzuschneiden
            .modifier(BraindumpTileWidth(base: standalone ? 92 : 76, fills: fillsWidth))
            .frame(maxHeight: .infinity)
            .padding(.vertical, standalone ? 12 : 10)
            .padding(.horizontal, 6)
            .background(shape.fill(theme.pinnedTile))
            .overlay(shape.strokeBorder(theme.accent.opacity(0.22), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(HoverButtonStyle(radius: 18))
        .accessibilityLabel("Braindump aufnehmen")
        .accessibilityHint("Sprachnotiz oder Gedanken direkt in Aufgaben, Entwürfe und Erinnerungen verwandeln")
        #if os(macOS)
        .help("Braindump (⇧⌘B)")
        #endif
    }
}

/// Kachelbreite: wächst mit der Textgröße, bei `fills` volle Breite
private struct BraindumpTileWidth: ViewModifier {
    let base: CGFloat
    let fills: Bool

    func body(content: Content) -> some View {
        if fills {
            content.frame(maxWidth: .infinity)
        } else {
            content.scaledFrame(width: base, relativeTo: .caption)
        }
    }
}

// MARK: - Braindump-Blatt (Aufnehmen / Einfügen → Aktionskarten prüfen → Anlegen)

struct BraindumpSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var dictation = Dictation()
    @State private var text = ""
    /// Getippter Text beim Start des Diktats: das Transkript wird angehängt, nicht ersetzt
    @State private var textBeforeDictation = ""
    @State private var targetBotID: String = ""
    @State private var recordingSeconds = 0
    @State private var timerTask: Task<Void, Never>?
    @State private var analyzing = false
    @State private var committing = false
    @State private var analysis: BraindumpAnalysis?
    @State private var items: [BraindumpItem] = []
    @State private var selectedIDs: Set<String> = []
    @State private var error: String?
    /// Gleich für Wiederholungen dieses Braindumps: schon Angelegtes legt der Server nicht doppelt an
    @State private var commitKey = UUID().uuidString

    private var canAnalyze: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !analyzing && !dictation.isRecording
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader("Braindump", icon: "waveform.badge.plus") {
                dictation.stop()
                dismiss()
            }
            ScrollView {
                GroupedStack {
                    if let analysis {
                        reviewSection(analysis)
                    } else {
                        captureSection
                    }
                    if let error {
                        Text(error)
                            .appFont(13.5)
                            .foregroundStyle(theme.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 24)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            footer
        }
        .background(theme.groupedBackground.ignoresSafeArea())
        .onAppear {
            if targetBotID.isEmpty {
                targetBotID = store.bots.first(where: \.primary)?.id ?? store.bots.first?.id ?? ""
            }
        }
        .onDisappear {
            timerTask?.cancel()
            dictation.stop()
        }
        .onChange(of: dictation.transcript) { _, newValue in
            if dictation.isRecording, !newValue.isEmpty {
                text = Self.appending(newValue, to: textBeforeDictation)
            }
        }
        #if os(macOS)
        .frame(width: 540, height: 640)
        #else
        .presentationDetents([.large])
        #endif
    }

    // MARK: Schritt 1 – Einsprechen oder tippen

    private var captureSection: some View {
        Group {
            GroupedSection(footer: "Sprich frei darauf los oder füge Notizen ein. Deine Scoops machen daraus Aufgaben, Entwürfe, Erinnerungen und Gedächtnis-Einträge.") {
                VStack(spacing: 14) {
                    Button { toggleRecording() } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                Circle()
                                    .fill((dictation.isRecording ? theme.danger : theme.accent).opacity(0.16))
                                    .scaledFrame(44)
                                Image(systemName: dictation.isRecording ? "stop.fill" : "mic.fill")
                                    .appFont(18, weight: .semibold)
                                    .foregroundStyle(dictation.isRecording ? theme.danger : theme.accent)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(dictation.isRecording ? "Aufnahme beenden" : "Sprachnotiz aufnehmen")
                                    .appFont(15.5, weight: .semibold)
                                    .foregroundStyle(theme.textPrimary)
                                Text(dictation.isRecording
                                     ? String(localized: "Läuft · \(formattedDuration)")
                                     : String(localized: "Tippen zum Starten (Diktat auf dem Gerät)"))
                                    .appFont(13)
                                    .foregroundStyle(dictation.isRecording ? theme.danger : theme.textSecondary)
                            }
                            Spacer()
                            if dictation.isRecording {
                                levelBars
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .groupedRow(vertical: 12)

                    TextField("Oder Gedanken, Meeting-Notizen, To-dos hier eintippen …", text: $text, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(5...16)
                        .appFont(15)
                        .groupedRow(vertical: 12)
                }
            }

            if !store.bots.isEmpty {
                GroupedSection("Standard-Scoop") {
                    Picker("Standard-Scoop", selection: $targetBotID) {
                        ForEach(store.bots) { bot in
                            Text(bot.name).tag(bot.id)
                        }
                    }
                    .appFont(15)
                    .groupedRow()
                }
            }
        }
    }

    private var levelBars: some View {
        HStack(spacing: 3) {
            ForEach(0..<4, id: \.self) { i in
                let h = max(6, min(26, CGFloat(dictation.level) * CGFloat(14 + i * 6) + 6))
                Capsule()
                    .fill(theme.danger)
                    .frame(width: 4, height: h)
                    .animation(.easeOut(duration: 0.1), value: dictation.level)
            }
        }
    }

    // MARK: Schritt 2 – Aktionskarten prüfen

    private func reviewSection(_ analysis: BraindumpAnalysis) -> some View {
        Group {
            GroupedSection {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").appFont(16, weight: .semibold).foregroundStyle(theme.accent)
                    Text(analysis.summary)
                        .appFont(14, weight: .medium)
                        .foregroundStyle(theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .groupedRow(vertical: 12)
            }

            GroupedSection("Erkannte Aktionen", footer: "Wähle aus, was angelegt werden soll. Alles bleibt prüfbar – nichts wird ungefragt nach außen gesendet.") {
                ForEach($items) { $item in
                    let isOn = selectedIDs.contains(item.id)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 10) {
                            Button {
                                if isOn { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
                            } label: {
                                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                    .appFont(20)
                                    .foregroundStyle(isOn ? theme.accent : theme.textTertiary)
                                    .scaledFrame(44, relativeTo: .body)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(-12)
                            .accessibilityLabel(item.title.isEmpty ? String(localized: "Aktion anlegen") : String(localized: "„\(item.title)“ anlegen"))
                            .accessibilityValue(isOn ? String(localized: "Ausgewählt") : String(localized: "Nicht ausgewählt"))
                            .accessibilityAddTraits(isOn ? [.isSelected] : [])

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    kindBadge(item.kind)
                                    if let bot = store.bot(item.botId) {
                                        Text(bot.name)
                                            .appFont(12, weight: .medium)
                                            .foregroundStyle(theme.textSecondary)
                                    }
                                    Spacer()
                                    if !store.bots.isEmpty {
                                        Menu {
                                            ForEach(store.bots) { b in
                                                Button {
                                                    item.botId = b.id
                                                } label: {
                                                    if b.id == item.botId {
                                                        Label(b.name, systemImage: "checkmark")
                                                    } else {
                                                        Text(b.name)
                                                    }
                                                }
                                            }
                                        } label: {
                                            Image(systemName: "person.crop.circle")
                                                .appFont(13)
                                                .foregroundStyle(theme.textTertiary)
                                        }
                                        .menuStyle(.borderlessButton)
                                        .fixedSize()
                                        .accessibilityLabel("Scoop wählen")
                                        .accessibilityValue(store.bot(item.botId)?.name ?? String(localized: "Keiner"))
                                    }
                                }
                                TextField("Titel", text: $item.title)
                                    .textFieldStyle(.plain)
                                    .appFont(15, weight: .semibold)
                                    .foregroundStyle(theme.textPrimary)
                                TextField("Details", text: $item.details, axis: .vertical)
                                    .textFieldStyle(.plain)
                                    .lineLimit(1...4)
                                    .appFont(13.5)
                                    .foregroundStyle(theme.textSecondary)
                            }
                        }
                    }
                    .opacity(isOn ? 1 : 0.45)
                    .groupedRow(vertical: 10)
                }
            }
        }
    }

    private func kindBadge(_ kind: String) -> some View {
        let info: (String, String, Color) = switch kind {
        case "task": (String(localized: "Aufgabe"), "checklist", theme.accent)
        case "draft": (String(localized: "Entwurf"), "envelope.badge", theme.warning)
        case "reminder": (String(localized: "Erinnerung"), "bell.fill", theme.success)
        default: (String(localized: "Gedächtnis"), "brain", theme.textSecondary)
        }
        return Label(info.0, systemImage: info.1)
            .appFont(11.5, weight: .semibold)
            .foregroundStyle(info.2)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(info.2.opacity(0.14), in: Capsule())
    }

    // MARK: Fußzeile

    private var footer: some View {
        HStack(spacing: 10) {
            if analysis != nil {
                Button("Zurück") {
                    withAnimation(.snappy(duration: 0.2)) {
                        analysis = nil
                        items = []
                        selectedIDs = []
                    }
                }
                .buttonStyle(PillButtonStyle(kind: .secondary))
            } else {
                Button("Abbrechen") {
                    dictation.stop()
                    dismiss()
                }
                .buttonStyle(PillButtonStyle(kind: .secondary))
            }
            Spacer()
            if analysis == nil {
                Button {
                    Task { await runAnalyze() }
                } label: {
                    if analyzing {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Zerlege …") }
                    } else {
                        Label("In Aktionen zerlegen", systemImage: "sparkles")
                    }
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .disabled(!canAnalyze)
            } else {
                let count = selectedIDs.count
                Button {
                    Task { await runCommit() }
                } label: {
                    if committing {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Lege an …") }
                    } else {
                        Text("Ausgewählte anlegen (\(count))")
                    }
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .disabled(count == 0 || committing)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(theme.groupedBackground)
    }

    // MARK: Aktionen

    private var formattedDuration: String {
        String(format: "%d:%02d", recordingSeconds / 60, recordingSeconds % 60)
    }

    private func toggleRecording() {
        error = nil
        if dictation.isRecording {
            timerTask?.cancel()
            dictation.stop()
            if !dictation.transcript.isEmpty { text = Self.appending(dictation.transcript, to: textBeforeDictation) }
            return
        }
        textBeforeDictation = text
        Task {
            if let err = await dictation.start(continuous: true) {
                error = err
                return
            }
            recordingSeconds = 0
            timerTask?.cancel()
            timerTask = Task {
                while !Task.isCancelled && dictation.isRecording {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { break }
                    recordingSeconds += 1
                }
            }
        }
    }

    /// Diktat an bereits getippten Text anhängen (neue Zeile bzw. Leerzeichen dazwischen)
    static func appending(_ transcript: String, to base: String) -> String {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return transcript }
        let separator = base.hasSuffix("\n") || base.hasSuffix(" ") ? "" : (base.contains("\n") ? "\n" : " ")
        return base + separator + transcript
    }

    private func runAnalyze() async {
        guard let svc = store.v15Service else {
            error = String(localized: "Keine Verbindung zum Server.")
            return
        }
        analyzing = true
        error = nil
        defer { analyzing = false }
        do {
            let res = try await svc.analyzeBraindump(text: text, botID: targetBotID.isEmpty ? nil : targetBotID)
            withAnimation(.snappy(duration: 0.2)) {
                analysis = res
                items = res.items
                selectedIDs = Set(res.items.map(\.id))
            }
        } catch {
            self.error = store.message(error)
        }
    }

    private func runCommit() async {
        guard let svc = store.v15Service else { return }
        let chosen = items.filter { selectedIDs.contains($0.id) }
        guard !chosen.isEmpty else { return }
        committing = true
        error = nil
        defer { committing = false }
        do {
            let res = try await svc.commitBraindump(items: chosen, clientKey: commitKey)
            store.refreshToday()
            let failed = res.failed ?? []
            if failed.isEmpty {
                store.showToast(String(localized: "\(res.total) Aktionen aus dem Braindump angelegt"))
                dismiss()
            } else {
                // Angelegtes abwählen, Fehlgeschlagenes bleibt ausgewählt zum erneuten Versuch (gleicher Schlüssel)
                let done = Set((res.createdItemIds ?? []) + (res.skippedItemIds ?? []))
                selectedIDs.subtract(done)
                let titles = failed.map { $0.title ?? $0.id }.joined(separator: ", ")
                self.error = String(localized: "Nicht angelegt: \(titles). Erneut versuchen legt nur diese an.")
            }
        } catch {
            self.error = store.message(error)
        }
    }
}
