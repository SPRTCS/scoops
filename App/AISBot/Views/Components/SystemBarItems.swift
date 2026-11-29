import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Menü „Neu“: Neuer Scoop / Neue Gruppe (Seitenleiste und Navigationsleiste).
struct NewChatMenuItems: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Button {
            store.editingBot = nil
            store.showCreateBot = true
        } label: { Label("Neuer Scoop", systemImage: "sparkles") }
        Button {
            store.showCreateGroup = true
        } label: { Label("Neue Gruppe", systemImage: "person.3") }
        .disabled(store.bots.count < 2)
        Divider()
        Button {
            store.sectionPrompt = .create(moveChatID: nil)
        } label: { Label("Neuer Bereich", systemImage: "rectangle.stack.badge.plus") }
    }
}

#if os(iOS)
/// Systemleisten-Knöpfe für iPhone, iPhone Duo und iPad: „Neu“ (square.and.pencil), „Apps verbinden“ (link), „Aufgaben“
/// (checklist, Board, v1.22). Solange die Tastatur sichtbar ist, liegen die drei in einem Drei-Punkte-Menü, darunter
/// „Tastatur schließen“ (iPad, iPhone Duo mit senkrechter Leiste; auf dem iPhone schließt man sie durch Wischen im
/// Chat, `scrollDismissesKeyboard(.interactively)`, ohne eigenen Knopf). Auf dem iPhone Duo setzt das System diese Toolbar-Einträge
/// in seine senkrechte Leiste am Rand (eigene Platzierungen gibt es dafür nicht; `toolbarVerticalEdge`
/// meldet nur, an welchem Rand sie liegt). Ab iOS 27 bleibt „Neu“ per `.topBarPinnedTrailing` immer sichtbar.
struct SystemBarItems: ToolbarContent {
    /// Vom umgebenden View übergeben (dort wird die Beobachtung zuverlässig ausgelöst).
    var keyboardVisible: Bool
    /// „Neu“, „Apps verbinden“ und „Aufgaben“ zeigen. Sie stehen immer nur an einer Stelle: iPhone in der
    /// Seitenleiste oben, iPad unten in der Seitenleiste (`SidebarActionBar`), bei eingeklappter Seitenleiste oben
    /// rechts im Chat, iPhone Duo aufgeklappt in der senkrechten Systemleiste des Chats.
    var showActions: Bool = true
    /// Untere Leiste statt oben rechts: iPad, unten in der Seitenleiste (siehe `SidebarActionBar`)
    var atBottom: Bool = false
    /// iPhone-Chat (seit App 1.3 steht dort auch die Suche im Chat; mit vier Knöpfen blieb vom Namen nur „…“):
    /// „Aufgaben“ bleibt ein eigener Knopf (ein Tipp, zeigt an, wenn Aufgaben warten), „Neu“ und „Apps verbinden“
    /// liegen im Drei-Punkte-Menü. Im Chat legt man selten einen neuen Scoop an; in der Chatliste steht „Neu“ wie bisher.
    var collapseActions: Bool = false
    /// Systemleiste steht senkrecht am Rand (iPhone Duo aufgeklappt, iPad mit Leiste am Rand)
    var verticalBar: Bool = false
    /// Im Chat: „Im Chat suchen“ wandert bei offener Tastatur mit ins Drei-Punkte-Menü (der eigene Knopf im Chat-Kopf
    /// verschwindet dann, siehe `ChatView`)
    var chatSearch: Bool = false
    /// Schmale senkrechte Leiste (iPhone Duo zugeklappt): normale Systemknöpfe statt der eigenen Glas-Gruppe, damit die
    /// Leiste bei Platzmangel (hohe Statusspalte durch eine Live-Aktivität) selbst ins Überlauf-Menü verschiebt
    var narrowBar: Bool = false

    @Environment(AppStore.self) private var store

    /// „Tastatur schließen“ nur bei offener Tastatur, und auf dem iPhone nur mit senkrechter Leiste (iPhone Duo).
    /// Auf normalen iPhones schließt Runterwischen im Chat bzw. in der Liste die Tastatur.
    private var showsKeyboardButton: Bool {
        keyboardVisible && (verticalBar || UIDevice.current.userInterfaceIdiom != .phone)
    }

