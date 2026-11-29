import Foundation

/// Kompakter Stand für Widgets, den die App in den App-Group-Container schreibt.
/// Widgets rendern nur aus diesem Schnappschuss (kein Netzwerk).
nonisolated struct WidgetSnapshot: Codable, Hashable, Sendable {
    var generatedAt: Date
    var userName: String
    var bots: [WidgetBot]

    static let empty = WidgetSnapshot(generatedAt: .distantPast, userName: "", bots: [])

    /// Eigene Scoops (ohne die mit mir geteilten).
    var ownBots: [WidgetBot] { bots.filter { !$0.isShared } }

    /// Standardreihenfolge der eigenen Scoops (Widgets ohne Auswahl): angepinnt zuerst, dann zuletzt aktiv.
    /// Geteilte Scoops erscheinen nur, wenn man sie im Widget ausdrücklich auswählt.
    var orderedBots: [WidgetBot] {
        ownBots.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            return (a.lastMessageAt ?? .distantPast) > (b.lastMessageAt ?? .distantPast)
        }
    }

    var busyCount: Int { ownBots.filter(\.busy).count }

    func bot(_ id: String) -> WidgetBot? { bots.first { $0.id == id } }
}

nonisolated struct WidgetBot: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var label: String?
    var mascot: Mascot
    var pinned: Bool
    var busy: Bool
    /// Neueste Statuszeile des laufenden Laufs („Ist im Browser auf google.com“).
    var statusLine: String?
    var runStartedAt: Date?
    /// Lauf-ID des aktuellen Laufs (für Live-Aktivitäten), v1.1
    var runId: String?
    var unread: Int
    var lastMessagePreview: String?
    var lastMessageAt: Date?
    /// Mit mir geteilter Scoop (anderer Server). Optional, damit ältere Schnappschüsse lesbar bleiben.
    var shared: Bool? = nil

    var isShared: Bool { shared == true }

    var title: String {
        if let label, !label.isEmpty { return "\(name) · \(label)" }
        return name
    }

    var deepLink: URL { URL(string: "aisbot://bot/\(id)")! }
}

nonisolated enum SharedContainer {
    /// iOS: `group.com.ais.aisbot`. macOS: Team-präfixierte Gruppe, die ohne Provisioning-Profil
    /// funktioniert (für `group.`-Gruppen verlangt macOS ein Profil mit registriertem Gerät).
    static let appGroup = AppGroup.identifier  // iOS group.…, macOS Team-präfixiert (AppGroup)
    private static let fileName = "widget-snapshot.json"

    static var snapshotURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appending(path: fileName)
    }

    static func loadSnapshot() -> WidgetSnapshot? {
        guard let url = snapshotURL, let data = try? Data(contentsOf: url) else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try? d.decode(WidgetSnapshot.self, from: data)
    }

    @discardableResult
    static func save(_ snapshot: WidgetSnapshot) -> Bool {
        guard let url = snapshotURL else { return false }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        guard let data = try? e.encode(snapshot) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
