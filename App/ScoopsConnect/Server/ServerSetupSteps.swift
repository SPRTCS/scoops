import AppKit
import SwiftUI

// Schritte 3 bis 7 des Einrichtungsassistenten (ServerSetupView.swift). KeysStep, KeyRow, ReachStep und AwakeStep
// nutzen auch die Einstellungen.

/// Kommt der Nutzer aus den Systemeinstellungen (oder Tailscale, Terminal …) zurück, prüft der Assistent sofort neu.
private extension View {
    func onAppBecomesActive(_ action: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in action() }
    }
}

// MARK: - 3. KI-Zugang

struct AccessStep: View {
    let controller: ServerController
    enum Choice: Hashable { case abo, key }
    @State private var choice: Choice

    init(controller: ServerController, choice: Choice? = nil) {
        self.controller = controller
        let hasKey = controller.modelKey(.anthropic) || controller.modelKey(.openai)
        _choice = State(initialValue: choice ?? (hasKey ? .key : .abo))
    }

    private var m: ServerManager { controller.manager }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Du hast zwei Möglichkeiten. **Eine davon reicht.**")
            Picker("Weg zum KI-Modell", selection: $choice) {
                Text("Mit meinem KI-Abo").tag(Choice.abo)
                Text("Mit API-Schlüssel").tag(Choice.key)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 380)

            switch choice {
            case .abo: aboContent
            case .key: keyContent
            }

            statusBox
        }
        .onAppBecomesActive { Task { await m.refreshAbos(force: true); await m.refresh() } }
    }

    private var aboContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Hast du **Claude Pro oder Max** oder **ChatGPT Plus oder Pro**, arbeiten deine Scoops über dein Abo. Das kostet nichts extra, zählt aber auf die Limits deines Abos.")
                .fixedSize(horizontal: false, vertical: true)
            AbosView(manager: m, compact: true)
            HelpDisclosure(title: "Wo bekomme ich ein Abo, und wie melde ich mich an?") {
                Text("1. Abo abschließen: **Claude** unter claude.ai (Pro oder Max) oder **ChatGPT** unter chatgpt.com (Plus oder Pro).")
                Text("2. Hier auf **Mit Claude anmelden** bzw. **Mit ChatGPT anmelden** klicken. Ein Terminal-Fenster öffnet die offizielle Anmeldung, meist geht dazu der Browser auf.")
                Text("3. Im Browser anmelden und bestätigen. Der Stand hier aktualisiert sich von selbst, sobald du zurückkommst.")
                Text("AIS Scoops sieht deine Anmeldedaten nie, sie bleiben im Programm des Anbieters (Claude Code bzw. Codex).")
                    .foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    Link("claude.ai öffnen", destination: URL(string: "https://claude.ai/upgrade")!)
                    Link("chatgpt.com öffnen", destination: URL(string: "https://chatgpt.com/#pricing")!)
                }
            }
        }
    }

    private var keyContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Mit einem eigenen Schlüssel zahlst du direkt beim Anbieter, was deine Scoops verbrauchen. Eine normale Chat-Antwort kostet meist weniger als einen Cent.")
                .fixedSize(horizontal: false, vertical: true)
            KeyRow(controller: controller, kind: .anthropic, badge: "Empfohlen",
                   help: "Für Claude-Modelle. Der Schlüssel beginnt mit „sk-ant-“.",
                   link: "https://console.anthropic.com/settings/keys",
                   guide: ["Auf console.anthropic.com anmelden oder ein Konto anlegen.",
                           "Unter **Billing** Guthaben aufladen, zum Beispiel 10 $, und am besten ein Monatslimit setzen.",
                           "Unter **API Keys** auf **Create Key** klicken, den Schlüssel kopieren und hier einfügen."])
            KeyRow(controller: controller, kind: .openai, badge: "Optional",
                   help: "Für GPT-Modelle und Diktat.",
                   link: "https://platform.openai.com/api-keys",
                   guide: ["Auf platform.openai.com anmelden.",
                           "Unter **Billing** Guthaben aufladen.",
                           "Unter **API keys** auf **Create new secret key** klicken und den Schlüssel hier einfügen."])
            Text("Schlüssel liegen nur im **Schlüsselbund dieses Macs**, nicht in der Cloud und nicht bei AIS. Für Sprechmodus und Diktat braucht es einen Schlüssel auch mit Abo, Bilder entstehen nur über das ChatGPT-Abo.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var statusBox: some View {
        if controller.hasModelAccess {
            InfoBox(style: .success, text: "**KI-Zugang steht:** \(controller.accessSummary ?? String(localized: "bereit")). Deine Scoops können loslegen.")
        } else {
            InfoBox(style: .info, text: choice == .abo
                    ? "Noch kein KI-Zugang. Melde dich oben mit deinem Abo an, oder wechsle zu **Mit API-Schlüssel**."
                    : "Noch kein KI-Zugang. Füge einen Schlüssel ein und klick auf **Prüfen und speichern**.")
        }
    }
}