    var body: some ToolbarContent {
        if atBottom {
            bottomItems
        } else {
            topItems
        }
    }

    @ToolbarContentBuilder
    private var bottomItems: some ToolbarContent {
        // Links unten in der Seitenleiste, unter der Chatliste (die Liste läuft unter dem Glas durch)
        if showActions {
            ToolbarItem(placement: .bottomBar) { newMenu }
            ToolbarItem(placement: .bottomBar) { connectionsButton }
            ToolbarItem(placement: .bottomBar) { tasksButton }
        }
        if showsKeyboardButton {
            ToolbarItem(placement: .bottomBar) { keyboardButton }
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
    }

    @ToolbarContentBuilder
    private var topItems: some ToolbarContent {
        if #available(iOS 27, *), showActions, verticalBar, chatSearch, !collapseActions, narrowBar {
            narrowVerticalItems
        } else if #available(iOS 27, *), showActions, verticalBar, chatSearch, !collapseActions {
            // iPhone Duo (senkrechte Leiste im Chat): eigene Glas-Gruppe in einem einzigen Eintrag, damit die Knöpfe
            // beim Öffnen der Tastatur zu „…“ zusammenfahren (siehe `DuoActionCluster`)
            ToolbarItem(placement: .topBarTrailing) { DuoActionCluster() }
                .sharedBackgroundVisibility(.hidden)
        } else if #available(iOS 27, *), showActions {
            stableItems
        } else {
            legacyTopItems
        }
    }

    /// iOS 27: Ein angepinnter Eintrag bleibt in beiden Zuständen derselbe und wechselt nur Symbol und Inhalt
    /// („Neu“ bzw. „…“ ohne Tastatur, „…“ mit Neu, Suche, Apps verbinden und Aufgaben bei offener Tastatur). So baut
    /// iOS die Leiste beim Öffnen der Tastatur nicht neu auf; das kostete auf dem iPhone Duo sichtbar Frames, als
    /// „Tastatur schließen“ als nicht angepinnter Eintrag neu hinzukam und die anderen ins Menü wanderten.
    /// Senkrechte Leiste (Duo): angepinnt steht oben, darunter die übrigen Einträge, mit Tastatur also „…“ und
    /// darunter „Tastatur schließen“.
    @available(iOS 27, *)
    @ToolbarContentBuilder
    private var stableItems: some ToolbarContent {
        if keyboardVisible {
            if showsKeyboardButton {
                ToolbarItem(placement: .topBarTrailing) { keyboardButton }
            }
        } else if collapseActions {
            ToolbarItem(placement: .topBarTrailing) { tasksButton }
        } else {
            // Bei Platzmangel wandern „Apps verbinden“ und „Aufgaben“ zuerst ins Überlauf-Menü, damit der Name des
            // Chats nicht zu „L…“ gekürzt wird
            ToolbarItem(placement: .topBarTrailing) { connectionsButton }
                .visibilityPriority(.low)
            ToolbarItem(placement: .topBarTrailing) { tasksButton }
                .visibilityPriority(.low)
        }
        ToolbarItem(placement: .topBarPinnedTrailing) { primaryMenu }
    }

    /// iPhone Duo zugeklappt: wie T3 Code nur Systemknöpfe. Mit Tastatur „Tastatur schließen“ und das Überlauf-Menü
    /// „…“ des Systems mit Neu, Suche, Apps verbinden und Aufgaben. Passt „Tastatur schließen“ nicht unter die
    /// Statusspalte, legt das System es selbst in dasselbe „…“; es bleibt ein einziger Knopf. (Die eigene Glas-Gruppe
    /// war dafür zu hoch: Das System schob sie als Ganzes in sein Überlauf-Menü, man tippte zweimal auf „…“.)
    @available(iOS 27, *)
    @ToolbarContentBuilder
    private var narrowVerticalItems: some ToolbarContent {
        #if DEBUG
        // Test (`-duobarpad <n>`): n Platzhalter-Knöpfe mit Vorrang belegen die Leiste wie eine hohe Statusspalte
        ForEach(0..<Self.debugBarPad, id: \.self) { _ in
            ToolbarItem(placement: .topBarTrailing) {
                Button {} label: { Label("Platzhalter", systemImage: "square.dashed") }
            }
            .visibilityPriority(.high)
        }
        #endif
        if keyboardVisible {
            ToolbarItem(placement: .topBarTrailing) { keyboardButton }
            // „…“ (das Überlauf-Menü) setzt das System immer ans Ende, auch wenn es im Code zuerst steht
            ToolbarOverflowMenu {
                newSubmenu
                chatSearchButton
                connectionsButton
                tasksButton
            }
        } else {
            ToolbarItem(placement: .topBarPinnedTrailing) { newMenu }
            ToolbarItem(placement: .topBarTrailing) { chatSearchButton }
            ToolbarItem(placement: .topBarTrailing) { connectionsButton }
            ToolbarItem(placement: .topBarTrailing) { tasksButton }
        }
    }

    #if DEBUG
    private static let debugBarPad: Int = {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-duobarpad"), a.indices.contains(i + 1), let v = Int(a[i + 1]) else { return 0 }
        return v
    }()
    #endif

    private var newSubmenu: some View {
        Menu {
            NewChatMenuItems()
            Divider()
            PaletteMenuButton()
        } label: {
            Label("Neu", systemImage: "square.and.pencil")
        }
    }

    /// Angepinntes Menü (siehe `stableItems`)
    private var primaryMenu: some View {
        Menu {
            if keyboardVisible {
                Menu {
                    NewChatMenuItems()
                    Divider()
                    PaletteMenuButton()
                } label: {
                    Label("Neu", systemImage: "square.and.pencil")
                }
                if chatSearch { chatSearchButton }
                connectionsButton
                tasksButton
            } else if collapseActions {
                NewChatMenuItems()
                Divider()
                connectionsButton
                PaletteMenuButton()
            } else {
                NewChatMenuItems()
                Divider()
                PaletteMenuButton()
            }
        } label: {
            if keyboardVisible || collapseActions {
                Label("Mehr", systemImage: "ellipsis")
            } else {
                Label("Neu", systemImage: "square.and.pencil")
            }
        }
        .accessibilityLabel(keyboardVisible ? (chatSearch ? Text("Mehr: Neu, Suche, Apps verbinden, Aufgaben") : Text("Mehr: Neu, Apps verbinden, Aufgaben"))
                            : collapseActions ? Text("Mehr: Neu, Apps verbinden, Befehle") : Text("Neuer Scoop oder neue Gruppe"))
    }

    private var chatSearchButton: some View {
        Button { store.chatFindRequest += 1 } label: {
            Label("Im Chat suchen", systemImage: "magnifyingglass")
        }
    }

    /// Vor iOS 27 (ohne angepinnte Einträge) und ohne Aktionen (iPad, Aktionen unten in der Seitenleiste)
    @ToolbarContentBuilder
    private var legacyTopItems: some ToolbarContent {
        if keyboardVisible {
            // Tastatur offen: „Neu“, „Apps verbinden“ und „Aufgaben“ wandern gemeinsam in ein Drei-Punkte-Menü,
            // „Tastatur schließen“ steht darunter (in der senkrechten Leiste des Duo unter den drei Punkten; vorher
            // angepinnt und damit ganz oben).
            if showActions {
                ToolbarItem(placement: .topBarTrailing) { moreMenu }
            }
            if showsKeyboardButton {
                if #available(iOS 27, *) {
                    ToolbarItem(placement: .topBarTrailing) { keyboardButton }
                        .visibilityPriority(.high)
                } else {
                    ToolbarItem(placement: .topBarTrailing) { keyboardButton }
                }
            }
        } else if showActions, collapseActions {
            if #available(iOS 27, *) {
                ToolbarItem(placement: .topBarTrailing) { tasksButton }
                ToolbarItem(placement: .topBarPinnedTrailing) { actionsMenu }
            } else {
                ToolbarItem(placement: .topBarTrailing) { tasksButton }
                ToolbarItem(placement: .topBarTrailing) { actionsMenu }
            }
        } else if showActions {
            if #available(iOS 27, *) {
                // Angepinnt zeigt iOS 27 nur einen Eintrag: „Neu“ bleibt angepinnt, die anderen stehen daneben
                // Bei Platzmangel (iPhone Duo, Tastatur offen) wandern „Apps verbinden“ und „Aufgaben“ zuerst ins
                // Überlauf-Menü, damit der Name des Chats nicht zu „L…“ gekürzt wird
                ToolbarItem(placement: .topBarTrailing) { connectionsButton }
                    .visibilityPriority(.low)
                ToolbarItem(placement: .topBarTrailing) { tasksButton }
                    .visibilityPriority(.low)
                ToolbarItem(placement: .topBarPinnedTrailing) { newMenu }
            } else {
                ToolbarItem(placement: .topBarTrailing) { newMenu }
                ToolbarItem(placement: .topBarTrailing) { connectionsButton }
                ToolbarItem(placement: .topBarTrailing) { tasksButton }
            }
        }
    }

    private var keyboardButton: some View {
        Button {
            KeyboardMonitor.dismiss()
        } label: {
            Label("Tastatur schließen", systemImage: "keyboard.chevron.compact.down")
        }
    }

    private var connectionsButton: some View {
        Button { store.showConnections = true } label: {
            Label("Apps verbinden", systemImage: "link")
        }
        .accessibilityLabel("Apps verbinden")
    }

    /// Aufgaben-Board (alle Scoops)
    private var tasksButton: some View {
        Button { store.showTaskBoard.toggle() } label: {
            Label("Aufgaben", systemImage: store.taskBoard.attentionCount > 0 ? "checklist.unchecked" : "checklist")
        }
        .accessibilityLabel(store.taskBoard.attentionCount > 0
                            ? "Aufgaben, \(store.taskBoard.attentionCount) brauchen dich" : "Aufgaben")
    }

    /// Drei-Punkte-Menü bei offener Tastatur: „Neu“ (als Untermenü), „Apps verbinden“, „Aufgaben“
    private var moreMenu: some View {
        Menu {
            Menu {
                NewChatMenuItems()
                Divider()
                PaletteMenuButton()
            } label: {
                Label("Neu", systemImage: "square.and.pencil")
            }
            if chatSearch { chatSearchButton }
            connectionsButton
            tasksButton
        } label: {
            Label("Mehr", systemImage: "ellipsis")
        }
        .accessibilityLabel("Mehr: Neu, Apps verbinden, Aufgaben")
    }

    /// Drei-Punkte-Menü im iPhone-Chat: Neuer Scoop, Neue Gruppe, Neuer Bereich, Apps verbinden, Befehle (siehe
    /// `collapseActions`)
    private var actionsMenu: some View {
        Menu {
            NewChatMenuItems()
            Divider()
            connectionsButton
            PaletteMenuButton()
        } label: {
            Label("Mehr", systemImage: "ellipsis")
        }
        .accessibilityLabel("Mehr: Neu, Apps verbinden, Befehle")
    }

    private var newMenu: some View {
        Menu {
            NewChatMenuItems()
            Divider()
            PaletteMenuButton()
        } label: {
            Label("Neu", systemImage: "square.and.pencil")
        }
        .accessibilityLabel("Neuer Scoop oder neue Gruppe")
    }
}

