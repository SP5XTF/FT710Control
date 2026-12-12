import SwiftUI
import AppKit

// MARK: - Układy okien (Okno → Układy okien) - na wzór QSO Studio
//
// Zapisany układ pamięta: które zakładki są w osobnych oknach, które okna są otwarte (zakładki, Dziennik,
// Kto mnie słyszy, Pomiar SWR, Dziennik CAT, Konfiguracja, Pomoc), gdzie stoją i jakiej są wielkości, które są
// zgrupowane w karty (i w jakiej kolejności), a w oknie głównym - jego położenie i wysokość dolnego panelu.
// Przełączenie układu: okna spoza układu się zamykają, brakujące otwierają, potem rozstawienie i karty.

struct WindowLayout: Codable, Identifiable, Equatable {
    struct Win: Codable, Equatable {
        var key: String          // "panel:FT8/FT4", "logbook", "heard"…
        var frame: String        // NSStringFromRect
        var group: Int?          // numer grupy kart (nil - osobne okno)
        var tabIndex: Int = 0    // kolejność karty w grupie
        var selected: Bool = false
    }

    var id = UUID()
    var name: String
    var mainFrame: String?
    var detachedPanels: String
    var bottomHeight: Double?
    var bottomCollapsed: Bool
    /// Okna od tylnego do przedniego (kolejność nakładania).
    var windows: [Win]

    /// Okna (Window z id), które układ umie otworzyć ponownie. Zakładki - "panel:<nazwa>".
    static let reopenableIDs: Set<String> = ["logbook", "heard", "swr", "catlog", "config", "help"]
}

@MainActor
final class WindowLayouts: ObservableObject {
    static let shared = WindowLayouts()

    private static let storageKey = "window.layouts"
    private static let lastKey = "window.layoutLast"
    static let restoreAtStartKey = "window.restoreLastLayout"

    @Published private(set) var layouts: [WindowLayout] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let list = try? JSONDecoder().decode([WindowLayout].self, from: data) {
            layouts = list
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(layouts) { UserDefaults.standard.set(data, forKey: Self.storageKey) }
    }

    // MARK: Zapis

    /// Zapisuje bieżący układ pod nazwą (ta sama nazwa - zastępuje).
    func saveCurrent(as name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var layout = Self.capture(name: trimmed)
        if let i = layouts.firstIndex(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            layout.id = layouts[i].id
            layouts[i] = layout
        } else {
            layouts.append(layout)
        }
        persist()
    }

    func replace(_ layout: WindowLayout) { saveCurrent(as: layout.name) }

    func delete(_ layout: WindowLayout) {
        layouts.removeAll { $0.id == layout.id }
        persist()
    }

