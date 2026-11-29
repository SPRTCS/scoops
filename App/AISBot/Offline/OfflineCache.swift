import CryptoKit
import Foundation

// MARK: - Offline-Cache & Sende-Warteschlange (App 1.5)

/// Gemeinsame Ablage für Offline-Cache und Sende-Warteschlange: Application Support, nicht im Backup
/// (`isExcludedFromBackup`), keine App-Gruppe. Je Server ein eigener Schlüssel: Konto-Server über ihre
/// Convex-ID (übersteht einen neuen Port), sonst die Adresse.
nonisolated enum OfflineStore {
    static let base: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return dir.appending(path: Bundle.main.bundleIdentifier ?? "com.ais.aisbot", directoryHint: .isDirectory)
    }()

    static var writeOptions: Data.WritingOptions {
        #if os(iOS)
        [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        [.atomic]
        #endif
    }

    /// Schlüssel für einen Server: `cloudServerID ?? serverURL` (leer bei Demo oder ohne Server).
    @MainActor static func key(for settings: ConnectionSettings) -> String {
        guard !settings.isMock else { return "" }
        if let id = settings.cloudServerID, !id.isEmpty { return "cloud:" + id }
        return settings.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Schlüssel eines Konto-Servers aus „Deine Server“ (gleich wie `key(for:)`).
    static func key(cloudServerID id: String) -> String { "cloud:" + id }

    static func hash(_ server: String) -> String {
        SHA256.hash(data: Data(server.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Ordner anlegen und vom Backup ausnehmen (Verläufe gehören nicht in iCloud-/Finder-Backups).
    static func prepare(_ dir: URL) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path(percentEncoded: false)) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        var url = dir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// Fehler ohne Verbindung zum Server (kein Netz, Zeitüberschreitung, Server nicht erreichbar). Nur dann gilt der
    /// Offline-Cache und nur dann darf eine Nachricht in die Warteschlange; eine HTTP-Antwort heißt: Der Server war da.
    @MainActor static func isTransportError(_ error: Error) -> Bool {
        if error is URLError { return true }
        if let api = error as? APIError { return api.status == 0 }
        return (error as NSError).domain == NSURLErrorDomain
    }

    /// Server lehnt die Anmeldung ab (401/403): Cache und Warteschlange dieses Servers gelten nicht mehr.
    @MainActor static func isAuthError(_ error: Error) -> Bool {
        if let api = error as? APIError { return api.status == 401 || api.status == 403 }
        if let cloud = error as? CloudError { return cloud.isUnauthorized }
        return false
    }

    /// Alles Gespeicherte löschen (Abmelden), außer dem Server mit `keeping` (eine Token-Verbindung bleibt bestehen).
    static func clearAll(keeping: String? = nil) {
        ChatOutbox.clearAll(keeping: keeping)
        Task { await OfflineCacheWriter.shared.clearAll(keeping: keeping) }
    }
}

/// Lokaler Lese-Cache pro Server: speichert Scoops, Gruppen und die letzten 50 Nachrichten je Chat atomar auf der Platte,
/// damit Verläufe im Flugmodus oder bei schlafendem Heim-Mac sofort lesbar bleiben.
nonisolated enum OfflineCache {
    struct Snapshot: Codable, Sendable {
        var savedAt: Date
        var bots: [Bot]
        var groups: [ChatGroup]
        var messages: [String: [Message]]
    }

    static let messagesPerChat = 50

    private static let root = OfflineStore.base.appending(path: "OfflineCache", directoryHint: .isDirectory)

    private static func dir(for server: String) -> URL {
        root.appending(path: OfflineStore.hash(server), directoryHint: .isDirectory)
    }

    private static func fileURL(for server: String) -> URL {
        dir(for: server).appending(path: "snapshot.json")
    }

    static func load(server: String) -> Snapshot? {
        guard !server.isEmpty, let data = try? Data(contentsOf: fileURL(for: server)) else { return nil }
        return try? JSONCoding.makeDecoder().decode(Snapshot.self, from: data)
    }

    /// Schreibt den Stand und führt ihn mit dem gespeicherten zusammen: Chats, die gerade nicht im Speicher sind
    /// (nach dem Verbinden noch nicht geöffnet), behalten ihre Nachrichten. Gelöschte Chats fallen heraus.
    /// Läuft auf `OfflineCacheWriter`, nie auf dem MainActor.
    fileprivate static func saveMerged(server: String, bots: [Bot], groups: [ChatGroup], messages: [String: [Message]]) {
        guard !server.isEmpty else { return }
        let known = Set(bots.map(\.id) + groups.map(\.id))
        var merged = load(server: server)?.messages ?? [:]
        for (cid, list) in messages {
            let sent = list.filter { $0.localState == nil }
            // Ein leerer Chat im Speicher (Laden fehlgeschlagen) überschreibt keinen gespeicherten Verlauf
            if sent.isEmpty, merged[cid]?.isEmpty == false { continue }
            merged[cid] = sent
        }
        merged = merged.filter { known.contains($0.key) }.mapValues { Array($0.suffix(messagesPerChat)) }
        let snap = Snapshot(savedAt: Date(), bots: bots, groups: groups, messages: merged)
        guard let data = try? JSONCoding.makeEncoder().encode(snap) else { return }
        OfflineStore.prepare(root)
        try? FileManager.default.createDirectory(at: dir(for: server), withIntermediateDirectories: true)
        try? data.write(to: fileURL(for: server), options: OfflineStore.writeOptions)
    }

    fileprivate static func clearSync(server: String) {
        guard !server.isEmpty else { return }
        try? FileManager.default.removeItem(at: dir(for: server))
    }

    fileprivate static func clearAllSync(keeping: String?) {
        let keep = keeping.flatMap { $0.isEmpty ? nil : OfflineStore.hash($0) }
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for item in items where item.lastPathComponent != keep {
            try? FileManager.default.removeItem(at: item)
        }
    }

    /// Cache eines Servers löschen (Trennen, Abmelden, Server entfernt, Anmeldung abgelehnt). Läuft in derselben
    /// Reihenfolge wie die Schreibvorgänge, damit ein gerade laufendes Speichern ihn nicht wieder anlegt.
    static func clear(server: String) {
        guard !server.isEmpty else { return }
        Task { await OfflineCacheWriter.shared.clear(server: server) }
    }
}

/// Schreibt den Offline-Cache nacheinander und abseits des MainActors (Kodieren und Schreiben).
actor OfflineCacheWriter {
    static let shared = OfflineCacheWriter()

    func save(server: String, bots: [Bot], groups: [ChatGroup], messages: [String: [Message]]) {
        OfflineCache.saveMerged(server: server, bots: bots, groups: groups, messages: messages)
    }

    func clear(server: String) {
        OfflineCache.clearSync(server: server)
    }

    func clearAll(keeping: String?) {
        OfflineCache.clearAllSync(keeping: keeping)
    }
}

/// Persistente Sende-Warteschlange für Nachrichten, die ohne Verbindung zum Server abgeschickt wurden.
nonisolated enum ChatOutbox {
    struct Entry: Codable, Identifiable, Equatable, Sendable {
        var id: String
        /// Server, für den die Nachricht bestimmt war (`OfflineStore.key`), beim Einreihen festgehalten
        var server: String?
        var chatID: String
        var text: String
        var voice: Bool
        var fileIDs: [String]
        var replyTo: ReplyRef?
        var taskOptions: TaskOptions?
        var createdAt: Date

        /// Lokale Blase dieser Nachricht (Status „Nicht gesendet“ bzw. „Wird gesendet …“)
        func message(state: Message.LocalState) -> Message {
            var meta = MessageMeta(fileIds: fileIDs.isEmpty ? nil : fileIDs)
            if voice { meta.voice = true }
            meta.replyTo = replyTo
            meta.taskOptions = taskOptions
            var m = Message(id: id, botId: chatID, role: .user, text: text, createdAt: createdAt, meta: meta)
            m.localState = state
            return m
        }
    }

    private static let root = OfflineStore.base.appending(path: "ChatOutbox", directoryHint: .isDirectory)

    private static func fileURL(for server: String) -> URL {
        root.appending(path: "\(OfflineStore.hash(server)).json")
    }

    static func load(server: String) -> [Entry] {
        guard !server.isEmpty, let data = try? Data(contentsOf: fileURL(for: server)),
              let list = try? JSONCoding.makeDecoder().decode([Entry].self, from: data) else { return [] }
        return list.filter { $0.server == nil || $0.server == server }
    }

    static func save(_ entries: [Entry], server: String) {
        guard !server.isEmpty else { return }
        let url = fileURL(for: server)
        if entries.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        OfflineStore.prepare(root)
        guard let data = try? JSONCoding.makeEncoder().encode(entries) else { return }
        try? data.write(to: url, options: OfflineStore.writeOptions)
    }

    static func clear(server: String) {
        guard !server.isEmpty else { return }
        try? FileManager.default.removeItem(at: fileURL(for: server))
    }

    static func clearAll(keeping: String?) {
        let keep = keeping.flatMap { $0.isEmpty ? nil : "\(OfflineStore.hash($0)).json" }
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for item in items where item.lastPathComponent != keep {
            try? FileManager.default.removeItem(at: item)
        }
    }
}

extension AppStore {
    /// Schlüssel des verbundenen Servers für Cache und Warteschlange (leer im Demo-Modus).
    var offlineKey: String { isMock ? "" : OfflineStore.key(for: settings) }

    /// Lädt gespeicherte Chats und Nachrichten aus dem lokalen Offline-Cache, damit die App sofort lesbar ist.
    /// Nur bei Verbindungsfehlern aufrufen (nicht bei abgelehnter Anmeldung).
    func restoreOfflineCacheIfEmpty() {
        guard !isMock, bots.isEmpty, let snap = OfflineCache.load(server: offlineKey) else { return }
        applyCachedSnapshot(snap)
        rehydrateChatOutbox()
    }

    /// Schreibt den aktuellen Stand gedrosselt (1,5 s) in den Offline-Cache; Kodieren und Schreiben laufen im
    /// Hintergrund. Geteilte Chats anderer Server (Gast) gehören nicht in den Cache des eigenen Servers.
    func persistOfflineCache() {
        guard !isMock, !offlineKey.isEmpty else { return }
        offlineSaveTask?.cancel()
        offlineSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, let self else { return }
            self.writeOfflineCacheNow()
        }
    }

    private func writeOfflineCacheNow() {
        let server = offlineKey
        guard !server.isEmpty, phase == .online, !bots.isEmpty || !groups.isEmpty else { return }
        let own = messages.filter { !isGuestChat($0.key) }
        let bots = bots, groups = groups
        Task.detached(priority: .utility) {
            await OfflineCacheWriter.shared.save(server: server, bots: bots, groups: groups, messages: own)
        }
    }

    /// Cache und Warteschlange eines Servers löschen (Trennen, Server entfernt, Anmeldung abgelehnt).
    func clearOfflineData(server: String) {
        guard !server.isEmpty else { return }
        if server == offlineKey { offlineSaveTask?.cancel(); offlineSaveTask = nil }
        OfflineCache.clear(server: server)
        ChatOutbox.clear(server: server)
    }

    /// Legt eine Nachricht für `server` in der Offline-Warteschlange ab, bis der Server wieder erreichbar ist.
    func queueOfflineMessage(_ local: Message, server: String) {
        guard !isMock, !server.isEmpty, !isGuestChat(local.chatId) else { return }
        var entries = ChatOutbox.load(server: server)
        if entries.contains(where: { $0.id == local.id }) { return }
        entries.append(ChatOutbox.Entry(
            id: local.id, server: server, chatID: local.chatId, text: local.text, voice: local.meta.voice == true,
            fileIDs: local.meta.fileIds ?? [], replyTo: local.meta.replyTo,
            taskOptions: local.meta.taskOptions, createdAt: local.createdAt
        ))
        ChatOutbox.save(entries, server: server)
    }

    /// Entfernt eine zugestellte oder verworfene Nachricht aus der Warteschlange von `server`.
    func removeFromChatOutbox(id: String, server: String) {
        guard !isMock, !server.isEmpty else { return }
        var entries = ChatOutbox.load(server: server)
        let before = entries.count
        entries.removeAll { $0.id == id }
        if entries.count != before { ChatOutbox.save(entries, server: server) }
    }

    /// Ist diese Nachricht noch in der Warteschlange des verbundenen Servers?
    func isQueuedOffline(_ message: Message) -> Bool {
        guard message.localState != nil, !offlineKey.isEmpty else { return false }
        return ChatOutbox.load(server: offlineKey).contains { $0.id == message.id }
    }

    /// Nicht gesendete Nachricht verwerfen: aus dem Verlauf und aus der Warteschlange.
    func discardUnsent(_ message: Message) {
        guard message.localState == .failed else { return }
        messages[message.chatId]?.removeAll { $0.id == message.id }
        removeFromChatOutbox(id: message.id, server: offlineKey)
    }

    /// Zeigt noch wartende Offline-Nachrichten im Verlauf an (nur in Chats, deren Verlauf schon geladen ist; sonst
    /// beim Laden des Chats, siehe `loadLatestMessages`).
    func rehydrateChatOutbox(chatID: String? = nil) {
        guard !isMock, !offlineKey.isEmpty else { return }
        for e in ChatOutbox.load(server: offlineKey) where chatID == nil || e.chatID == chatID {
            guard let list = messages[e.chatID], !list.contains(where: { $0.id == e.id }) else { continue }
            messages[e.chatID] = (list + [e.message(state: .failed)]).sorted { $0.createdAt < $1.createdAt }
        }
    }

    /// Sendet alle wartenden Offline-Nachrichten automatisch nach, sobald der Server wieder online ist.
    /// Bricht ab, wenn währenddessen neu verbunden wird (`connectGeneration`) oder die Verbindung wieder fehlt.
    func flushChatOutbox() async {
        guard !isMock, phase == .online, !isFlushingOutbox else { return }
        let server = offlineKey
        let generation = currentConnectGeneration
        let pending = ChatOutbox.load(server: server)
        guard !server.isEmpty, !pending.isEmpty else { return }
        isFlushingOutbox = true
        defer { isFlushingOutbox = false }
        rehydrateChatOutbox()
        for e in pending {
            guard generation == currentConnectGeneration, server == offlineKey, phase == .online else { return }
            let m = e.message(state: .sending)
            if messages[e.chatID]?.contains(where: { $0.id == e.id }) == true { replaceLocalMessage(m) }
            if case .noConnection = await deliverQueuedMessage(m, server: server) { return }
        }
    }
}