/// iPad: „Neu“, „Apps verbinden“ und „Aufgaben“ als schwebende Glas-Kapsel unten links in der Seitenleiste, neben
/// den Scoops. Das Nachrichtenfeld im Chat bleibt damit ganz unten (vorher stand die Kapsel unten im Chat und schob
/// das Feld nach oben). iPhone Duo aufgeklappt (senkrechte Systemleiste) nicht: Dort bleiben die Knöpfe oben im Chat,
/// wo das System sie hinsetzt. Bei eingeklappter Seitenleiste übernimmt der Chat (`sidebarCarriesActions`).
struct SidebarActionBar: ViewModifier {
    /// Nur in der Split-Seitenleiste (iPad, Duo aufgeklappt), nicht auf dem iPhone
    var enabled: Bool

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.modifier(Reader(enabled: enabled))
        } else {
            content.toolbar {
                if enabled { SystemBarItems(keyboardVisible: false, atBottom: true) }
            }
        }
    }

    @available(iOS 27.1, *)
    private struct Reader: ViewModifier {
        let enabled: Bool
        @Environment(\.toolbarVerticalEdge) private var verticalEdge

        func body(content: Content) -> some View {
            content.toolbar {
                if enabled && verticalEdge == nil {
                    SystemBarItems(keyboardVisible: false, atBottom: true)
                }
            }
        }
    }
}

