import Foundation

/// App-Gruppe und Team-Präfix an einer Stelle (App, Widgets, Mitteilungen, Teilen-Erweiterung, Schlüsselbund).
///
/// Das Präfix (Team, mit Punkt) steht in der Info.plist jedes Targets (`AppIdentifierPrefix`, beim Bauen eingesetzt),
/// damit ein Build mit einem anderen Team seine eigene Gruppe findet. iOS nutzt `group.com.ais.aisbot`; macOS eine
/// Team-präfixierte Gruppe, die ohne Provisioning-Profil funktioniert (für `group.`-Gruppen verlangt macOS ein Profil
/// mit registriertem Gerät). Die Entitlements tragen dazu `$(TeamIdentifierPrefix)com.ais.aisbot`.
nonisolated enum AppGroup {
    /// Einziger Rückfall, falls ein Target den Info.plist-Eintrag nicht hat (z. B. ältere Builds)
    static let fallbackPrefix = "MYXQKK3T2Z."

    /// Präfix und woher es stammt (`Info.plist` oder Rückfall)
    static let prefix: (value: String, fromInfoPlist: Bool) = resolvePrefix(
        Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String)

    /// Nimmt das Präfix aus der Info.plist, wenn es nach einer Team-ID aussieht (eingesetzt, nicht leer, endet mit
    /// Punkt); sonst den Rückfall. Getrennt, damit Tests es ohne Bundle prüfen können.
    static func resolvePrefix(_ raw: String?) -> (value: String, fromInfoPlist: Bool) {
        let v = (raw ?? "").trimmingCharacters(in: .whitespaces)
        let ok = v.count > 1 && v.hasSuffix(".") && !v.contains("$") && !v.contains("(")
            && v.dropLast().allSatisfy { $0.isLetter || $0.isNumber }
        return ok ? (v, true) : (fallbackPrefix, false)
    }

    #if os(macOS)
    static let identifier = prefix.value + "com.ais.aisbot"
    #else
    static let identifier = "group.com.ais.aisbot"
    #endif
}
