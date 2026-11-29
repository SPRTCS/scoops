import Foundation

// MARK: - Demo-/Mock-Unterstützung für AIS Scoops 1.5

extension MockService {
    /// `-mock -dryrundemo`: Vorschaukarte eines Probelaufs (Routine „Morgenbriefing“) als jüngste Nachricht
    static var dryRunDemoMessage: Message? {
        guard ProcessInfo.processInfo.arguments.contains("-dryrundemo") else { return nil }
        var meta = MessageMeta()
        meta.kind = "dry_run"
        meta.dryRun = DryRunPreview(
            routineId: "rt_1", title: demoText("Morgenbriefing", en: "Morning Briefing"),
            summary: demoText("Ich hätte drei Termine zusammengefasst und eine Mail an das Team geschickt.", en: "I would have summarized three meetings and emailed the team."),
            actions: [DryRunAction(kind: "mail", title: demoText("Mail an team@example.com", en: "Email to team@example.com"),
                                   details: demoText("Betreff: Dein Tag heute", en: "Subject: Your day today")),
                      DryRunAction(kind: "calendar", title: demoText("Termin verschieben", en: "Move a meeting"), details: nil)],
            costUsd: 0.02)
        return Message(id: "m_dryrun_demo", botId: "b_mila", role: .event, text: "", createdAt: Date(), meta: meta)
    }
}

extension MockService: V15Service {
    private static var mockTriggers: [String: [ScoopTrigger]] = [:]
    private static var mockKnowledge: [String: [KnowledgeDoc]] = [:]
    private static var mockChatMode: [String: String] = [:]

    func triggers(botID: String) async throws -> [ScoopTrigger] {
        if let list = Self.mockTriggers[botID] { return list }
        let sample = [
            ScoopTrigger(id: "tr_demo_1", botId: botID, kind: "folder", title: String(localized: "Belege sortieren"),
                         config: TriggerConfig(path: "~/Downloads/Belege", pattern: "*.pdf", asTask: false),
                         prompt: String(localized: "Benenne neue PDF-Rechnungen sauber um und fasse den Betrag zusammen."),
                         enabled: true, lastFired: Date().addingTimeInterval(-3600 * 5), fireCount: 4,
                         createdAt: Date().addingTimeInterval(-86400 * 3)),
            ScoopTrigger(id: "tr_demo_2", botId: botID, kind: "webhook", title: "Stripe Webhook",
                         config: TriggerConfig(asTask: false),
                         prompt: String(localized: "Melde neue Zahlungen kurz im Chat."),
                         enabled: true, lastFired: nil, fireCount: 0,
                         createdAt: Date().addingTimeInterval(-86400),
                         webhookPath: "/api/hooks/tr_demo_2", webhookUrl: "https://demo.scoops.local/api/hooks/tr_demo_2"),
            ScoopTrigger(id: "tr_demo_3", botId: botID, kind: "event", title: demoText("Neuer Termin", en: "New Meeting"),
                         config: TriggerConfig(source: "calendar", asTask: false),
                         prompt: demoText("Bereite mich auf neue Termine vor.", en: "Prepare me for new meetings."),
                         enabled: false, lastFired: nil, fireCount: 0,
                         createdAt: Date().addingTimeInterval(-3600)),
        ]
        Self.mockTriggers[botID] = sample
        return sample
    }

    func createTrigger(botID: String, draft: TriggerDraft) async throws -> ScoopTrigger {
        let id = "tr_\(UUID().uuidString.prefix(6))"
        let t = ScoopTrigger(id: id, botId: botID, kind: draft.kind, title: draft.title, config: draft.config,
                             prompt: draft.prompt, enabled: draft.enabled, lastFired: nil, fireCount: 0, createdAt: Date(),
                             webhookPath: draft.kind == "webhook" ? "/api/hooks/\(id)" : nil,
                             webhookUrl: draft.kind == "webhook" ? "https://demo.scoops.local/api/hooks/\(id)" : nil,
                             secret: draft.kind == "webhook" ? "demo_secret_\(id)" : nil)
        Self.mockTriggers[botID, default: []].insert(t, at: 0)
        return t
    }

