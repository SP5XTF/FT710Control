import SwiftUI
import AppKit

// MARK: - Zakładki w osobnych oknach i karty okien (na wzór QSO Studio)

/// Które zakładki spod skopu są „odpięte” - otwierają się w osobnym oknie zamiast na dole okna głównego.
/// Domyślnie żadna; DZIENNIK i AUDIO zostają zawsze w oknie głównym.
enum PanelPlacement {
    static let storageKey = "panel.detached"

    static var detached: Set<String> {
        let raw = UserDefaults.standard.string(forKey: storageKey) ?? ""
        return Set(raw.split(separator: ",").map(String.init))
    }

    static func isDetached(_ tab: ContentView.BottomTab) -> Bool { tab.canDetach && detached.contains(tab.rawValue) }

    static func setDetached(_ tab: ContentView.BottomTab, _ on: Bool) {
        var set = detached
        if on { set.insert(tab.rawValue) } else { set.remove(tab.rawValue) }
        let order = ContentView.BottomTab.allCases.map(\.rawValue)
        UserDefaults.standard.set(order.filter(set.contains).joined(separator: ","), forKey: storageKey)
    }
}

extension ContentView.BottomTab {
    /// DZIENNIK (formularz QSO) i AUDIO (ustawienia dźwięku okna głównego) nie wychodzą z okna głównego.
    var canDetach: Bool { self != .log && self != .audio }
}

extension Notification.Name {
    /// Okno zakładki przypięte z powrotem - okno główne pokazuje tę zakładkę na dole (userInfo["panel"]).
    static let panelDocked = Notification.Name("ft710.panelDocked")
}

/// Moduły okna głównego dla okien zakładek. Okno główne rejestruje je przy starcie; okna zakładek korzystają
/// z TYCH SAMYCH obiektów (ten sam dekoder FT8, ten sam klaster), nie tworzą drugich.
@MainActor
final class PanelHub: ObservableObject {
    static let shared = PanelHub()

    weak var cat: CATClient?
    weak var audio: AudioManager?
    weak var cluster: DXClusterClient?
    weak var sstv: SSTVManager?
    weak var cw: CWManager?
    weak var rtty: RTTYManager?
    weak var psk: PSKManager?
    weak var ft8: FT8Manager?
    weak var pota: POTAManager?
    weak var contest: ContestManager?
    /// „Odblokuj TX” z okna głównego - nadawanie z okna zakładki wymaga tej samej zgody.
    @Published var txArmed = false
    /// Zmienia się przy rejestracji modułów - okna otwarte przed oknem głównym (przywrócone przez macOS) się odświeżają.
    @Published private(set) var revision = 0

    func registered() { revision += 1 }

    /// Strojenie do spotu z klastra - jak w oknie głównym (tryb, jeśli włączone „Ustaw tryb przy strojeniu”).
    func tune(to spot: DXSpot) {
        guard let cat, cat.isConnected, Bands.name(for: spot.frequencyHz) != nil else { return }
        let setsMode = UserDefaults.standard.object(forKey: "clusterSetsMode") as? Bool ?? true
        cat.tune(hz: spot.tuneHz, mode: setsMode ? spot.radioModeCode : nil)
    }
}

/// Zawartość zakładki w osobnym oknie - te same widoki co na dole okna głównego.
struct PanelContentView: View {
    let tab: ContentView.BottomTab
    @ObservedObject private var hub = PanelHub.shared
    private var logbook: LogbookStore { AppServices.shared.logbook }

    var body: some View {
        if let cat = hub.cat, let audio = hub.audio {
            content(cat: cat, audio: audio)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "macwindow").font(.largeTitle).foregroundStyle(.secondary)
                Text(L("Ta zakładka działa razem z oknem głównym - otwórz okno FT-710 Control."))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func content(cat: CATClient, audio: AudioManager) -> some View {
        switch tab {
        case .cw:
            if let cw = hub.cw { CWView(cw: cw, audio: audio, cat: cat, txArmed: hub.txArmed) }
        case .rtty:
            if let rtty = hub.rtty { RTTYView(rtty: rtty, audio: audio, cat: cat, txArmed: hub.txArmed) }
        case .psk:
            if let psk = hub.psk { PSKView(psk: psk, audio: audio, cat: cat, txArmed: hub.txArmed) }
        case .ft8:
            if let ft8 = hub.ft8 { FT8View(ft8: ft8, audio: audio, cat: cat, txArmed: hub.txArmed) }
        case .sstv:
            if let sstv = hub.sstv { SSTVView(sstv: sstv, audio: audio, cat: cat, txArmed: hub.txArmed) }
        case .pota:
            if let pota = hub.pota { POTAView(pota: pota, cat: cat) }
        case .contest:
            if let contest = hub.contest, let cluster = hub.cluster { ContestView(contest: contest, cat: cat, cluster: cluster) }
        case .propagation:
            if let cluster = hub.cluster {
                PropagationView(service: PropagationService.shared, cluster: cluster,
                                myCall: logbook.myCall, myGrid: logbook.myGrid)
            }
        case .dxCluster:
            if let cluster = hub.cluster { ClusterPanel(cat: cat, cluster: cluster, logbook: logbook) }
        case .spectrum:
            ScrollView(.vertical) { SpectrumPanel(cat: cat, audio: audio) }
        case .log, .audio:
            EmptyView()                                        // zawsze w oknie głównym
        }
    }
}

/// DX Cluster w oknie: obserwuje radio sam (pasmo do filtra), okno zakładki tego nie robi.
private struct ClusterPanel: View {
    @ObservedObject var cat: CATClient
    let cluster: DXClusterClient
    let logbook: LogbookStore