/// Stehen „Neu“, „Apps verbinden“ und „Aufgaben“ gerade unten in der Seitenleiste (`SidebarActionBar`)? Nur auf dem
/// iPad mit waagerechter Systemleiste und sichtbarer Seitenleiste; Chat und Platzhalter zeigen sie dann nicht.
@MainActor
func sidebarCarriesActions(store: AppStore, verticalBar: Bool) -> Bool {
    !verticalBar && !store.sidebarHidden
}

/// Systemknöpfe ohne geöffneten Chat (nur breite Darstellung): iPad oben rechts, solange die Seitenleiste
/// eingeklappt ist (sonst stehen sie unten in der Seitenleiste), iPhone Duo dort, wo das System sie hinsetzt.
struct PlaceholderSystemBar: ViewModifier {
    @Environment(AppStore.self) private var store

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.modifier(Reader())
        } else {
            content.toolbar {
                SystemBarItems(keyboardVisible: false, showActions: !sidebarCarriesActions(store: store, verticalBar: false))
            }
        }
    }

    @available(iOS 27.1, *)
    private struct Reader: ViewModifier {
        @Environment(\.toolbarVerticalEdge) private var verticalEdge
        @Environment(AppStore.self) private var store

        func body(content: Content) -> some View {
            let inSidebar = sidebarCarriesActions(store: store, verticalBar: verticalEdge != nil)
            content.toolbar { SystemBarItems(keyboardVisible: false, showActions: !inSidebar) }
        }
    }
}

