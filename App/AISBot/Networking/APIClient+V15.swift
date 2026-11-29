import Foundation

// MARK: - API-Protokoll und Client für AIS Scoops 1.5 (Server 1.5)

protocol V15Service: AnyObject {
    // Auslöser
    func triggers(botID: String) async throws -> [ScoopTrigger]
    func createTrigger(botID: String, draft: TriggerDraft) async throws -> ScoopTrigger
    func setTrigger(id: String, enabled: Bool) async throws -> ScoopTrigger
    func deleteTrigger(id: String) async throws
    func testTrigger(id: String) async throws
    // Braindump
    func analyzeBraindump(text: String, botID: String?) async throws -> BraindumpAnalysis
    func commitBraindump(items: [BraindumpItem], clientKey: String) async throws -> BraindumpCommitResponse
    // Interaktive Karten
    func interactCard(messageID: String, itemID: String?, selectedIDs: [String]?) async throws -> Message
    // Probelauf
    func dryRunRoutine(id: String) async throws
    func dryRunBot(botID: String, prompt: String, title: String?) async throws
    // Datei-Diffs & Rückgängig
    func taskChanges(taskID: String) async throws -> TaskChangesReport
    func rollbackTask(taskID: String) async throws -> TaskRollbackResult
    // Wissensbasis
    func knowledgeDocs(botID: String) async throws -> [KnowledgeDoc]
    func addKnowledgeNote(botID: String, title: String, content: String) async throws -> KnowledgeDoc
    func addKnowledgeURL(botID: String, url: String, title: String?) async throws -> KnowledgeDoc
    func uploadKnowledgeFile(botID: String, name: String, data: Data, mime: String) async throws -> KnowledgeDoc
    func reindexKnowledge(id: String) async throws -> KnowledgeDoc
    func deleteKnowledge(id: String) async throws
    func searchKnowledge(botID: String, query: String) async throws -> KnowledgeSearchResponse
    // Vorlagen-Galerie
    func templateGallery() async throws -> [(meta: GalleryTemplate, rawTemplate: Data)]
    // Privater Gast-Chat-Modus
    func setSharingChatMode(botID: String, mode: String) async throws -> SharingSettings
}

/// Fähigkeiten des Admin-Servers für Gäste (`GET /api/shared/me`).
protocol GuestCapabilityService: AnyObject {
    func guestHealth() async throws -> Health
}

extension APIClient: GuestCapabilityService {
    func guestHealth() async throws -> Health {
        /// Felder aus `/api/shared/me`, die auch für Gäste gelten (ohne `ok`)
        struct Me: Decodable {
            var version: String?
            var search: Bool?
            var messageEdit: Bool?
            var mute: Bool?
            var quietHours: Bool?
            var interactiveCards: Bool?
            var knowledge: Bool?
            var privateGuestChats: Bool?
        }
        let me = try await call("GET", "/api/shared/me", as: Me.self)
        return Health(ok: true, version: me.version, search: me.search, messageEdit: me.messageEdit, mute: me.mute,
                      quietHours: me.quietHours, interactiveCards: me.interactiveCards, knowledge: me.knowledge,
                      privateGuestChats: me.privateGuestChats)
    }
}

extension APIClient: V15Service {
    func triggers(botID: String) async throws -> [ScoopTrigger] {
        try await call("GET", "/api/bots/\(botID)/triggers", as: [ScoopTrigger].self)
    }

    func createTrigger(botID: String, draft: TriggerDraft) async throws -> ScoopTrigger {
        try await call("POST", "/api/bots/\(botID)/triggers", body: draft, as: ScoopTrigger.self)
    }

    func setTrigger(id: String, enabled: Bool) async throws -> ScoopTrigger {
        struct Body: Encodable { var enabled: Bool }
        return try await call("PATCH", "/api/triggers/\(id)", body: Body(enabled: enabled), as: ScoopTrigger.self)
    }

    func deleteTrigger(id: String) async throws {
        let _: OKResponse = try await call("DELETE", "/api/triggers/\(id)", as: OKResponse.self)
    }

    func testTrigger(id: String) async throws {
        struct Body: Encodable { var test = true }
        let _: OKResponse = try await call("POST", "/api/triggers/\(id)/test", body: Body(), as: OKResponse.self)
    }

    func analyzeBraindump(text: String, botID: String?) async throws -> BraindumpAnalysis {
        struct Body: Encodable { var text: String; var botId: String? }
        return try await call("POST", "/api/braindump/analyze", body: Body(text: text, botId: botID), as: BraindumpAnalysis.self)
    }

