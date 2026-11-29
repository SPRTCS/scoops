import SwiftUI

// MARK: - Ereignis-Trigger (Webhooks, Ordner-Watcher, Ereignis-Regeln, App 1.5)

struct TriggersPage: View {
    let bot: Bot
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @State private var items: [ScoopTrigger] = []
    @State private var loading = true
    @State private var showCreate = false
    @State private var createdSecret: ScoopTrigger?
    /// Neu angelegter Webhook, dessen Geheimnis nach dem Schließen von „Neuer Auslöser“ gezeigt wird
    @State private var pendingSecret: ScoopTrigger?

    var body: some View {
        Group {
            // Termine nur, wenn der Server Ereignis-Auslöser anlegen kann (`trigger_kinds`)
            GroupedSection(footer: (store.serverHealth?.triggerKinds?.contains("event") ?? store.isMock)
                           ? String(localized: "Auslöser starten \(bot.name) automatisch bei Ereignissen – per Webhook, wenn neue Dateien in einem Ordner landen oder vor Terminen.")
                           : String(localized: "Auslöser starten \(bot.name) automatisch – per Webhook oder wenn neue Dateien in einem Ordner landen.")) {
                Button { showCreate = true } label: {
                    GroupedLabelRow(icon: "bolt.badge.plus", iconColor: theme.accent, title: "Neuer Auslöser") {
                        DisclosureChevron()
                    }
                }
                .buttonStyle(.plain)
            }

            if loading {
                GroupedSection {
                    HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }
                        .groupedRow(vertical: 14)
                }
            } else if items.isEmpty {
                GroupedSection("Auslöser") {
                    GroupedLabelRow(icon: "bolt", title: "Noch keine Auslöser", titleColor: theme.textSecondary)
                }
            } else {
                GroupedSection("Auslöser", dividerInset: 50) {
                    ForEach(items) { tr in
                        triggerRow(tr)
                    }
                }
            }
        }
        .task(id: bot.id) { await load() }
        // Das Geheimnis gibt es nur einmal: Das Blatt dafür erst öffnen, wenn „Neuer Auslöser“ ganz geschlossen ist
        // (zwei Blätter gleichzeitig verwirft SwiftUI sonst stillschweigend)
        .sheet(isPresented: $showCreate, onDismiss: {
            if let pending = pendingSecret {
                pendingSecret = nil
                createdSecret = pending
            }
        }) {
            CreateTriggerSheet(bot: bot) { created in
                items.insert(created, at: 0)
                if created.secret != nil { pendingSecret = created }
            }
            .environment(\.theme, theme).environment(store).preferredColorScheme(theme.preferredScheme)
        }
        .sheet(item: $createdSecret) { tr in
            WebhookSecretSheet(trigger: tr)
                .environment(\.theme, theme).preferredColorScheme(theme.preferredScheme)
        }
    }

    private func triggerRow(_ tr: ScoopTrigger) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon(for: tr.kind))
                .appFont(15, weight: .semibold)
                .foregroundStyle(tr.enabled ? theme.accent : theme.textTertiary)
                .scaledFrame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(tr.title).appFont(15, weight: .medium).foregroundStyle(theme.textPrimary)
                Text(subtitle(for: tr)).appFont(12.5).foregroundStyle(theme.textSecondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            Toggle(tr.title, isOn: Binding(
                get: { tr.enabled },
                set: { val in Task { await toggle(tr, enabled: val) } }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(theme.accent)
            #if os(macOS)
            .controlSize(.small)
            #endif
        }
        .groupedRow(vertical: 10)
        .contextMenu {
            Button { Task { await testFire(tr) } } label: { Label("Testen", systemImage: "play.fill") }
            if let url = tr.webhookUrl.map(WebhookSecretSheet.withoutSecret) {
                Button {
                    Clipboard.copy(url)
                    store.showToast(String(localized: "Webhook-URL kopiert"))
                } label: { Label("Webhook-URL kopieren", systemImage: "doc.on.doc") }
            }
            Divider()
            Button(role: .destructive) { Task { await remove(tr) } } label: { Label("Löschen", systemImage: "trash") }
        }
    }

    private func icon(for kind: String) -> String {
        switch kind {
        case "folder": "folder.badge.gearshape"
        case "event": "calendar.badge.exclamationmark"
        default: "link.badge.plus"
        }
    }

    private func subtitle(for tr: ScoopTrigger) -> String {
        var parts: [String] = []
        switch tr.kind {
        case "folder":
            let p = tr.config?.path ?? ""
            let pat = tr.config?.pattern ?? "*"
            parts.append("\(p) (\(pat))")
        case "event":
            parts.append(Self.sourceTitle(tr.config?.source))
        default:
            parts.append(tr.webhookPath ?? "Webhook")
        }
        if let n = tr.fireCount, n > 0 { parts.append(String(localized: "\(n)× ausgelöst")) }
        return parts.joined(separator: " · ")
    }

    /// Quelle eines Ereignis-Auslösers in Klartext (der Server liefert `calendar`, `mail`, `custom` …)
    static func sourceTitle(_ source: String?) -> String {
        switch source {
        case "calendar": String(localized: "Kalender")
        case "mail": String(localized: "Mail")
        case "custom": String(localized: "Benutzerdefiniert")
        case let other?: other.isEmpty ? String(localized: "Ereignis") : other
        case nil: String(localized: "Ereignis")
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        guard let svc = store.v15Service else { return }
        if let list = try? await svc.triggers(botID: bot.id) { items = list }
    }

    private func toggle(_ tr: ScoopTrigger, enabled: Bool) async {
        guard let svc = store.v15Service else { return }
        if let updated = try? await svc.setTrigger(id: tr.id, enabled: enabled),
           let idx = items.firstIndex(where: { $0.id == tr.id }) {
            items[idx] = updated
        }
    }

    private func testFire(_ tr: ScoopTrigger) async {
        guard let svc = store.v15Service else { return }
        do {
            try await svc.testTrigger(id: tr.id)
            store.showToast(String(localized: "Auslöser „\(tr.title)“ getestet"))
            await load()
        } catch {
            store.report(error)
        }
    }

    private func remove(_ tr: ScoopTrigger) async {
        guard let svc = store.v15Service else { return }
        do {
            try await svc.deleteTrigger(id: tr.id)
            items.removeAll { $0.id == tr.id }
        } catch {
            store.report(error)
        }
    }
}

private struct CreateTriggerSheet: View {
    let bot: Bot
    let onCreated: (ScoopTrigger) -> Void
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var kind = "webhook"
    @State private var title = ""
    @State private var prompt = ""
    @State private var folderPath = "~/Downloads"
    @State private var pattern = "*.pdf"
    @State private var eventSource = "calendar"
    @State private var asTask = false
    @State private var saving = false
    @State private var error: String?

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && !prompt.trimmingCharacters(in: .whitespaces).isEmpty && !saving
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader("Neuer Auslöser", icon: "bolt.badge.plus") { dismiss() }
            ScrollView {
                GroupedStack {
                    GroupedSection("Art") {
                        Picker("Art", selection: $kind) {
                            Text("Webhook").tag("webhook")
                            Text("Ordner").tag("folder")
                            // „Ereignis“ nur, wenn der Server es anlegen kann (`trigger_kinds`; Server 1.5: noch nicht)
                            if store.serverHealth?.triggerKinds?.contains("event") ?? store.isMock {
                                Text("Ereignis").tag("event")
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .groupedRow()
                    }
                    GroupedSection("Auslöser") {
                        TextField("Titel (z. B. Neue Belege)", text: $title).textFieldStyle(.plain).appFont(15).groupedRow()
                        TextField("Was soll \(bot.name) tun?", text: $prompt, axis: .vertical)
                            .textFieldStyle(.plain).lineLimit(3...8).appFont(15).groupedRow(vertical: 10)
                    }
                    if kind == "folder" {
                        GroupedSection("Ordner überwachen", footer: "Der Pfad muss innerhalb deines Home-Ordners liegen (z. B. ~/Downloads/Belege).") {
                            TextField("Pfad (z. B. ~/Downloads/Belege)", text: $folderPath).textFieldStyle(.plain).appFont(15).groupedRow()
                            TextField("Dateimuster (z. B. *.pdf)", text: $pattern).textFieldStyle(.plain).appFont(15).groupedRow()
                        }
                    } else if kind == "event" {
                        GroupedSection("Quelle") {
                            Picker("Quelle", selection: $eventSource) {
                                Text("Kalender").tag("calendar")
                                Text("Mail").tag("mail")
                                Text("Benutzerdefiniert").tag("custom")
                            }
                            .appFont(15).groupedRow()
                        }
                    }
                    GroupedSection {
                        Toggle("Als Hintergrund-Aufgabe starten", isOn: $asTask)
                            .appFont(15).tint(theme.accent).groupedRow()
                    }
                    if let error {
                        Text(error).appFont(13).foregroundStyle(theme.danger).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 20)
                .frame(maxWidth: 540).frame(maxWidth: .infinity)
            }
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.buttonStyle(PillButtonStyle(kind: .secondary))
                Button(saving ? "Speichere …" : "Anlegen") { Task { await save() } }
                    .buttonStyle(PillButtonStyle(kind: .primary)).disabled(!canSave)
            }
            .padding(.horizontal, 20).padding(.vertical, 14).background(theme.groupedBackground)
        }
        .background(theme.groupedBackground.ignoresSafeArea())
        #if os(macOS)
        .frame(width: 480, height: 540)
        #else
        .presentationDetents([.large])
        #endif
    }

    private func save() async {
        guard let svc = store.v15Service else { return }
        saving = true; error = nil
        defer { saving = false }
        let cfg = TriggerConfig(
            path: kind == "folder" ? folderPath : nil,
            pattern: kind == "folder" ? pattern : nil,
            source: kind == "event" ? eventSource : nil,
            asTask: asTask
        )
        do {
            let created = try await svc.createTrigger(botID: bot.id, draft: TriggerDraft(kind: kind, title: title, prompt: prompt, config: cfg))
            onCreated(created)
            dismiss()
        } catch {
            self.error = store.message(error)
        }
    }
}

struct WebhookSecretSheet: View {
    let trigger: ScoopTrigger
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    /// Adresse ohne `?secret=` (der Server nimmt das Geheimnis nur noch im Header an)
    static func withoutSecret(_ url: String) -> String {
        guard var comps = URLComponents(string: url), let items = comps.queryItems,
              items.contains(where: { $0.name.lowercased() == "secret" }) else { return url }
        let rest = items.filter { $0.name.lowercased() != "secret" }
        comps.queryItems = rest.isEmpty ? nil : rest
        return comps.string ?? url
    }

    private var address: String { Self.withoutSecret(trigger.webhookUrl ?? trigger.webhookPath ?? "") }

    private func curlExample(_ secret: String) -> String {
        "curl -X POST \"\(address)\" -H \"X-Scoops-Secret: \(secret)\" -H \"Content-Type: application/json\" -d '{}'"
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader("Webhook eingerichtet", icon: "key.fill") { dismiss() }
            ScrollView {
                GroupedStack {
                    GroupedSection("Adresse") {
                        HStack {
                            Text(address).appFont(13.5).textSelection(.enabled)
                            Spacer()
                            Button("Kopieren") { Clipboard.copy(address) }
                                .buttonStyle(PillButtonStyle(kind: .secondary))
                        }
                        .groupedRow(vertical: 10)
                    }
                    if let sec = trigger.secret {
                        GroupedSection("Geheimnis (nur einmal sichtbar)", footer: "Im Header „X-Scoops-Secret“ oder „Authorization: Bearer <Geheimnis>“ mitschicken.") {
                            HStack {
                                Text(sec).appFont(13.5, weight: .semibold).textSelection(.enabled)
                                Spacer()
                                Button("Kopieren") { Clipboard.copy(sec) }
                                    .buttonStyle(PillButtonStyle(kind: .primary))
                            }
                            .groupedRow(vertical: 10)
                        }
                        GroupedSection("Beispiel") {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(curlExample(sec))
                                    .font(.system(.footnote, design: .monospaced))
                                    .foregroundStyle(theme.textPrimary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                Button("Befehl kopieren") { Clipboard.copy(curlExample(sec)) }
                                    .buttonStyle(PillButtonStyle(kind: .secondary))
                            }
                            .groupedRow(vertical: 10)
                        }
                    }
                }
                .padding(20)
            }
        }
        .background(theme.groupedBackground.ignoresSafeArea())
        #if os(macOS)
        .frame(width: 520, height: 480)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }
}