/// Aufklappbare Hilfe „Wo bekomme ich das?“
struct HelpDisclosure<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: Content
    @State private var open = false

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 6) { content }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
        } label: {
            Label(title, systemImage: "questionmark.circle").font(.callout.weight(.medium))
        }
    }
}

/// Schlüsselabschnitt der Einstellungen (im Assistenten: AccessStep)
struct KeysStep: View {
    let controller: ServerController
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ohne Abo brauchen deine Scoops einen eigenen Schlüssel. Die Kosten laufen direkt über dein Konto beim Anbieter (eine normale Chat-Antwort kostet meist weniger als einen Cent). Für Sprechmodus und Diktat braucht es den Schlüssel auch mit Abo, Bilder entstehen nur über das ChatGPT-Abo.")
                .fixedSize(horizontal: false, vertical: true)
            KeyRow(controller: controller, kind: .anthropic, badge: "Empfohlen",
                   help: "Schlüssel erstellen unter console.anthropic.com → API Keys.",
                   link: "https://console.anthropic.com/settings/keys")
            KeyRow(controller: controller, kind: .openai, badge: "Optional",
                   help: "GPT-Modelle, Sprechmodus und Diktat. platform.openai.com → API keys.",
                   link: "https://platform.openai.com/api-keys")
            KeyRow(controller: controller, kind: .composio, badge: "Optional",
                   help: "Verbindet Gmail, Kalender, Notion & Co. platform.composio.dev → API Keys.",
                   link: "https://platform.composio.dev")
            InfoBox(style: .info, text: "Schlüssel werden nur im **Schlüsselbund dieses Macs** gespeichert, nicht in der Cloud und nicht bei AIS.")
        }
    }
}

/// Eine Schlüsselzeile: Eingabe (verdeckt), Prüfen und Speichern, Status, Entfernen, optional eine Anleitung.
struct KeyRow: View {
    let controller: ServerController
    let kind: SecretStore.Kind
    var badge: LocalizedStringKey?
    let help: LocalizedStringKey
    let link: String
    var guide: [LocalizedStringKey] = []

    @State private var value = ""
    @State private var busy = false
    @State private var message: String?
    @State private var ok = false
    /// Prüfung war nicht eindeutig (kein Netz, unerwartete Antwort): „Trotzdem speichern“ anbieten
    @State private var canForce = false
    @State private var stored: Bool

