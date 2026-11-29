import SwiftUI
import UniformTypeIdentifiers

// MARK: - Wissensbasis („Aktenordner“) pro Scoop (App 1.5)

struct KnowledgePage: View {
    let bot: Bot
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme

    @State private var docs: [KnowledgeDoc] = []
    @State private var loading = true
    @State private var showAddNote = false
    @State private var showAddURL = false
    @State private var pickingFile = false
    @State private var query = ""
    @State private var hits: [KnowledgeSearchHit] = []
    @State private var searching = false
    /// Laden fehlgeschlagen: `unavailable` = älterer Server ohne Wissensbasis (404), sonst die Fehlermeldung
    @State private var unavailable = false
    @State private var loadError: String?

    private var isGuest: Bool { store.isGuestChat(bot.id) }

    var body: some View {
        Group {
            if unavailable {
                GroupedSection(footer: "Der Server kennt die Wissensbasis noch nicht. Sie kommt mit dem Update auf Server 1.5.") {
                    GroupedLabelRow(icon: "books.vertical", title: "Wissen nicht verfügbar", titleColor: theme.textSecondary)
                }
            } else if let loadError {
                GroupedSection(footer: loadError) {
                    Button { Task { await load() } } label: {
                        GroupedLabelRow(icon: "arrow.clockwise", iconColor: theme.accent, title: "Erneut laden")
                    }.buttonStyle(.plain)
                }
            } else {
                content
            }
        }
        .task(id: bot.id) { await load() }
        .sheet(isPresented: $showAddNote) {
            AddKnowledgeNoteSheet(bot: bot) { doc in docs.insert(doc, at: 0) }
                .environment(\.theme, theme).environment(store).preferredColorScheme(theme.preferredScheme)
        }
        .sheet(isPresented: $showAddURL) {
            AddKnowledgeURLSheet(bot: bot) { doc in docs.insert(doc, at: 0) }
                .environment(\.theme, theme).environment(store).preferredColorScheme(theme.preferredScheme)
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.pdf, .plainText, .utf8PlainText, .json, .commaSeparatedText, .data]) { result in
            switch result {
            case .success(let url): Task { await upload(url) }
            case .failure(let error): store.report(error)
            }
        }
    }

    @ViewBuilder private var content: some View {
        Group {
            if !isGuest {
                GroupedSection(footer: "Lege Handbücher, Preislisten, Notizen oder Webseiten ab. \(bot.name) durchsucht sie automatisch – auch für Gäste, ohne Zugriff auf deinen Rechner.") {
                    Button { showAddNote = true } label: {
                        GroupedLabelRow(icon: "note.text.badge.plus", iconColor: theme.accent, title: "Notiz hinzufügen") { DisclosureChevron() }
                    }.buttonStyle(.plain)
                    Button { pickingFile = true } label: {
                        GroupedLabelRow(icon: "doc.badge.plus", iconColor: theme.accent, title: "Datei oder PDF hochladen") { DisclosureChevron() }
                    }.buttonStyle(.plain)
                    Button { showAddURL = true } label: {
                        GroupedLabelRow(icon: "globe", iconColor: theme.accent, title: "Webseite hinzufügen") { DisclosureChevron() }
                    }.buttonStyle(.plain)
                }
            }

            if !docs.isEmpty {
                GroupedSection("Suche testen") {
                    HStack(spacing: 8) {
                        TextField("In der Wissensbasis suchen …", text: $query)
                            .textFieldStyle(.plain)
                            .appFont(14.5)
                            .onSubmit { Task { await runSearch() } }
                        if searching {
                            ProgressView().controlSize(.small)
                        } else if !query.isEmpty {
                            Button("Suchen") { Task { await runSearch() } }
                                .buttonStyle(PillButtonStyle(kind: .secondary))
                        }
                    }
                    .groupedRow()
                    ForEach(hits) { hit in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(hit.title).appFont(13, weight: .semibold).foregroundStyle(theme.accent)
                            Text(hit.text).appFont(13).foregroundStyle(theme.textPrimary).lineLimit(4)
                        }
                        .groupedRow(vertical: 8)
                    }
                }
            }

            if loading {
                GroupedSection {
                    HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }.groupedRow(vertical: 14)
                }
            } else if docs.isEmpty {
                GroupedSection("Dokumente") {
                    GroupedLabelRow(icon: "books.vertical", title: "Noch kein Wissen hinterlegt", titleColor: theme.textSecondary)
                }
            } else {
                GroupedSection("Dokumente (\(docs.count))", dividerInset: 50) {
                    ForEach(docs) { doc in
                        HStack(spacing: 12) {
                            Image(systemName: icon(for: doc.kind))
                                .appFont(15, weight: .medium)
                                .foregroundStyle(theme.textSecondary)
                                .scaledFrame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(doc.title).appFont(15, weight: .medium).foregroundStyle(theme.textPrimary)
                                Text(metaLine(doc)).appFont(12).foregroundStyle(theme.textSecondary)
                            }
                            Spacer()
                        }
                        .groupedRow(vertical: 10)
                        .contextMenu {
                            if !isGuest {
                                Button { Task { await reindex(doc) } } label: { Label("Neu indexieren", systemImage: "arrow.clockwise") }
                                Button(role: .destructive) { Task { await delete(doc) } } label: { Label("Löschen", systemImage: "trash") }
                            }
                        }
                    }
                }
            }
        }
    }

    private func icon(for kind: String) -> String {
        switch kind {
        case "url": "globe"
        case "file": "doc.text"
        default: "note.text"
        }
    }

    private func metaLine(_ doc: KnowledgeDoc) -> String {
        var parts: [String] = []
        if let c = doc.chunkCount { parts.append(String(localized: "\(c) Abschnitte")) }
        if let s = doc.size, s > 0 { parts.append(ByteCountFormatter.string(fromByteCount: Int64(s), countStyle: .file)) }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        loading = true
        defer { loading = false }
        guard let svc = store.v15Service(for: bot.id) else { return }
        do {
            docs = try await svc.knowledgeDocs(botID: bot.id)
            unavailable = false
            loadError = nil
        } catch let error as APIError where error.status == 404 && !error.fromServer {
            unavailable = true
        } catch {
            loadError = store.message(error)
        }
    }

    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let svc = store.v15Service(for: bot.id) else { hits = []; return }
        searching = true
        defer { searching = false }
        if let res = try? await svc.searchKnowledge(botID: bot.id, query: q) { hits = res.hits }
    }

    private func upload(_ url: URL) async {
        guard let svc = store.v15Service else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do { data = try Data(contentsOf: url) } catch {
            store.report(error)
            return
        }
        let mime = Self.mimeType(for: url)
        do {
            let doc = try await svc.uploadKnowledgeFile(botID: bot.id, name: url.lastPathComponent, data: data, mime: mime)
            docs.insert(doc, at: 0)
            store.showToast(String(localized: "„\(doc.title)“ zur Wissensbasis hinzugefügt"))
        } catch {
            store.report(error)
        }
    }

    /// MIME-Typ nach Dateiendung (PDF, Markdown, CSV, JSON …); Text ohne eigenen Typ als `text/plain`.
    static func mimeType(for url: URL) -> String {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return "application/octet-stream" }
        if let mime = type.preferredMIMEType { return mime }
        return type.conforms(to: .text) ? "text/plain" : "application/octet-stream"
    }

    private func reindex(_ doc: KnowledgeDoc) async {
        guard let svc = store.v15Service else { return }
        if let updated = try? await svc.reindexKnowledge(id: doc.id),
           let idx = docs.firstIndex(where: { $0.id == doc.id }) {
            docs[idx] = updated
            store.showToast(String(localized: "Neu indexiert"))
        }
    }

    private func delete(_ doc: KnowledgeDoc) async {
        guard let svc = store.v15Service else { return }
        do {
            try await svc.deleteKnowledge(id: doc.id)
            docs.removeAll { $0.id == doc.id }
        } catch {
            store.report(error)
        }
    }
}