    var body: some View {
        DXClusterView(cluster: cluster, logbook: logbook,
                      currentBand: Bands.name(for: cat.activeFreq) ?? "",
                      canTune: cat.isConnected,
                      onTune: { spot in PanelHub.shared.tune(to: spot); logbook.prefill(spot.call) },
                      onSelect: { spot in logbook.prefill(spot.call) })
    }
}

/// Widmo audio w oknie (osobny „odbiorca” widma - liczone tylko, gdy ktoś je pokazuje).
private struct SpectrumPanel: View {
    @ObservedObject var cat: CATClient
    let audio: AudioManager

    var body: some View {
        SpectrumView(model: audio.spectrum, audio: audio, filter: audio.listeningFilter, dialHz: cat.activeFreq,
                     modeCode: cat.modeCode, receiving: audio.listening)
            .onAppear { audio.setSpectrumNeeded("spectrumWindow", true) }
            .onDisappear { audio.setSpectrumNeeded("spectrumWindow", false) }
    }
}

/// Osobne okno zakładki: nagłówek z przyciskiem „Do okna głównego”, menu kart i zawartość.
struct PanelWindowView: View {
    let tab: ContentView.BottomTab
    @State private var window: NSWindow?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(L(tab.rawValue)).font(.headline).foregroundStyle(Theme.header)
                Spacer()
                AlertBellButton()
                WindowTabsMenu(window: window)
                Button {
                    PanelPlacement.setDetached(tab, false)
                    NotificationCenter.default.post(name: .panelDocked, object: nil, userInfo: ["panel": tab.rawValue])
                    window?.close()
                } label: {
                    Label(L("Do okna głównego"), systemImage: "rectangle.bottomhalf.inset.filled")
                }
                .help(L("Przypnij tę zakładkę z powrotem pod skopem w oknie głównym"))
            }
            Divider()
            PanelContentView(tab: tab)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(12)
        .frame(minWidth: 640, minHeight: 320)
        .background(Theme.background)
        .preferredColorScheme(.dark)
        .background(WindowTitleSetter(title: L(tab.rawValue), key: "panel:" + tab.rawValue, window: $window))
    }
}

/// Menu kart okna: dołącz to okno jako kartę do innego okna programu (zakładki, Dziennik, Pomiar SWR,
/// Kto mnie słyszy, Dziennik CAT, Konfiguracja, Pomoc) albo odłącz kartę z powrotem. Okna same się nie łączą.
struct WindowTabsMenu: View {
    let window: NSWindow?
    @State private var token = 0

    var body: some View {
        Menu {
            let others = PanelWindowRegistry.windows.filter { $0 !== window && $0.isVisible }
            if others.isEmpty {
                Text(L("Brak innych otwartych okien"))
            }
            ForEach(Array(others.enumerated()), id: \.offset) { _, other in
                Button(L("Dołącz jako kartę do: {1}", other.title)) {
                    guard let window else { return }
                    other.addTabbedWindow(window, ordered: .above)
                    window.makeKeyAndOrderFront(nil)
                    token += 1
                }
            }
            if others.count > 0 {
                Divider()
                Button(L("Zgrupuj wszystkie okna w karty")) { WindowLayouts.groupAll(); token += 1 }
            }
            if let window, (window.tabbedWindows?.count ?? 0) > 1 {
                Divider()
                Button(L("Odłącz tę kartę do osobnego okna")) {
                    window.moveTabToNewWindow(nil)
                    token += 1
                }
                Button(L("Rozdziel wszystkie karty na osobne okna")) { WindowLayouts.ungroupAll(); token += 1 }
            }
            if let window {
                Divider()
                Button((window.tabGroup?.isTabBarVisible ?? false) ? L("Ukryj pasek kart") : L("Pokaż pasek kart")) {
                    window.toggleTabBar(nil); token += 1
                }
            }
            Divider()
            Text(L("Okno można też przeciągnąć za kartę na pasek kart innego okna"))
        } label: {
            Image(systemName: "square.on.square")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .id(token)
        .help(L("Karty: dołącz to okno jako kartę do innego okna (zakładki, Dziennik, Pomiar SWR, Kto mnie słyszy…) albo odłącz je z powrotem"))
    }
}

/// Okno narzędzia (Dziennik, Pomiar SWR, Kto mnie słyszy, Dziennik CAT, Konfiguracja, Pomoc) z menu kart
/// na pasku okna - można je łączyć w karty z oknami zakładek i ze sobą.
struct TabbableWindow: ViewModifier {
    let title: String
    /// Klucz okna do zapisanych układów (id sceny: "logbook", "heard"…).
    var id: String?
    @State private var window: NSWindow?