    init(controller: ServerController, kind: SecretStore.Kind, badge: LocalizedStringKey? = nil, help: LocalizedStringKey, link: String,
         guide: [LocalizedStringKey] = []) {
        self.controller = controller
        self.kind = kind
        self.badge = badge
        self.help = help
        self.link = link
        self.guide = guide
        _stored = State(initialValue: controller.modelKey(kind))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(kind.title).font(.headline)
                if let badge { Text(badge).font(.caption2).foregroundStyle(.secondary) }
                if stored {
                    Label("Gespeichert", systemImage: "checkmark.circle.fill").font(.caption.weight(.medium)).foregroundStyle(.green)
                }
                Spacer()
                Link("Schlüssel holen", destination: URL(string: link)!).font(.caption)
                    .accessibilityLabel(Text("Schlüssel für \(kind.title) holen"))
            }
            HStack {
                // Platzhalter statt Beschriftung: In den Einstellungen (Form) stünde der Text sonst als umbrechendes Label
                // links neben einem schmalen Feld.
                SecureField(text: $value, prompt: Text(stored ? "Neuen Schlüssel einfügen, um ihn zu ersetzen" : "Schlüssel einfügen")) {
                    EmptyView()
                }
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(Text("Schlüssel für \(kind.title)"))
                .onSubmit { Task { await save(force: false) } }
                Button(busy ? "Prüfe …" : "Prüfen und speichern") { Task { await save(force: false) } }
                    .disabled(busy || value.trimmingCharacters(in: .whitespaces).isEmpty)
                if stored {
                    Button(role: .destructive) { Task { await controller.deleteKey(kind); stored = false } } label: {
                        Image(systemName: "trash")
                    }
                    .help("Schlüssel entfernen")
                    .accessibilityLabel(Text("Schlüssel für \(kind.title) entfernen"))
                }
            }
            if let message {
                HStack {
                    Label(message, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(ok ? .green : .orange)
                    if !ok, !value.isEmpty, canForce {
                        Button("Trotzdem speichern") { Task { await save(force: true) } }.font(.caption)
                    }
                }
            } else {
                Text(help).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !guide.isEmpty && !stored {
                HelpDisclosure(title: "Wo bekomme ich den Schlüssel?") {
                    ForEach(Array(guide.enumerated()), id: \.offset) { i, line in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(i + 1).").monospacedDigit()
                            Text(line)
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
        .onAppear { stored = controller.modelKey(kind) }
    }

    private func save(force: Bool) async {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        canForce = false
        guard SecretStore.isPlausible(v) else { ok = false; message = SecretStore.SaveError.implausible.localizedDescription; return }
        busy = true
        defer { busy = false }
        if !force {
            switch await KeyCheck.check(kind, key: v) {
            case .valid: break
            case .invalid(let m): ok = false; message = m; return
            case .unknown(let m): ok = false; message = m; canForce = true; return
            }
        }
        do {
            try await controller.saveKey(kind, value: v)
            value = ""
            stored = true
            ok = true
            message = force ? String(localized: "Im Schlüsselbund gespeichert (ohne Prüfung).")
                : String(localized: "Geprüft und im Schlüsselbund gespeichert.")
        } catch {
            ok = false
            message = error.localizedDescription
        }
    }
}

// MARK: - 4. Apps verbinden (Composio)

/// Fragt, ob die Scoops Gmail, Kalender, Notion & Co. nutzen sollen. Falls ja: Composio-Konto anlegen, Schlüssel
/// erstellen und hier einfügen; die einzelnen Konten verbindet man danach in AIS Scoops.
struct AppsStep: View {
    let controller: ServerController
    @State private var wants: Bool?

    static let composioURL = URL(string: "https://platform.composio.dev")!

    init(controller: ServerController) {
        self.controller = controller
        _wants = State(initialValue: controller.modelKey(.composio) ? true : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Zum Beispiel: „Lies meine neuen Mails und sag mir, was wichtig ist“ oder „Trag den Zahnarzt am Dienstag um 10 Uhr ein“. Möchtest du das?")
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                choice(true, symbol: "checkmark.circle", title: "Ja, Apps verbinden",
                       text: "Dauert etwa 3 Minuten. Composio ist für den Anfang kostenlos.")
                choice(false, symbol: "clock", title: "Nein, vielleicht später",
                       text: "Geht jederzeit in den Einstellungen unter **KI-Schlüssel**.")
            }
            if wants == true { guide }
            if wants == false {
                InfoBox(style: .info, text: "Kein Problem. Klick auf **Weiter**. Deine Scoops chatten, erinnern und arbeiten trotzdem.")
            }
        }
    }

    private func choice(_ value: Bool, symbol: String, title: LocalizedStringKey, text: LocalizedStringKey) -> some View {
        let selected = wants == value
        return Button { wants = value } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "\(symbol).fill" : symbol).font(.title2)
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? Color.accentColor.opacity(0.5) : .clear))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 10) {
            SetupCard(number: 1, title: "Kostenloses Composio-Konto anlegen", place: .browser) {
                Text("Öffne Composio und registriere dich, am schnellsten mit deinem Google- oder GitHub-Konto. Hast du schon ein Konto, meldest du dich einfach an.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Button("Composio im Browser öffnen") { NSWorkspace.shared.open(Self.composioURL) }
            }
            SetupCard(number: 2, title: "Schlüssel erstellen", place: .browser) {
                Text("Öffne in Composio dein Projekt und dann **Settings → API Keys**. Klick auf **Create API Key** und kopiere den Schlüssel.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            SetupCard(number: 3, title: "Schlüssel hier einfügen", place: .mac) {
                KeyRow(controller: controller, kind: .composio,
                       help: "Liegt nur im Schlüsselbund dieses Macs, nicht in der Cloud und nicht bei AIS.",
                       link: Self.composioURL.absoluteString)
            }
            SetupCard(number: 4, title: "Konten verbinden", place: .app) {
                Text("Wenn die Einrichtung hier fertig ist: In AIS Scoops unter **Einstellungen → Apps verbinden** meldest du dich bei Gmail, Kalender, Notion & Co. an. Du entscheidest dort für jede App selbst.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - 5. Diesen Mac freigeben

struct ThisMacStep: View {
    let controller: ServerController
    @State private var name = AppModel.defaultName
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Zum Beispiel, um im Browser etwas nachzusehen oder ein Formular auszufüllen. Dafür braucht die App zwei Rechte von macOS. Du erteilst sie selbst in den Systemeinstellungen; kommst du zurück, erkennt der Assistent die Freigabe von allein.")
                .fixedSize(horizontal: false, vertical: true)
            InfoBox(style: .warning, text: "Was auf diesem Mac angemeldet ist, können die Scoops sehen. Arbeitest du gerade selbst am Mac, drück oben in der Menüleiste auf **Pausieren**.")
            if controller.test {
                InfoBox(style: .info, text: "**Testmodus:** Rechte werden nur angezeigt; die Kopplung wird geprüft, die Steuerung aber nicht verbunden.")
            }
            Text("1. Rechte erteilen").font(.headline)
            PermissionsSection(model: controller.model)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("Zusätzlich").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    NeedBadge(need: .optional)
                }
                FullDiskAccessView(manager: controller.manager)
            }
            Divider()
            Text("2. Diesen Mac anschließen").font(.headline)
            if controller.thisMacRegistered {
                InfoBox(style: .success, text: "**\(controller.model.isPaired ? controller.model.nodeName : name)** ist als Rechner für deine Scoops angeschlossen.")
            } else {
                Text("Danach können deine Scoops diesen Mac als Rechner nutzen. Den Namen siehst du später in AIS Scoops.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    TextField("Name dieses Macs", text: $name).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                        .accessibilityLabel("Name dieses Macs")
                    Button(busy ? String(localized: "Verbinde …") : String(localized: "Diesen Mac anschließen")) { Task { await register() } }
                        .disabled(busy || controller.manager.phase != .running)
                    if busy { ProgressView().controlSize(.small) }
                }
            }
            if let error { InfoBox(style: .warning, text: "\(error)") }
        }
        .onAppBecomesActive {
            controller.model.tickPermissions()
            Task { await controller.manager.refresh() }
        }
    }

    private func register() async {
        busy = true
        defer { busy = false }
        do {
            try await controller.registerThisMac(name: name.trimmingCharacters(in: .whitespaces).isEmpty ? AppModel.defaultName : name)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - 6. Von unterwegs erreichbar

/// Begriffe für Laien: „Von überall erreichbar“ (Tailscale Funnel, auf dem iPhone nichts extra), „Nur meine Geräte“
/// (Tailscale Serve, Tailscale auch auf dem iPhone), „Nur im eigenen WLAN“ (Adresse <Name>.local).
///
/// Neues Tailscale-Konto: Die Freigabe muss einmal im Browser erlaubt werden. Der Klick auf „Von überall erreichbar
/// machen“ öffnet die Seite dafür selbst (Link von Tailscale, sonst die passende Seite der Adminkonsole) und macht
/// weiter, sobald Tailscale die Freigabe erlaubt.
struct ReachStep: View {
    let controller: ServerController
    @State private var tailscale: Tailscale.Info?
    @State private var checked = false

    init(controller: ServerController) {
        self.controller = controller
        #if DEBUG
        if controller.manager.setup.offline {
            _tailscale = State(initialValue: controller.previewTailscale)
            _checked = State(initialValue: true)
        }
        #endif
    }
    @State private var busy = false
    @State private var progress: String?
    @State private var message: String?
    @State private var messageOK = false
    @State private var messageLink: URL?
    /// Im Browser geöffnete Seite, auf deren Bestätigung der Assistent gerade wartet
    @State private var waitingLink: URL?
    @State private var extender: ProcessRunner.TimeoutExtender?
    @State private var cancelled = false

    private var m: ServerManager { controller.manager }
    private var reachable: Bool { m.publicURL.hasPrefix("https://") }
    private var tailscaleReady: Bool { tailscale?.running == true && tailscale?.dnsName != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            statusRow
            if controller.test {
                InfoBox(style: .info, text: "**Testmodus:** Tailscale- und Netzwerkänderungen sind deaktiviert.")
            }
            Text("Dafür nutzt AIS Scoops **Tailscale**, einen kostenlosen Dienst für sichere Verbindungen. Du richtest ihn nur hier am Mac ein, auf dem iPhone brauchst du nichts extra.")
                .fixedSize(horizontal: false, vertical: true)
            SetupCard(number: 1, title: "Tailscale an diesem Mac einrichten", place: .mac) { tailscaleContent }
            SetupCard(number: 2, title: "Von überall erreichbar machen", place: .mac) { shareContent }
            if let waitingLink { browserCard(waitingLink) }
            if let message {
                InfoBox(style: messageOK ? .success : .warning, text: "\(message)")
                if let messageLink {
                    Link("Seite bei Tailscale öffnen", destination: messageLink).font(.callout)
                        .help(messageLink.absoluteString)
                }
            }
            HelpDisclosure(title: "Andere Möglichkeiten") { otherOptions }
        }
        .task { await detect() }
        .onAppBecomesActive { Task { await detect() } }
    }

    private var statusRow: some View {
        HStack(spacing: 10) {
            Image(systemName: reachable ? "checkmark.circle.fill" : (m.publicURL.isEmpty ? "circle.dashed" : "wifi"))
                .font(.title2)
                .foregroundStyle(reachable ? Color.green : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Erreichbar: \(controller.reachabilityKind)").font(.headline)
                if !m.publicURL.isEmpty {
                    Text(m.publicURL).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var tailscaleContent: some View {
        if !checked {
            ProgressView().controlSize(.small)
        } else if let ts = tailscale, tailscaleReady {
            Label("Erledigt: Tailscale ist angemeldet (\(ts.dnsName ?? "")).", systemImage: "checkmark.circle.fill")
                .font(.callout).foregroundStyle(.green)
        } else if Tailscale.isInstalled {
            Text("Tailscale ist installiert, aber noch nicht angemeldet. Öffne Tailscale oben in der Menüleiste und melde dich an, zum Beispiel mit deinem Google- oder Apple-Konto. Kommst du zurück, prüft der Assistent von selbst.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            if let diag = tailscale?.diagnostic {
                Text(diag).font(.caption.monospaced()).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Tailscale öffnen") { NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Tailscale.app")) }
                Button("Erneut prüfen") { Task { checked = false; await detect() } }
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("1. Lade Tailscale für den Mac und installiere es.")
                Text("2. Öffne Tailscale. macOS fragt, ob Tailscale eine VPN-Verbindung hinzufügen darf: **Erlauben**.")
                Text("3. Melde dich an. Hast du noch kein Konto, legst du es dabei an, zum Beispiel mit Google oder Apple.")
                Text("4. Komm hierher zurück, der Assistent erkennt Tailscale von selbst.")
            }
            .font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                Link("Tailscale laden", destination: URL(string: "https://tailscale.com/download/mac")!)
                Button("Erneut prüfen") { Task { await detect() } }
            }
        }
    }

    @ViewBuilder
    private var shareContent: some View {
        if controller.reachableEverywhere {
            Label("Erledigt: Deine Scoops sind von überall erreichbar. AIS Scoops auf dem iPhone bekommt die Adresse von selbst, dort musst du nichts tun.",
                  systemImage: "checkmark.circle.fill")
                .font(.callout).foregroundStyle(.green).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Dann erreichen dich deine Scoops auch unterwegs, etwa im Mobilfunknetz. Die Adresse liegt im Internet, nutzen kann den Server aber nur, wer mit deinem AIS-Scoops-Konto angemeldet ist.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Von überall erreichbar machen") { Task { await share(publicly: true) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || controller.test || !tailscaleReady)
                if busy, waitingLink == nil {
                    ProgressView().controlSize(.small)
                    if let progress { Text(progress).font(.callout).foregroundStyle(.secondary) }
                }
            }
            if !tailscaleReady, checked {
                Text("Geht, sobald Schritt 1 erledigt ist.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func browserCard(_ link: URL) -> some View {
        SetupCard(symbol: "safari", title: "Einmal im Browser erlauben", place: .browser) {
            Text("Dein Tailscale-Konto ist neu, deshalb muss die Freigabe einmal erlaubt werden. Die Seite dafür ist im Browser offen:")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                Text("1. Falls gefragt, bei Tailscale anmelden.")
                Text(confirmInstruction(link))
                Text("3. Zurück zu diesem Fenster. Es geht von selbst weiter.")
            }
            .font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Warte auf die Bestätigung bei Tailscale …").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Seite erneut öffnen") { NSWorkspace.shared.open(link) }
                Button("Abbrechen") { cancel() }
            }
        }
    }

    private func confirmInstruction(_ link: URL) -> LocalizedStringKey {
        if link.path.hasPrefix("/admin/dns") { return "2. Unten bei **HTTPS Certificates** auf **Enable HTTPS** klicken." }
        if link.path.hasPrefix("/admin/acls") {
            return "2. Prüfen, ob unter **nodeAttrs** für dein Konto „funnel“ eingetragen ist, und speichern."
        }
        return "2. Auf den Knopf zum Erlauben klicken (**Enable**)."
    }

    @ViewBuilder
    private var otherOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Nur meine Geräte").font(.headline)
                Text("Erreichbar nur für Geräte, auf denen du ebenfalls Tailscale angemeldet hast. Dafür brauchst du Tailscale auch auf dem iPhone.")
                    .foregroundStyle(.secondary)
                Button("Nur für meine Geräte freigeben") { Task { await share(publicly: false) } }
                    .disabled(busy || controller.test || !tailscaleReady)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Nur im eigenen WLAN").font(.headline)
                Text("Ohne Tailscale. Die App erreicht den Server nur, wenn iPhone und Mac im selben WLAN sind, unterwegs nicht.")
                    .foregroundStyle(.secondary)
                Button("Nur im eigenen WLAN freigeben") { Task { await run { try await controller.useLocalNetwork() } } }
                    .disabled(busy || controller.test)
            }
            if !m.publicURL.isEmpty {
                Button("Freigabe zurücknehmen (dann nur noch hier am Mac)") { Task { await run { try await controller.useOnlyThisMac() } } }
                    .buttonStyle(.link)
                    .disabled(busy || controller.test)
            }
        }
    }