/// „Befehle …“ im Neu-Menü (iPhone/iPad ohne Hardware-Tastatur; mit Tastatur ⌘K).
struct PaletteMenuButton: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        Button { store.showCommandPalette = true } label: { Label("Befehle …", systemImage: "command") }
    }
}

/// iPhone Duo, Chat: „Neu“, Suche, „Apps verbinden“ und „Aufgaben“ als eigene Glas-Knöpfe in der senkrechten
/// Systemleiste. Bei offener Tastatur fährt die Gruppe in den oberen Knopf hinein, der zu „…“ (mit denselben Einträgen in
/// derselben Reihenfolge) wird, darunter wächst „Tastatur schließen“ heraus; beim Schließen umgekehrt. Die Systemleiste
/// selbst morpht ihre Einträge nicht (sie schaltet hart um und baute sich dabei neu auf, was beim Öffnen der Tastatur
/// Frames kostete); hier bleibt es ein einziger Eintrag mit eigenen Glas-Formen. Seine Höhe wechselt sofort mit der
/// Tastatur (mit Tastatur 112 pt, sonst 212 pt), der Inhalt morpht oben ausgerichtet darin; `BarRelayout` lässt die
/// Leiste dabei sofort neu anordnen, so bleibt der obere Knopf stehen. Fest 212 pt hoch passte der Eintrag bei offener
/// Tastatur und hoher Statusspalte (Live-Aktivität) nicht über die Tastatur; ohne sofortiges Neuanordnen zentrierte die
/// Leiste ihn im alten Platz und er wuchs nach dem Schließen unter die Statusspalte. Test im Simulator: `-duoextra 150`
/// macht die Gruppe künstlich höher (wie bei hoher Statusspalte). Zwei getrennte Einträge setzt die senkrechte Leiste
/// nicht untereinander.
@available(iOS 26, *)
struct DuoActionCluster: View {
    @Environment(AppStore.self) private var store
    /// Eigener, um einen Runloop-Durchlauf versetzter Zustand: Der Fokuswechsel kommt beim Öffnen innerhalb der
    /// Tastatur-Animation von UIKit an, dort sprang die Kapsel ohne eigene Animation zusammen
    @State private var open = false
    /// Höhe des Eintrags (ohne Animation, sofort mit der Tastatur): Die Leiste ordnet ihre Einträge nach der gemeldeten
    /// Höhe an. Der Inhalt morpht animiert innerhalb dieser Höhe, oben ausgerichtet.
    @State private var layoutOpen = false
    /// Öffnen: Morph startet 250 ms nach dem Fokus, wenn die Tastatur angelaufen ist
    private static let openDelay = 250
    /// Oberkante des eigenen Platzes in der Leiste und Unterkante des nutzbaren Bereichs (Fenster-Koordinaten, misst
    /// `BarRelayout`). Mit der Tastatur zählt deren Oberkante (`KeyboardGeometry`).
    @State private var slot = BarSlot()
    private var keyboard: KeyboardGeometry { .shared }
    #if DEBUG
    /// Test (`-duoextra <pt>`): Gruppe ohne Tastatur künstlich höher, damit sie wie bei hoher Statusspalte nicht über die
    /// Tastatur passt
    static let debugExtra: CGFloat = debugValue("-duoextra")
    /// Test (`-duoextraopen <pt>`): Platzbedarf mit Tastatur künstlich höher (wie eine hohe Statusspalte zugeklappt)
    static let debugExtraOpen: CGFloat = debugValue("-duoextraopen")

