import Foundation

// MARK: - Datenmodelle für AIS Scoops 1.5 (Server 1.5)

// MARK: Interaktive Antwort-Karten

nonisolated struct InteractiveCardItem: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var label: String
    var subtitle: String?
    var checked: Bool?
    var value: String?
}

nonisolated struct InteractiveCard: Codable, Hashable, Sendable {
    var cardId: String
    /// choice | checklist | slots
    var cardType: String
    var title: String
    var multi: Bool?
    var items: [InteractiveCardItem]
    var selectedIds: [String]?
    var submitted: Bool?

    var isChecklist: Bool { cardType == "checklist" }
    var isSlots: Bool { cardType == "slots" }
    var isSubmitted: Bool { submitted == true }
    var checkedCount: Int { items.filter { $0.checked == true }.count }
}

// MARK: Probelauf (Dry-Run)

nonisolated struct DryRunAction: Codable, Hashable, Identifiable, Sendable {
    var kind: String
    var title: String
    var details: String?
    var id: String { "\(kind)|\(title)|\(details ?? "")" }
}

nonisolated struct DryRunPreview: Codable, Hashable, Sendable {
    var routineId: String?
    var title: String
    var summary: String?
    var actions: [DryRunAction]
    var costUsd: Double?
}

// MARK: Braindump

nonisolated struct BraindumpItem: Codable, Hashable, Identifiable, Sendable {
    var id: String
    /// task | draft | reminder | memory
    var kind: String
    var title: String
    var details: String
    var botId: String
    /// open | now | scheduled (nur für task)
    var startMode: String?
    var when: String?
    var sharedMemory: Bool?
}

nonisolated struct BraindumpAnalysis: Codable, Sendable {
    var summary: String
    var items: [BraindumpItem]
}

nonisolated struct BraindumpCommitResponse: Codable, Sendable {
    var ok: Bool
    var total: Int
    /// Server 1.5: angelegte, bei Wiederholung übersprungene und fehlgeschlagene Einträge
    var createdItemIds: [String]? = nil
    var skippedItemIds: [String]? = nil
    var failed: [Failure]? = nil

    nonisolated struct Failure: Codable, Hashable, Sendable {
        var id: String
        var title: String?
        var error: String?
    }
}

// MARK: Ereignis-Trigger

nonisolated struct TriggerConfig: Codable, Hashable, Sendable {
    var path: String?
    var pattern: String?
    var source: String?
    var match: String?
    var leadMinutes: Int?
    var asTask: Bool?
}

nonisolated struct ScoopTrigger: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var botId: String
    /// webhook | folder | event
    var kind: String
    var title: String
    var config: TriggerConfig?
    var prompt: String
    var enabled: Bool
    var lastFired: Date?
    var fireCount: Int?
    var createdAt: Date?
    var webhookPath: String?
    var webhookUrl: String?
    /// Nur direkt nach dem Anlegen eines Webhooks (einmalig)
    var secret: String?
}

nonisolated struct TriggerDraft: Encodable, Sendable {
    var kind: String
    var title: String
    var prompt: String
    var config: TriggerConfig?
    var enabled: Bool = true
}

// MARK: Datei-Diffs & Rückgängig (Aufgaben)

nonisolated struct TaskFileChange: Codable, Hashable, Identifiable, Sendable {
    var path: String
    /// added | modified | deleted
    var status: String
    var size: Int?
    var binary: Bool?
    var diff: String?
    var id: String { path }
}

nonisolated struct TaskChangesSummary: Codable, Hashable, Sendable {
    var added: Int
    var modified: Int
    var deleted: Int
    var total: Int { added + modified + deleted }
}

nonisolated struct TaskChangesReport: Codable, Hashable, Sendable {
    var available: Bool
    var capturedAt: Date?
    var rolledBackAt: Date?
    var canRollback: Bool?
    var summary: TaskChangesSummary
    var changes: [TaskFileChange]
}

nonisolated struct TaskRollbackResult: Codable, Sendable {
    var ok: Bool
    var removed: Int
    var restored: Int
    var rolledBackAt: Date?
}

// MARK: Wissensbasis

nonisolated struct KnowledgeDoc: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var botId: String
    /// note | file | url
    var kind: String
    var title: String
    var source: String?
    var mime: String?
    var size: Int?
    var chunkCount: Int?
    var createdAt: Date?
    var updatedAt: Date?
}

nonisolated struct KnowledgeSearchHit: Codable, Hashable, Identifiable, Sendable {
    var chunkId: String
    var docId: String
    var title: String
    var score: Double
    var text: String
    var id: String { chunkId }
}

nonisolated struct KnowledgeSearchResponse: Codable, Sendable {
    var query: String
    var hits: [KnowledgeSearchHit]
}

// MARK: Kuratierte Vorlagen-Galerie

nonisolated struct GalleryRequirement: Codable, Hashable, Identifiable, Sendable {
    var kind: String
    var id: String
    var name: String
    var note: String?
    var status: String?
}

nonisolated struct GalleryTemplate: Codable, Hashable, Identifiable, Sendable {
    var slug: String
    var category: String
    var tagline: String
    var name: String
    var label: String
    var description: String
    var appearance: Mascot
    var requires: [GalleryRequirement]?
    var skillsCount: Int?
    var routinesCount: Int?
    var id: String { slug }
}