    private func detect() async {
        #if DEBUG
        if m.setup.offline { tailscale = controller.previewTailscale; checked = true; return }
        #endif
        tailscale = await Tailscale.detect()
        checked = true
    }

    private func cancel() {
        cancelled = true
        extender?.cancel()
        waitingLink = nil
    }

    /// Öffnet eine Seite im Browser (pro Klick auf „Freigeben“ jede Seite nur einmal) und zeigt die Wartekarte.
    private func openForConfirmation(_ link: URL) {
        guard !cancelled else { return }
        if waitingLink != link { NSWorkspace.shared.open(link) }
        waitingLink = link
    }

    private func share(publicly: Bool) async {
        guard var ts = tailscale, !controller.test else { return }
        busy = true
        cancelled = false
        messageLink = nil
        messageOK = false
        message = nil
        progress = String(localized: "Wird eingerichtet, das dauert bis zu einer halben Minute …")
        defer {
            busy = false
            progress = nil
            waitingLink = nil
            extender = nil
        }
        var attempt = 0
        while !cancelled {
            attempt += 1
            let ext = ProcessRunner.TimeoutExtender(timeout: 30)
            extender = ext
            // Immer der AKTUELLE Port des Servers (kann nach einem Ausweichen z. B. 8788 statt 8787 sein).
            let result = await Tailscale.share(info: ts, localPort: m.port, publicly: publicly, control: ext) { link in
                Task { @MainActor in openForConfirmation(link) }
            }
            if cancelled { return }
            switch result {
            case .success(let url):
                do {
                    try await controller.setPublicURL(url, tailnet: publicly ? nil : url)
                    messageOK = true
                    message = publicly
                        ? String(localized: "Geschafft: Deine Scoops sind jetzt von überall erreichbar (\(url)). AIS Scoops auf dem iPhone übernimmt die Adresse in wenigen Sekunden.")
                        : String(localized: "Geschafft: Deine Geräte mit Tailscale erreichen den Server jetzt unter \(url).")
                } catch {
                    message = String(localized: "Freigabe aktiv, aber die Adresse ließ sich nicht speichern: \(error.localizedDescription)")
                }
                return
            case .failure(let e):
                // Nicht erlaubt (neues Konto): Seite öffnen und warten, bis Tailscale die Freigabe erlaubt. Ohne Link
                // von Tailscale erst zweimal neu versuchen (direkt nach dem Anlegen kommt der Link oft erst dann).
                guard e.needsEnabling, attempt < 8, !(e.timedOut && ext.extended) else {
                    message = e.message
                    messageLink = e.link
                    return
                }
                if !e.linkFromTailscale, waitingLink == nil, attempt < 3 {
                    try? await Task.sleep(for: .seconds(2))
                    continue
                }
                if let link = e.linkFromTailscale ? e.link : fallbackLink(ts, publicly: publicly) ?? e.link {
                    openForConfirmation(link)
                }
                guard let ready = await waitUntilAllowed(publicly: publicly) else {
                    if !cancelled {
                        message = e.message
                        messageLink = e.link
                    }
                    return
                }
                ts = ready
            }
        }
    }