    private static func debugValue(_ flag: String) -> CGFloat {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: flag), a.indices.contains(i + 1), let v = Double(a[i + 1]) else { return 0 }
        return v
    }
    #endif

    /// Maße wie die Knöpfe der Systemleiste (iPhone Duo, gemessen): Kreis und Gruppe 50 pt breit, 12 pt Abstand
    private let size: CGFloat = 50

    var body: some View {
        VStack(spacing: 12) {
            topButton
            if !compact {
                capsule
                #if DEBUG
                if !open, Self.debugExtra > 0 { Color.red.opacity(0.3).frame(width: size, height: Self.debugExtra) }
                #endif
            }
        }
        .frame(width: size, height: itemHeight, alignment: .top)
        // Die Leiste übernimmt eine geänderte Höhe sonst erst beim nächsten Tastatur-Wechsel und zentriert den Eintrag
        // bis dahin im alten Platz: Er wuchs nach dem Schließen der Tastatur nach oben unter die Statusspalte
        .background(BarRelayout(slot: $slot))
        .buttonStyle(.plain)
        .onAppear {
            _ = KeyboardGeometry.shared  // Beobachtung der Tastatur früh einrichten
            open = store.keyboardVisible
            layoutOpen = store.keyboardVisible
        }
        .onChange(of: store.keyboardVisible) { _, visible in
            // Ohne Animation (der Tastatur-Zustand wird animiert gesetzt): Die Leiste soll sofort die neue Höhe haben
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { layoutOpen = visible }
            Task { @MainActor in
                // Öffnen: erst wenn die Tastatur angelaufen ist; zusammen mit ihrem Aufbau kostete das Morphen Frames
                if visible { try? await Task.sleep(for: .milliseconds(Self.openDelay)) } else { await Task.yield() }
                guard store.keyboardVisible == visible else { return }
                withAnimation(.bouncy(duration: 0.42, extraBounce: 0.05)) { open = visible }
            }
        }
    }

    /// Mit Tastatur oberer Knopf und „Tastatur schließen“, sonst oberer Knopf und Kapsel mit drei Knöpfen
    private var fullHeight: CGFloat {
        var h = layoutOpen ? size * 2 + 12 : size * 4 + 12
        #if DEBUG
        h += layoutOpen ? Self.debugExtraOpen : Self.debugExtra
        #endif
        return h
    }

    private var itemHeight: CGFloat { compact ? size : fullHeight }

    /// Passt die Gruppe nicht über die Tastatur bzw. bis zum Rand (zugeklappt, hohe Statusspalte durch eine
    /// Live-Aktivität), bleibt nur „…“ mit allem im Menü, auch „Tastatur schließen“. Sonst schob die Leiste die Knöpfe
    /// übereinander.
    private var compact: Bool {
        guard slot.top > 0 else { return false }
        let bottom = min(keyboard.top(store.keyboardVisible) ?? slot.bottom, slot.bottom)
        return slot.top + fullHeight + BarSlot.glassPadding + BarSlot.bottomMargin > bottom
    }

    private var topButton: some View {
            Menu {
                if compact && store.keyboardVisible {
                    // Nur „…“ passt: „Tastatur schließen“ zuerst, im knappen Menü sonst erst nach Scrollen sichtbar
                    Button { KeyboardMonitor.dismiss() } label: {
                        Label("Tastatur schließen", systemImage: "keyboard.chevron.compact.down")
                    }
                    Divider()
                }
                if open || compact {
                    Menu {
                        NewChatMenuItems()
                        Divider()
                        PaletteMenuButton()
                    } label: { Label("Neu", systemImage: "square.and.pencil") }
                    Button { store.chatFindRequest += 1 } label: {
                        Label("Im Chat suchen", systemImage: "magnifyingglass")
                    }
                    Button { store.showConnections = true } label: { Label("Apps verbinden", systemImage: "link") }
                    Button { store.showTaskBoard.toggle() } label: { Label("Aufgaben", systemImage: tasksSymbol) }
                } else {
                    NewChatMenuItems()
                    Divider()
                    PaletteMenuButton()
                }
            } label: {
                icon(open || compact ? "ellipsis" : "square.and.pencil")
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: size, height: size)
            .accessibilityLabel(compact && store.keyboardVisible ? Text("Mehr: Tastatur schließen, Neu, Suche, Apps verbinden, Aufgaben")
                                : open || compact ? Text("Mehr: Neu, Suche, Apps verbinden, Aufgaben") : Text("Neuer Scoop oder neue Gruppe"))
            .glassEffect(.regular.interactive(), in: .circle)
    }

    private var capsule: some View {
            // Eine einzige Glas-Kapsel: Ohne Tastatur Suche, „Apps verbinden“ und „Aufgaben“, mit Tastatur fährt
            // sie auf Kreisgröße zusammen und zeigt „Tastatur schließen“ (Höhe animiert, Symbole blenden über)
            ZStack(alignment: .top) {
                if open {
                    Button { KeyboardMonitor.dismiss() } label: { icon("keyboard.chevron.compact.down") }
                        .accessibilityLabel("Tastatur schließen")
                        .transition(.opacity.combined(with: .scale(scale: 0.7)))
                } else {
                    VStack(spacing: 0) {
                        Button { store.chatFindRequest += 1 } label: { icon("magnifyingglass") }
                            .accessibilityLabel("Im Chat suchen")
                        Button { store.showConnections = true } label: { icon("link") }
                            .accessibilityLabel("Apps verbinden")
                        Button { store.showTaskBoard.toggle() } label: { icon(tasksSymbol) }
                            .accessibilityLabel(store.taskBoard.attentionCount > 0
                                                ? Text("Aufgaben, \(store.taskBoard.attentionCount) brauchen dich") : Text("Aufgaben"))
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .top)))
                }
            }
            .frame(width: size, height: open ? size : size * 3, alignment: .top)
            .clipShape(Capsule())
            .glassEffect(.regular.interactive(), in: .capsule)
    }

    private var tasksSymbol: String {
        store.taskBoard.attentionCount > 0 ? "checklist.unchecked" : "checklist"
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 17, weight: .regular))
            .foregroundStyle(.primary)
            .frame(width: size, height: size)
            .contentShape(Circle())
    }
}