    /// Okno z polem na nazwę układu.
    func promptAndSave() {
        let alert = NSAlert()
        alert.messageText = L("Zapisz bieżący układ okien")
        alert.informativeText = L("Nazwa układu, np. FT8, Zawody CW, DX. Ta sama nazwa zastępuje zapisany układ.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = L("Nazwa układu")
        alert.accessoryView = field
        alert.addButton(withTitle: L("Zapisz"))
        alert.addButton(withTitle: L("Anuluj"))
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn { saveCurrent(as: field.stringValue) }
    }

    /// Bieżący stan okien.
    static func capture(name: String) -> WindowLayout {
        let d = UserDefaults.standard
        let ordered = NSApp.orderedWindows                          // od przedniego do tylnego
        func zIndex(_ w: NSWindow) -> Int {
            // karta w tle nie jest na liście - liczy się wybrana karta jej grupy
            if let i = ordered.firstIndex(where: { $0 === w }) { return i }
            if let sel = w.tabGroup?.selectedWindow, let i = ordered.firstIndex(where: { $0 === sel }) { return i }
            return Int.max
        }
        func isOpen(_ w: NSWindow) -> Bool {
            w.isVisible || (w.tabGroup?.windows.contains { $0.isVisible } ?? false)
        }

        var groupIDs: [ObjectIdentifier: Int] = [:]
        var wins: [(Int, WindowLayout.Win)] = []
        for w in PanelWindowRegistry.windows where isOpen(w) {
            guard let key = PanelWindowRegistry.key(of: w) else { continue }
            var item = WindowLayout.Win(key: key, frame: NSStringFromRect(w.frame))
            if let tabs = w.tabbedWindows, tabs.count > 1, let group = w.tabGroup {
                let gid = ObjectIdentifier(group)
                if groupIDs[gid] == nil { groupIDs[gid] = groupIDs.count }
                item.group = groupIDs[gid]
                item.tabIndex = tabs.firstIndex { $0 === w } ?? 0
                item.selected = group.selectedWindow === w
            }
            wins.append((zIndex(w), item))
        }
        // od tylnego do przedniego
        let sorted = wins.sorted { $0.0 > $1.0 }.map(\.1)

        return WindowLayout(
            name: name,
            mainFrame: MainWindowRef.window.map { NSStringFromRect($0.frame) },
            detachedPanels: d.string(forKey: PanelPlacement.storageKey) ?? "",
            bottomHeight: d.object(forKey: "layout.bottomHeight") as? Double,
            bottomCollapsed: d.bool(forKey: "layout.bottomCollapsed"),
            windows: sorted)
    }

    // MARK: Przywracanie

    /// Przełącza na układ: ustawienia okna głównego, zamknięcie zbędnych okien, otwarcie brakujących,
    /// potem (gdy okna już są) położenie, kolejność i karty.
    func apply(_ layout: WindowLayout, openWindow: OpenWindowAction) {
        let d = UserDefaults.standard
        d.set(layout.detachedPanels, forKey: PanelPlacement.storageKey)
        if let h = layout.bottomHeight { d.set(h, forKey: "layout.bottomHeight") }
        d.set(layout.bottomCollapsed, forKey: "layout.bottomCollapsed")

        let wanted = Set(layout.windows.map(\.key))
        // karty najpierw rozdzielone - grupy układu składamy od nowa
        Self.ungroupAll()
        for w in PanelWindowRegistry.windows {
            guard let key = PanelWindowRegistry.key(of: w), !wanted.contains(key) else { continue }
            w.close()
        }
        for item in layout.windows where PanelWindowRegistry.window(forKey: item.key).map({ !$0.isVisible }) ?? true {
            if item.key.hasPrefix("panel:") {
                openWindow(id: "panel", value: String(item.key.dropFirst(6)))
            } else if WindowLayout.reopenableIDs.contains(item.key) {
                openWindow(id: item.key)
            }
        }
        // okna SwiftUI powstają z opóźnieniem (rejestrują się po pojawieniu widoku)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            Self.arrange(layout)
        }
    }

    private static func onScreen(_ rect: NSRect) -> Bool {
        NSScreen.screens.contains { $0.visibleFrame.intersects(rect.insetBy(dx: 40, dy: 40)) }
    }

    private static func arrange(_ layout: WindowLayout) {
        if let s = layout.mainFrame, let main = MainWindowRef.window {
            let r = NSRectFromString(s)
            if r.width > 100, onScreen(r) { main.setFrame(r, display: true) }
        }
        // położenie i kolejność (od tylnego do przedniego)
        for item in layout.windows {
            guard let w = PanelWindowRegistry.window(forKey: item.key) else { continue }
            let r = NSRectFromString(item.frame)
            if r.width > 100, onScreen(r) { w.setFrame(r, display: true) }
            w.orderFront(nil)
        }
        // karty
        let groups = Dictionary(grouping: layout.windows.filter { $0.group != nil }, by: { $0.group! })
        for (_, items) in groups {
            let sorted = items.sorted { $0.tabIndex < $1.tabIndex }
            let wins = sorted.compactMap { PanelWindowRegistry.window(forKey: $0.key) }
            guard wins.count > 1 else { continue }
            for i in 1..<wins.count { wins[i - 1].addTabbedWindow(wins[i], ordered: .above) }
            let sel = sorted.first(where: \.selected).flatMap { PanelWindowRegistry.window(forKey: $0.key) } ?? wins[0]
            wins[0].tabGroup?.selectedWindow = sel
            if let r = sorted.first.map({ NSRectFromString($0.frame) }), r.width > 100, onScreen(r) {
                sel.setFrame(r, display: true)
            }
            sel.orderFront(nil)
        }
        // na wierzchu - przednie okno układu
        if let front = layout.windows.last, let w = PanelWindowRegistry.window(forKey: front.key) {
            (w.tabGroup?.selectedWindow ?? w).makeKeyAndOrderFront(nil)
        }
    }

    // MARK: Karty - wszystkie naraz

    /// Wszystkie otwarte okna programu (panele, Dziennik, narzędzia) w jedno okno z kartami.
    static func groupAll() {
        let wins = PanelWindowRegistry.windows.filter { $0.isVisible || ($0.tabGroup?.windows.contains { $0.isVisible } ?? false) }
        guard let first = wins.first(where: \.isKeyWindow) ?? wins.first else { return }
        for w in wins where w !== first && !(first.tabbedWindows?.contains { $0 === w } ?? false) {
            first.addTabbedWindow(w, ordered: .above)
        }
        first.makeKeyAndOrderFront(nil)
    }