    func body(content: Content) -> some View {
        content
            .background(WindowTitleSetter(title: title, key: id, window: $window))
            .toolbar {
                ToolbarItem(placement: .primaryAction) { WindowTabsMenu(window: window) }
            }
    }
}

extension View {
    func tabbableWindow(_ title: String, id: String? = nil) -> some View { modifier(TabbableWindow(title: title, id: id)) }
}

/// Okna, które można łączyć w karty (do menu kart).
@MainActor
enum PanelWindowRegistry {
    private static var refs: [WeakWindow] = []
    private final class WeakWindow {
        weak var window: NSWindow?
        var key: String?
        init(_ w: NSWindow, key: String?) { window = w; self.key = key }
    }

    static var windows: [NSWindow] {
        refs.removeAll { $0.window == nil }
        return refs.compactMap(\.window)
    }

    static func register(_ window: NSWindow, key: String? = nil) {
        refs.removeAll { $0.window == nil }
        if let ref = refs.first(where: { $0.window === window }) {
            if let key { ref.key = key }
            return
        }
        refs.append(WeakWindow(window, key: key))
        WindowTabBarPreference.applyOnOpen(window)
    }

    /// Klucz okna do układów: "panel:FT8/FT4", "logbook", "heard"… (nil - okno spoza układów).
    static func key(of window: NSWindow) -> String? {
        if let key = refs.first(where: { $0.window === window })?.key { return key }
        guard let raw = window.identifier?.rawValue, !raw.isEmpty else { return nil }
        let id = raw.components(separatedBy: "-AppWindow").first ?? raw
        return WindowLayout.reopenableIDs.contains(id) ? id : nil
    }

    /// Otwarte okno o danym kluczu.
    static func window(forKey key: String) -> NSWindow? {
        windows.first { self.key(of: $0) == key }
    }
}

/// Ustawia tytuł okna (WindowGroup z wartością ma domyślnie tytuł sceny), wspólny identyfikator kart
/// i przekazuje okno widokowi.
struct WindowTitleSetter: NSViewRepresentable {
    let title: String
    var key: String? = nil
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in if let view { configure(view) } }   // bez trzymania zamkniętych widoków
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { [weak view] in if let view { configure(view) } }   // bez trzymania zamkniętych widoków
    }

    private func configure(_ view: NSView) {
        guard let win = view.window else { return }
        if win.title != title { win.title = title }
        if win.tabbingIdentifier != "ft710.panel" {
            win.tabbingIdentifier = "ft710.panel"
            // .automatic: macOS łączy okna w karty sam tylko przy ustawieniu systemowym „Preferuj karty: zawsze”;
            // poza tym - z menu kart w nagłówku okna
            win.tabbingMode = .automatic
            PanelWindowRegistry.register(win, key: key)
        }
        if window !== win { window = win }
    }
}

/// Konfiguracja → Program: które zakładki otwierają się w osobnym oknie.
struct PanelPlacementSettings: View {
    @AppStorage(PanelPlacement.storageKey) private var raw = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Zakładki w osobnych oknach")).font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 4) {
                ForEach(ContentView.BottomTab.allCases.filter(\.canDetach)) { tab in
                    Toggle(isOn: Binding(get: { raw.split(separator: ",").contains(Substring(tab.rawValue)) },
                                         set: { PanelPlacement.setDetached(tab, $0)
                                                raw = UserDefaults.standard.string(forKey: PanelPlacement.storageKey) ?? "" })) {
                        Text(L(tab.rawValue))
                    }
                    .toggleStyle(.checkbox)
                }
            }
            Text(L("Zaznaczone zakładki otwierają się w osobnym oknie (można je postawić obok albo na drugim monitorze i łączyć w karty), niezaznaczone - pod skopem. To samo zmienia przycisk ⧉+ obok zakładek i przycisk „Do okna głównego” w oknie zakładki."))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