/// Lässt die Systemleiste ihre Einträge neu anordnen, sobald sich die Höhe des Eintrags ändert: Größe der Ansichten bis
/// zum Leisten-Container neu erfragen und dessen Layout noch im selben Durchlauf ausführen, damit kein Frame mit dem
/// Eintrag im alten Platz entsteht (siehe `DuoActionCluster`).
private struct BarRelayout: UIViewRepresentable {
    @Binding var slot: BarSlot

    final class Probe: UIView {
        private var lastHeight: CGFloat?
        var onSlot: ((BarSlot) -> Void)?

        override func layoutSubviews() {
            super.layoutSubviews()
            measure()
            let height = bounds.height
            guard height > 0, height != lastHeight else { return }
            let first = lastHeight == nil
            lastHeight = height
            guard !first else { return }
            var current = superview
            var container: UIView?
            while let v = current {
                v.invalidateIntrinsicContentSize()
                v.setNeedsLayout()
                if String(describing: type(of: v)).contains("FloatingBarContainer") { container = v; break }
                current = v.superview
            }
            container?.layoutIfNeeded()
            measure()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            measure()
        }

        /// Eigener Platz in der Leiste: oben unter dem Eintrag darüber (z. B. „Zurück“; der bleibt stehen, auch wenn
        /// die Leiste zu voll ist) bzw. die eigene Oberkante, unten der Fensterrand ohne sicheren Bereich. Gemessen am
        /// Glas-Rahmen, den die Leiste um jeden Eintrag legt (5 pt rundum).
        private func measure() {
            guard let window else { return }
            var glass: UIView?
            var cur = superview
            while let v = cur {
                let name = String(describing: type(of: v))
                if name.contains("GlassInteraction") { glass = v; break }
                if name.contains("FloatingBarContainer") { break }
                cur = v.superview
            }
            guard let glass, let parent = glass.superview else { return }
            let mine = glass.convert(glass.bounds, to: window)
            let above = parent.subviews.compactMap { v -> CGRect? in
                guard v !== glass, !v.isHidden, v.alpha > 0.01 else { return nil }
                let f = v.convert(v.bounds, to: window)
                return abs(f.midX - mine.midX) < 30 && f.midY < mine.minY ? f : nil
            }.map(\.maxY).max()
            let top = above.map { $0 + BarSlot.spacing } ?? mine.minY
            onSlot?(BarSlot(top: top, bottom: window.bounds.maxY - window.safeAreaInsets.bottom))
        }
    }