    /// Passende Seite der Adminkonsole, wenn Tailscale selbst keinen Link nennt
    private func fallbackLink(_ ts: Tailscale.Info, publicly: Bool) -> URL? {
        guard let caps = ts.capabilities else { return nil }
        if !caps.contains("https") { return Tailscale.adminDNS }
        return publicly && !caps.contains("funnel") ? Tailscale.adminACLs : nil
    }

    /// Fragt alle 3 Sekunden bei Tailscale nach (bis 10 Minuten), ob die Freigabe jetzt erlaubt ist. Meldet Tailscale
    /// keine Fähigkeiten, geht es nach 10 Sekunden mit einem neuen Versuch weiter.
    private func waitUntilAllowed(publicly: Bool) async -> Tailscale.Info? {
        let start = Date()
        while !cancelled, Date().timeIntervalSince(start) < 600 {
            try? await Task.sleep(for: .seconds(3))
            guard let info = await Tailscale.detect(), info.dnsName != nil else { continue }
            switch info.allows(publicly: publicly) {
            case true?: return info
            case nil where Date().timeIntervalSince(start) > 10: return info
            default: continue
            }
        }
        return nil
    }

    private func run(_ action: () async throws -> Void) async {
        busy = true
        defer { busy = false }
        messageLink = nil
        do {
            try await action()
            messageOK = true
            message = m.publicURL.hasPrefix("https://")
                ? String(localized: "✓ Gespeichert. Der Server startet kurz neu; die Adresse für unterwegs \(m.publicURL) bleibt bestehen.")
                : String(localized: "✓ Gespeichert. Der Server startet kurz neu.")
        } catch {
            messageOK = false
            message = error.localizedDescription
        }
    }
}

