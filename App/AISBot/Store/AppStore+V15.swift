import Foundation

// MARK: - AppStore-Anbindung für AIS Scoops 1.5

extension AppStore {
    var v15Service: V15Service? { service as? V15Service }

    func v15Service(for chatID: String) -> V15Service? {
        service(for: chatID) as? V15Service
    }

    var supportsTriggers: Bool { isMock || serverHealth?.triggers == true }
    var supportsBraindump: Bool { isMock || serverHealth?.braindump == true }
    var supportsTaskChains: Bool { isMock || serverHealth?.taskChains == true }
    var supportsDryRun: Bool { isMock || serverHealth?.dryRun == true }
    var supportsTaskDiffs: Bool { isMock || serverHealth?.taskDiffs == true }
    var supportsKnowledge: Bool { isMock || serverHealth?.knowledge == true }

    /// Fähigkeiten für einen Chat: bei geteilten Scoops die des Admin-Servers (`/api/shared/me`), sonst die eigenen.
    func health(for chatID: String?) -> Health? {
        if let serverID = guestServerID(for: chatID) { return guestConnections[serverID]?.health }
        return serverHealth
    }

    /// Wissensbasis für diesen Scoop (Gäste: Server des Admins)
    func supportsKnowledge(for chatID: String?) -> Bool { isMock || health(for: chatID)?.knowledge == true }
    var supportsTemplateGallery: Bool { isMock || serverHealth?.templateGallery == true }
    var supportsPrivateGuestChats: Bool { isMock || serverHealth?.privateGuestChats == true }

    /// Routine einmal auf Probe ausführen (Dry-Run, nichts geht nach außen).
    func dryRunRoutine(id: String) async {
        guard let svc = v15Service else { return }
        do {
            try await svc.dryRunRoutine(id: id)
            showToast(String(localized: "Probelauf gestartet"))
        } catch {
            report(error)
        }
    }

    /// Routine nach einem Probelauf aktivieren und optional sofort echt ausführen. `true` bei Erfolg.
    @discardableResult
    func activateRoutine(id: String, runNow: Bool) async -> Bool {
        guard let svc = service else { return false }
        do {
            let updated = try await svc.setRoutine(id: id, enabled: true)
            apply(.routineUpdated(updated))
            if runNow {
                try await svc.runRoutine(id: id)
                showToast(String(localized: "Routine läuft jetzt echt"))
            } else {
                showToast(String(localized: "Routine aktiviert"))
            }
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// Öffnet die kuratierte Vorlagen-Galerie (schließt bei Bedarf zuerst „Neuer Scoop“).
    func openTemplateGallery() {
        let wasCreate = showCreateBot
        showCreateBot = false
        if wasCreate {
            Task {
                try? await Task.sleep(for: .milliseconds(420))
                showTemplateGallery = true
            }
        } else {
            showTemplateGallery = true
        }
    }

    /// Chat-Modus für geteilte Scoops umstellen (`shared` | `private`).
    func setSharingChatMode(_ mode: String, botID: String) async {
        guard let svc = v15Service else { return }
        do {
            let updated = try await svc.setSharingChatMode(botID: botID, mode: mode)
            sharingSettings[botID] = updated
            showToast(mode == "private"
                      ? String(localized: "Eigener Chat pro Person aktiv")
                      : String(localized: "Gemeinsamer Chat aktiv"))
        } catch {
            report(error)
        }
    }
}