    func makeUIView(context: Context) -> Probe {
        let v = Probe()
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ view: Probe, context: Context) {
        let binding = $slot
        view.onSlot = { s in
            let old = binding.wrappedValue
            guard abs(s.top - old.top) > 0.5 || abs(s.bottom - old.bottom) > 0.5 else { return }
            DispatchQueue.main.async { binding.wrappedValue = s }
        }
    }
}

/// Platz eines Eintrags in der senkrechten Leiste (Fenster-Koordinaten, siehe `BarRelayout`)
struct BarSlot: Equatable {
    var top: CGFloat = 0
    var bottom: CGFloat = .greatestFiniteMagnitude
    /// Abstand zwischen Einträgen und Glas-Rand um einen Eintrag (gemessen, iPhone Duo, iOS 27.2)
    static let spacing: CGFloat = 12
    static let glassPadding: CGFloat = 10
    /// Abstand zur Tastatur bzw. zum Rand
    static let bottomMargin: CGFloat = 8
}

/// Oberkante der Software-Tastatur in Fenster-Koordinaten (`nil` = keine Tastatur oder Hardware-Tastatur).
@Observable
final class KeyboardGeometry {
    static let shared = KeyboardGeometry()
    private(set) var frameTop: CGFloat?

    private init() {
        NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil,
                                               queue: .main) { [weak self] note in
            guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            MainActor.assumeIsolated { self?.update(end) }
        }
        NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.frameTop = nil }
        }
    }

    @MainActor private func update(_ end: CGRect) {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let frame = window.map { $0.convert(end, from: $0.screen.coordinateSpace) } ?? end
        let height = window?.bounds.height ?? frame.maxY
        // Hardware-Tastatur: nur eine schmale Leiste unten oder außerhalb des Fensters
        frameTop = frame.height > 120 && frame.minY < height ? frame.minY : nil
    }

    /// Oberkante, solange die Tastatur sichtbar ist
    func top(_ visible: Bool) -> CGFloat? { visible ? frameTop : nil }
}

extension AppStore {
    /// Fokus eines Eingabefelds gewechselt: Tastatur-Zustand animiert setzen. Die Systemleiste fährt dabei ihre Knöpfe
    /// ineinander („Neu“, Suche, „Apps verbinden“, „Aufgaben“ verschmelzen zu „…“) bzw. wieder auseinander, statt hart
    /// umzuschalten.
    func setKeyboardVisible(_ visible: Bool) {
        guard keyboardVisible != visible else { return }
        withAnimation(.smooth(duration: 0.35)) { keyboardVisible = visible }
    }
}

/// Tastatur schließen (die Sichtbarkeit melden die Eingabefelder über ihren Fokus).
enum KeyboardMonitor {
    static func dismiss() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
#endif