// MARK: - 7. Dauerbetrieb

struct AwakeStep: View {
    @Bindable var controller: ServerController
    @State private var sleepOff = false
    @State private var message: String?
    @State private var confirmSleep = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Dafür sollte der Mac wach bleiben. Am besten steht er am Strom.")
                .fixedSize(horizontal: false, vertical: true)
            SetupCard {
                Toggle(isOn: $controller.keepSystemAwake) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mac wach halten, solange der Server läuft").font(.headline)
                        Text("Verhindert den Ruhezustand bei Inaktivität. Am Netzteil empfohlen.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Divider()
                Toggle(isOn: $controller.keepDisplayAwake) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Bildschirm anlassen").font(.headline)
                        Text("Nur nötig, wenn Scoops am Bildschirm arbeiten sollen, während du weg bist.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            SetupCard {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Ruhezustand dauerhaft ausschalten").font(.headline)
                        Text(sleepOff ? "Ist ausgeschaltet." : "Auch wenn die App einmal nicht läuft. macOS fragt dafür nach deinem Passwort.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if sleepOff {
                        Label("Aus", systemImage: "checkmark.circle.fill").font(.caption.weight(.medium)).foregroundStyle(.green)
                    } else {
                        Button("Ausschalten …") { confirmSleep = true }.disabled(controller.test)
                    }
                }
                if LidAwake.hasLid {
                    Divider()
                    LidAwakeRow(disabled: controller.test)
                }
                Divider()
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Bildschirmsperre").font(.headline)
                        Text("Ist der Mac gesperrt, können Scoops nicht klicken. Stell unter Sperrbildschirm „Passwort anfordern“ auf einen langen Zeitraum, aber nur auf einem Mac, der sicher steht.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button("Einstellungen öffnen") { AdminSetting.openLockScreenSettings() }
                }
            }
            InfoBox(style: .info, text: "Nach einem Neustart des Macs (z. B. Update oder Stromausfall) meldest du dich einmal selbst an. Danach startet AIS Scoops Server von allein.")
            if let message { InfoBox(style: .warning, text: "\(message)") }
        }
        .task { sleepOff = AdminSetting.sleepDisabled }
        .onAppBecomesActive { sleepOff = AdminSetting.sleepDisabled }
        .alert("Ruhezustand ausschalten?", isPresented: $confirmSleep) {
            Button("Ausschalten") {
                message = AdminSetting.disableSystemSleep()
                sleepOff = AdminSetting.sleepDisabled
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Es wird „pmset -a sleep 0“ ausgeführt. macOS zeigt dafür den Passwort-Dialog. Rückgängig: Systemeinstellungen → Energie.")
        }
    }
}