private struct AddKnowledgeNoteSheet: View {
    let bot: Bot
    let onAdded: (KnowledgeDoc) -> Void
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var content = ""
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader("Notiz fürs Wissen", icon: "note.text.badge.plus") { dismiss() }
            ScrollView {
                GroupedStack {
                    GroupedSection("Dokument") {
                        TextField("Titel (z. B. Preisliste 2026)", text: $title).textFieldStyle(.plain).appFont(15).groupedRow()
                        TextField("Inhalt (Markdown oder Text) …", text: $content, axis: .vertical)
                            .textFieldStyle(.plain).lineLimit(6...18).appFont(14.5).groupedRow(vertical: 10)
                    }
                    if let error { Text(error).appFont(13).foregroundStyle(theme.danger) }
                }
                .padding(20)
            }
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.buttonStyle(PillButtonStyle(kind: .secondary))
                Button(saving ? "Speichere …" : "Speichern") { Task { await save() } }
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || content.trimmingCharacters(in: .whitespaces).isEmpty || saving)
            }
            .padding(.horizontal, 20).padding(.vertical, 14).background(theme.groupedBackground)
        }
        .background(theme.groupedBackground.ignoresSafeArea())
        #if os(macOS)
        .frame(width: 500, height: 500)
        #else
        .presentationDetents([.large])
        #endif
    }

    private func save() async {
        guard let svc = store.v15Service else { return }
        saving = true; error = nil
        defer { saving = false }
        do {
            let doc = try await svc.addKnowledgeNote(botID: bot.id, title: title, content: content)
            onAdded(doc)
            dismiss()
        } catch {
            self.error = store.message(error)
        }
    }
}

private struct AddKnowledgeURLSheet: View {
    let bot: Bot
    let onAdded: (KnowledgeDoc) -> Void
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var title = ""
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader("Webseite hinzufügen", icon: "globe") { dismiss() }
            ScrollView {
                GroupedStack {
                    GroupedSection("Adresse") {
                        TextField("https://…", text: $url).textFieldStyle(.plain).appFont(15).groupedRow()
                        TextField("Titel (optional)", text: $title).textFieldStyle(.plain).appFont(15).groupedRow()
                    }
                    if let error { Text(error).appFont(13).foregroundStyle(theme.danger) }
                }
                .padding(20)
            }
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.buttonStyle(PillButtonStyle(kind: .secondary))
                Button(saving ? "Lade …" : "Hinzufügen") { Task { await save() } }
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty || saving)
            }
            .padding(.horizontal, 20).padding(.vertical, 14).background(theme.groupedBackground)
        }
        .background(theme.groupedBackground.ignoresSafeArea())
        #if os(macOS)
        .frame(width: 460, height: 320)
        #else
        .presentationDetents([.medium])
        #endif
    }

    private func save() async {
        guard let svc = store.v15Service else { return }
        saving = true; error = nil
        defer { saving = false }
        do {
            let doc = try await svc.addKnowledgeURL(botID: bot.id, url: url, title: title.isEmpty ? nil : title)
            onAdded(doc)
            dismiss()
        } catch {
            self.error = store.message(error)
        }
    }
}