    func setTrigger(id: String, enabled: Bool) async throws -> ScoopTrigger {
        for (bid, list) in Self.mockTriggers {
            if let idx = list.firstIndex(where: { $0.id == id }) {
                Self.mockTriggers[bid]?[idx].enabled = enabled
                return Self.mockTriggers[bid]![idx]
            }
        }
        throw APIError(status: 404, message: String(localized: "Auslöser nicht gefunden"))
    }

    func deleteTrigger(id: String) async throws {
        for bid in Self.mockTriggers.keys {
            Self.mockTriggers[bid]?.removeAll { $0.id == id }
        }
    }

    func testTrigger(id: String) async throws {}

    func analyzeBraindump(text: String, botID: String?) async throws -> BraindumpAnalysis {
        let target = botID ?? "b_mila"
        let parts = text.split(whereSeparator: { $0 == "\n" || $0 == "." || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 4 }
        let items: [BraindumpItem] = (parts.isEmpty ? [text] : Array(parts.prefix(8))).enumerated().map { idx, raw in
            let low = raw.lowercased()
            let kind: String =
                low.contains("merk") || low.contains("remember") ? "memory" :
                low.contains("erinner") || low.contains("remind") || low.contains("morgen") ? "reminder" :
                low.contains("mail") || low.contains("schreib") ? "draft" : "task"
            return BraindumpItem(id: "bd_\(idx + 1)", kind: kind, title: String(raw.prefix(60)), details: raw,
                                 botId: target, startMode: kind == "task" ? "open" : nil, when: nil, sharedMemory: false)
        }
        return BraindumpAnalysis(summary: String(localized: "\(items.count) Vorschläge aus deinem Braindump erkannt."), items: items)
    }

    func commitBraindump(items: [BraindumpItem], clientKey: String) async throws -> BraindumpCommitResponse {
        BraindumpCommitResponse(ok: true, total: items.count, createdItemIds: items.map(\.id))
    }

    func interactCard(messageID: String, itemID: String?, selectedIDs: [String]?) async throws -> Message {
        var meta = MessageMeta(kind: "interactive_card")
        meta.card = InteractiveCard(cardId: "crd_demo", cardType: itemID != nil ? "checklist" : "choice",
                                    title: String(localized: "Auswahl"), multi: false,
                                    items: [InteractiveCardItem(id: itemID ?? "opt_1", label: "OK", checked: true)],
                                    selectedIds: selectedIDs, submitted: selectedIDs != nil)
        return Message(id: messageID, botId: "b_mila", role: .event, text: String(localized: "Auswahl"), createdAt: Date(), meta: meta)
    }

    func dryRunRoutine(id: String) async throws {}
    func dryRunBot(botID: String, prompt: String, title: String?) async throws {}

    func taskChanges(taskID: String) async throws -> TaskChangesReport {
        TaskChangesReport(
            available: true, capturedAt: Date().addingTimeInterval(-300), rolledBackAt: nil, canRollback: true,
            summary: TaskChangesSummary(added: 1, modified: 1, deleted: 0),
            changes: [
                TaskFileChange(path: "bericht.md", status: "added", size: 420, binary: false,
                               diff: "--- /dev/null\n+++ b/bericht.md\n@@ -0,0 +1,3 @@\n+# Ergebnis\n+- Option A empfohlen\n+- Kosten im Budget\n"),
                TaskFileChange(path: "notizen.txt", status: "modified", size: 180, binary: false,
                               diff: "--- a/notizen.txt\n+++ b/notizen.txt\n@@ -1,2 +1,2 @@\n-Entwurf offen\n+Entwurf abgeschlossen\n"),
            ]
        )
    }

    func rollbackTask(taskID: String) async throws -> TaskRollbackResult {
        TaskRollbackResult(ok: true, removed: 1, restored: 1, rolledBackAt: Date())
    }

    func knowledgeDocs(botID: String) async throws -> [KnowledgeDoc] {
        if let docs = Self.mockKnowledge[botID] { return docs }
        let sample = [
            KnowledgeDoc(id: "kn_demo_1", botId: botID, kind: "note", title: String(localized: "Marken-Leitfaden"),
                         source: "", mime: "text/markdown", size: 1840, chunkCount: 3,
                         createdAt: Date().addingTimeInterval(-86400 * 4), updatedAt: Date().addingTimeInterval(-86400)),
        ]
        Self.mockKnowledge[botID] = sample
        return sample
    }

    func addKnowledgeNote(botID: String, title: String, content: String) async throws -> KnowledgeDoc {
        let doc = KnowledgeDoc(id: "kn_\(UUID().uuidString.prefix(6))", botId: botID, kind: "note", title: title,
                               source: "", mime: "text/markdown", size: content.utf8.count, chunkCount: 1,
                               createdAt: Date(), updatedAt: Date())
        Self.mockKnowledge[botID, default: []].insert(doc, at: 0)
        return doc
    }

    func addKnowledgeURL(botID: String, url: String, title: String?) async throws -> KnowledgeDoc {
        let doc = KnowledgeDoc(id: "kn_\(UUID().uuidString.prefix(6))", botId: botID, kind: "url",
                               title: title ?? url, source: url, mime: "text/plain", size: 2400, chunkCount: 3,
                               createdAt: Date(), updatedAt: Date())
        Self.mockKnowledge[botID, default: []].insert(doc, at: 0)
        return doc
    }

    func uploadKnowledgeFile(botID: String, name: String, data: Data, mime: String) async throws -> KnowledgeDoc {
        let doc = KnowledgeDoc(id: "kn_\(UUID().uuidString.prefix(6))", botId: botID, kind: "file",
                               title: name, source: name, mime: mime, size: data.count, chunkCount: 2,
                               createdAt: Date(), updatedAt: Date())
        Self.mockKnowledge[botID, default: []].insert(doc, at: 0)
        return doc
    }

    func reindexKnowledge(id: String) async throws -> KnowledgeDoc {
        for list in Self.mockKnowledge.values {
            if let d = list.first(where: { $0.id == id }) { return d }
        }
        throw APIError(status: 404, message: String(localized: "Dokument nicht gefunden"))
    }

    func deleteKnowledge(id: String) async throws {
        for bid in Self.mockKnowledge.keys {
            Self.mockKnowledge[bid]?.removeAll { $0.id == id }
        }
    }

    func searchKnowledge(botID: String, query: String) async throws -> KnowledgeSearchResponse {
        KnowledgeSearchResponse(query: query, hits: [
            KnowledgeSearchHit(chunkId: "kc_1", docId: "kn_demo_1", title: String(localized: "Marken-Leitfaden"),
                               score: 0.87, text: String(localized: "Ruhiger, präziser Tonfall – kurze Sätze ohne Floskeln.")),
        ])
    }

    func templateGallery() async throws -> [(meta: GalleryTemplate, rawTemplate: Data)] {
        let sample = GalleryTemplate(
            slug: "morgenbriefing", category: String(localized: "Alltag"),
            tagline: String(localized: "Termine, Mails und Top-3-Prioritäten jeden Morgen"),
            name: "Mona", label: String(localized: "Morgenbriefing"),
            description: String(localized: "Fasst jeden Werktag um 7:30 zusammen, was heute ansteht."),
            appearance: Mascot(shape: "circle", color: "#FBBA10", eyes: "lashes", accessory: "headset"),
            requires: [GalleryRequirement(kind: "app", id: "gmail", name: "Gmail", note: nil, status: "connected")],
            skillsCount: 1, routinesCount: 1
        )
        return [(sample, MockTemplates.sampleFile)]
    }

    func setSharingChatMode(botID: String, mode: String) async throws -> SharingSettings {
        Self.mockChatMode[botID] = mode
        var cur = try await sharingSettings(botID: botID)
        cur.chatMode = mode
        return cur
    }
}