/// „Auch zugeklappt wach bleiben“ (nur MacBooks): Systemdienst, der den Ruhezustand am Netzteil abschaltet.
/// Im Assistenten (Dauerbetrieb) und in den Einstellungen.
struct LidAwakeRow: View {
    var disabled = false
    @State private var state = LidAwake.State.off
    @State private var confirmOn = false
    @State private var confirmOff = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Auch zugeklappt wach bleiben").font(.headline)
                    Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                switch state {
                case .off:
                    Button("Einschalten …") { confirmOn = true }.disabled(disabled)
                case .onPowerOnly:
                    VStack(alignment: .trailing, spacing: 6) {
                        Label("An", systemImage: "checkmark.circle.fill").font(.caption.weight(.medium)).foregroundStyle(.green)
                        Button("Ausschalten …") { confirmOff = true }.disabled(disabled)
                    }
                case .always:
                    VStack(alignment: .trailing, spacing: 6) {
                        Button("Nur am Netzteil …") { confirmOn = true }.disabled(disabled)
                        Button("Ausschalten …") { confirmOff = true }.disabled(disabled)
                    }
                }
            }
            if let message { InfoBox(style: .warning, text: "\(message)") }
        }
        .task { state = LidAwake.state }
        .onAppBecomesActive { state = LidAwake.state }
        .alert("Zugeklappt wach bleiben?", isPresented: $confirmOn) {
            Button("Einschalten") {
                message = LidAwake.enable()
                state = LidAwake.state
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Am Netzteil schläft dieser Mac dann auch mit geschlossenem Deckel nicht ein, damit Scoops weiterarbeiten. Ohne Strom schläft er wie gewohnt ein, zugeklappt sofort. Ein zugeklappter, laufender Mac wird warm: Steck ihn nicht am Strom in eine Tasche. macOS fragt einmal nach deinem Passwort.")
        }
        .alert("Zugeklappt wieder schlafen?", isPresented: $confirmOff) {
            Button("Ausschalten") {
                message = LidAwake.disable()
                state = LidAwake.state
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Beim Zuklappen schläft der Mac dann wieder ein, und Scoops sind so lange nicht erreichbar. macOS fragt nach deinem Passwort.")
        }
    }

    private var caption: LocalizedStringKey {
        switch state {
        case .off: "Normalerweise schläft ein MacBook beim Zuklappen ein. Mit dieser Option bleibt es am Netzteil wach, ohne Strom schläft es wie gewohnt."
        case .onPowerOnly: "Am Netzteil bleibt der Mac auch zugeklappt wach. Ohne Strom schläft er wie gewohnt ein."
        case .always: "Ist dauerhaft an, auch ohne Strom. Zugeklappt in der Tasche wird der Mac dann warm und leert den Akku. Besser: nur am Netzteil."
        }
    }
}
