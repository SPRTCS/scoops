import Foundation
import QuartzCore

/// Einfache Messung „Chatwechsel bis erstes Bild“ (nur Debug-Ausgabe, Startargument `-perflog`).
enum PerfLog {
    private static var started: (id: String, t: CFTimeInterval)?
    static let enabled = ProcessInfo.processInfo.arguments.contains("-perflog")

    static func chatSwitchStarted(_ id: String?) {
        guard enabled, let id else { return }
        started = (id, CACurrentMediaTime())
        bodyLogged = nil
    }

    private static var bodyLogged: String?
    static func chatBody(_ id: String) {
        guard enabled, let s = started, s.id == id, bodyLogged != id else { return }
        bodyLogged = id
        print(String(format: "[perf] body %@ %.1f ms", id, (CACurrentMediaTime() - s.t) * 1000))
    }

    /// Aufruf in `onAppear` des Chats; gemessen wird bis zum nächsten Runloop-Durchlauf (nach dem Commit).
    static func chatAppeared(_ id: String) {
        guard enabled, let s = started, s.id == id else { return }
        let appear = (CACurrentMediaTime() - s.t) * 1000
        DispatchQueue.main.async {
            let frame = (CACurrentMediaTime() - s.t) * 1000
            print(String(format: "[perf] chat %@ onAppear %.1f ms, nächster Runloop %.1f ms", id, appear, frame))
        }
        started = nil
    }
}

#if DEBUG
import OSLog

/// Geometrie-Protokoll des Verlaufs (nur Debug, Startargument `-scrolllog`): Versatz, Inhaltshöhe, Insets und
/// Ende-Wert je Änderung. Ausgabe im Systemprotokoll, Subsystem `com.ais.aisbot`, Kategorie `scroll`.
enum ScrollLog {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-scrolllog")
    private static let logger = Logger(subsystem: "com.ais.aisbot", category: "scroll")
    static func note(_ text: String) {
        guard enabled else { return }
        logger.log("[scroll] \(text, privacy: .public)")
    }
}
#endif

#if DEBUG && os(iOS)
import UIKit

/// Frame-Protokoll beim Öffnen/Schließen der Tastatur (nur Debug, Startargument `-hitchlog`): Abstand der Frames
/// über 1 s ab Fokus bzw. `keyboardWillShow`. Ausgabe im Systemprotokoll, Kategorie `hitch`.
@MainActor
final class HitchLog: NSObject {
    static let shared = HitchLog()
    static let enabled = ProcessInfo.processInfo.arguments.contains("-hitchlog")

    private static var looping = false

    /// Test ohne Automatisierung (`-keyboardloop`): Eingabefeld alle 1,5 s fokussieren bzw. Tastatur schließen
    static func startLoop(store: AppStore) {
        guard enabled, !looping, ProcessInfo.processInfo.arguments.contains("-keyboardloop") else { return }
        looping = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            for _ in 0..<8 {
                store.composerFocusRequest += 1
                try? await Task.sleep(for: .milliseconds(1500))
                KeyboardMonitor.dismiss()
                try? await Task.sleep(for: .milliseconds(1500))
            }
        }
    }
    private let logger = Logger(subsystem: "com.ais.aisbot", category: "hitch")
    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var deltas: [Double] = []
    private var label = ""
    private var installed = false

    func install() {
        guard Self.enabled, !installed else { return }
        installed = true
        for (name, l) in [(UIResponder.keyboardWillShowNotification, "willShow"), (UIResponder.keyboardWillHideNotification, "willHide")] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { HitchLog.shared.mark(l) }
            }
        }
    }

    /// Startet die Messung (läuft schon eine, nur Markierung)
    func begin(_ l: String) {
        guard Self.enabled else { return }
        if link != nil { mark(l); return }
        label = l
        deltas = []
        start = CACurrentMediaTime()
        last = 0
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func mark(_ l: String) {
        guard Self.enabled else { return }
        if link == nil { begin(l); return }
        label += String(format: " %@@%.0fms", l, (CACurrentMediaTime() - start) * 1000)
    }

    @objc private func tick(_ link: CADisplayLink) {
        let t = link.timestamp
        if last > 0 { deltas.append((t - last) * 1000) }
        last = t
        guard t - start > 1.0 else { return }
        link.invalidate()
        self.link = nil
        let expected = (link.targetTimestamp - link.timestamp) * 1000
        let slow = deltas.enumerated().filter { $0.element > max(expected, 8.4) * 1.5 }
        let list = slow.map { String(format: "#%d:%.0f", $0.offset, $0.element) }.joined(separator: " ")
        logger.log("[hitch] \(self.label, privacy: .public) frames \(self.deltas.count) max \(String(format: "%.1f", self.deltas.max() ?? 0), privacy: .public) ms, slow \(slow.count): \(list, privacy: .public)")
    }
}
#endif