    /// Każda karta z powrotem w osobnym oknie.
    static func ungroupAll() {
        for w in PanelWindowRegistry.windows {
            if let tabs = w.tabbedWindows, tabs.count > 1 { w.moveTabToNewWindow(nil) }
        }
    }

    // MARK: Ostatni układ (przy zamknięciu programu)

    func saveLast() {
        let layout = Self.capture(name: "last")
        if let data = try? JSONEncoder().encode(layout) { UserDefaults.standard.set(data, forKey: Self.lastKey) }
    }

    /// Po starcie: ostatni układ z poprzedniego uruchomienia (Okno → Układy okien → Przy starcie przywracaj…).
    private var restoredAtStart = false

    func restoreLastIfEnabled(openWindow: OpenWindowAction) {
        guard !restoredAtStart else { return }              // raz na uruchomienie (okno główne bywa odtwarzane)
        restoredAtStart = true
        guard UserDefaults.standard.bool(forKey: Self.restoreAtStartKey),
              let data = UserDefaults.standard.data(forKey: Self.lastKey),
              let layout = try? JSONDecoder().decode(WindowLayout.self, from: data) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { self.apply(layout, openWindow: openWindow) }
    }
}

// MARK: - Okno główne (do układów; bez kart - zostaje osobnym oknem)

@MainActor
enum MainWindowRef {
    private final class Box { weak var window: NSWindow? }
    private static let box = Box()
    static var window: NSWindow? { box.window }
    static func set(_ w: NSWindow) { box.window = w }
}

struct MainWindowTagger: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in if let w = view?.window { MainWindowRef.set(w) } }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

// MARK: - Pasek kart zawsze widoczny

/// Pasek kart w każdym oknie panelu i narzędzia - okno przeciąga się za kartę na pasek innego okna
/// (bez paska macOS pozwala łączyć okna tylko z menu).
@MainActor
enum WindowTabBarPreference {
    static let key = "window.tabBarAlways"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    static func applyOnOpen(_ window: NSWindow) {
        guard enabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak window] in
            guard let window, let group = window.tabGroup, !group.isTabBarVisible else { return }
            window.toggleTabBar(nil)
        }
    }

    /// Zmiana ustawienia: pasek pokazany / schowany we wszystkich otwartych oknach.
    static func applyToAll() {
        var done = Set<ObjectIdentifier>()
        for w in PanelWindowRegistry.windows {
            guard let group = w.tabGroup, !done.contains(ObjectIdentifier(group)) else { continue }
            done.insert(ObjectIdentifier(group))
            if group.isTabBarVisible != enabled { w.toggleTabBar(nil) }
        }
    }
}

// MARK: - Menu Okno

struct WindowLayoutCommands: Commands {
    @ObservedObject private var layouts = WindowLayouts.shared
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.current.rawValue
    @AppStorage(WindowTabBarPreference.key) private var tabBarAlways = true
    @AppStorage(WindowLayouts.restoreAtStartKey) private var restoreAtStart = false
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .windowArrangement) {
            Divider()
            Menu(L("Układy okien")) {
                if layouts.layouts.isEmpty {
                    Text(L("Brak zapisanych układów"))
                }
                ForEach(Array(layouts.layouts.enumerated()), id: \.element.id) { index, layout in
                    if index < 9 {
                        Button(layout.name) { layouts.apply(layout, openWindow: openWindow) }
                            .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.command, .option])
                    } else {
                        Button(layout.name) { layouts.apply(layout, openWindow: openWindow) }
                    }
                }
                Divider()
                Button(L("Zapisz bieżący układ…")) { layouts.promptAndSave() }
                if !layouts.layouts.isEmpty {
                    Menu(L("Zastąp bieżącym układem")) {
                        ForEach(layouts.layouts) { layout in
                            Button(layout.name) { layouts.replace(layout) }
                        }
                    }
                    Menu(L("Usuń układ")) {
                        ForEach(layouts.layouts) { layout in
                            Button(layout.name) { layouts.delete(layout) }
                        }
                    }
                }
                Divider()
                Toggle(L("Przy starcie przywracaj ostatni układ"), isOn: $restoreAtStart)
            }
            Button(L("Zgrupuj wszystkie okna w karty")) { WindowLayouts.groupAll() }
                .keyboardShortcut("g", modifiers: [.command, .option])
            Button(L("Rozdziel wszystkie karty")) { WindowLayouts.ungroupAll() }
            Toggle(L("Pasek kart w oknach paneli"), isOn: Binding(
                get: { tabBarAlways },
                set: { tabBarAlways = $0; WindowTabBarPreference.applyToAll() }))
        }
    }
}