    /// `clientKey`: gleich für Wiederholungen desselben Braindumps, damit schon Angelegtes nicht doppelt entsteht
    func commitBraindump(items: [BraindumpItem], clientKey: String) async throws -> BraindumpCommitResponse {
        struct Body: Encodable { var items: [BraindumpItem]; var clientKey: String }
        return try await call("POST", "/api/braindump/commit", body: Body(items: items, clientKey: clientKey),
                              as: BraindumpCommitResponse.self)
    }

    func interactCard(messageID: String, itemID: String?, selectedIDs: [String]?) async throws -> Message {
        struct Body: Encodable { var itemId: String?; var selectedIds: [String]? }
        return try await call("POST", "/api/cards/\(messageID)/interact",
                              body: Body(itemId: itemID, selectedIds: selectedIDs), as: Message.self)
    }

    func dryRunRoutine(id: String) async throws {
        let _: OKResponse = try await call("POST", "/api/routines/\(id)/dry-run", as: OKResponse.self)
    }

    func dryRunBot(botID: String, prompt: String, title: String?) async throws {
        struct Body: Encodable { var prompt: String; var title: String? }
        let _: OKResponse = try await call("POST", "/api/bots/\(botID)/dry-run",
                                           body: Body(prompt: prompt, title: title), as: OKResponse.self)
    }

    func taskChanges(taskID: String) async throws -> TaskChangesReport {
        try await call("GET", "/api/tasks/\(taskID)/changes", as: TaskChangesReport.self)
    }

    func rollbackTask(taskID: String) async throws -> TaskRollbackResult {
        try await call("POST", "/api/tasks/\(taskID)/rollback", as: TaskRollbackResult.self)
    }

    func knowledgeDocs(botID: String) async throws -> [KnowledgeDoc] {
        try await call("GET", "/api/bots/\(botID)/knowledge", as: [KnowledgeDoc].self)
    }

    func addKnowledgeNote(botID: String, title: String, content: String) async throws -> KnowledgeDoc {
        struct Body: Encodable { var kind = "note"; var title: String; var content: String }
        return try await call("POST", "/api/bots/\(botID)/knowledge", body: Body(title: title, content: content), as: KnowledgeDoc.self)
    }

    func addKnowledgeURL(botID: String, url: String, title: String?) async throws -> KnowledgeDoc {
        struct Body: Encodable { var kind = "url"; var url: String; var title: String? }
        return try await call("POST", "/api/bots/\(botID)/knowledge", body: Body(url: url, title: title), as: KnowledgeDoc.self)
    }

    func uploadKnowledgeFile(botID: String, name: String, data: Data, mime: String) async throws -> KnowledgeDoc {
        try await uploadRaw(path: "/api/bots/\(botID)/knowledge", query: [URLQueryItem(name: "name", value: name)],
                            data: data, contentType: mime, as: KnowledgeDoc.self)
    }

    func reindexKnowledge(id: String) async throws -> KnowledgeDoc {
        try await call("POST", "/api/knowledge/\(id)/reindex", as: KnowledgeDoc.self)
    }

    func deleteKnowledge(id: String) async throws {
        let _: OKResponse = try await call("DELETE", "/api/knowledge/\(id)", as: OKResponse.self)
    }

    func searchKnowledge(botID: String, query: String) async throws -> KnowledgeSearchResponse {
        try await call("GET", "/api/bots/\(botID)/knowledge/search", query: [URLQueryItem(name: "q", value: query)],
                       as: KnowledgeSearchResponse.self)
    }

    func templateGallery() async throws -> [(meta: GalleryTemplate, rawTemplate: Data)] {
        let raw = try await rawGET("/api/templates/gallery")
        let dec = JSONCoding.makeDecoder()
        let metas = try dec.decode([GalleryTemplate].self, from: raw)
        let arr = (try? JSONSerialization.jsonObject(with: raw) as? [[String: Any]]) ?? []
        var out: [(GalleryTemplate, Data)] = []
        for (i, meta) in metas.enumerated() {
            if arr.indices.contains(i), let tplObj = arr[i]["template"],
               let tplData = try? JSONSerialization.data(withJSONObject: tplObj, options: [.sortedKeys]) {
                out.append((meta, tplData))
            }
        }
        return out
    }

    func setSharingChatMode(botID: String, mode: String) async throws -> SharingSettings {
        struct Body: Encodable { var chatMode: String }
        return try await call("PATCH", "/api/bots/\(botID)/sharing", body: Body(chatMode: mode), as: SharingSettings.self)
    }
}
