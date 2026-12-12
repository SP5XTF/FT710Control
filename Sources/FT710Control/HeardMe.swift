import SwiftUI
import MapKit
import Combine
import Network

/// Raport odbioru z PSKReporter: kto i gdzie odebrał Twój sygnał.
struct HeardReport: Identifiable, Equatable {
    var id: String { receiver + "|" + band }
    let receiver: String
    let grid: String
    let hz: Int
    let mode: String
    let snr: Int?
    let time: Date
    /// Źródło: PSKReporter albo RBN (skimmery CW / RTTY).
    var source = "PSK"
    /// RBN nie podaje lokatora skimmera - środek jego kraju z cty.dat.
    var fixedCoordinate: CLLocationCoordinate2D?
    var band: String { LogFrequency.band(for: hz) ?? "?" }
    var coordinate: CLLocationCoordinate2D? { fixedCoordinate ?? Geo.coordinate(fromGrid: grid) }

    static func == (a: HeardReport, b: HeardReport) -> Bool {
        a.receiver == b.receiver && a.hz == b.hz && a.time == b.time && a.snr == b.snr
    }
}

/// Położenie Słońca i terminator (linia dnia i nocy) - wzory astronomiczne (deklinacja, równanie czasu).
enum SolarTerminator {
    /// Punkt podsłoneczny (szerokość = deklinacja Słońca, długość z czasu UTC i równania czasu), stopnie.
    static func subsolarPoint(at date: Date) -> (latitude: Double, longitude: Double) {
        let rad = Double.pi / 180
        let n = date.timeIntervalSince1970 / 86_400 + 2_440_587.5 - 2_451_545.0     // dni od J2000
        let meanLongitude = (280.460 + 0.985_647_4 * n).truncatingRemainder(dividingBy: 360)
        let anomaly = (357.528 + 0.985_600_3 * n) * rad
        let eclipticLongitude = (meanLongitude + 1.915 * sin(anomaly) + 0.020 * sin(2 * anomaly)) * rad
        let obliquity = (23.439 - 0.000_000_4 * n) * rad
        let declination = asin(sin(obliquity) * sin(eclipticLongitude)) / rad
        let rightAscension = atan2(cos(obliquity) * sin(eclipticLongitude), cos(eclipticLongitude)) / rad
        var equationDeg = meanLongitude - rightAscension                       // równanie czasu w stopniach
        equationDeg = (equationDeg + 540).truncatingRemainder(dividingBy: 360) - 180
        let seconds = date.timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400)
        let utcHours = seconds / 3600
        var longitude = -15 * (utcHours - 12) - equationDeg
        longitude = (longitude + 540).truncatingRemainder(dividingBy: 360) - 180
        return (declination, longitude)
    }

    /// Terminator: szerokość, na której Słońce jest na horyzoncie, dla długości co `step` stopni.
    static func terminator(at date: Date, step: Double = 2) -> [CLLocationCoordinate2D] {
        let sun = subsolarPoint(at: date)
        let rad = Double.pi / 180
        let declination = abs(sun.latitude) < 0.01 ? 0.01 : sun.latitude
        return stride(from: -180.0, through: 180.0, by: step).map { lon in
            let lat = atan(-cos((lon - sun.longitude) * rad) / tan(declination * rad)) / rad
            return CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }
    }

    /// Strona nocna: od terminatora do bieguna w ciemności (południowy, gdy Słońce nad półkulą północną).
    /// Trzy wielokąty po 120° długości - MapKit łączy wierzchołki najkrótszą drogą, więc jeden wielokąt
    /// od -180° do 180° zwijał się w ukośny pas przez całą mapę.
    static func nightPolygons(at date: Date) -> [[CLLocationCoordinate2D]] {
        let pole = subsolarPoint(at: date).latitude >= 0 ? -85.0 : 85.0
        return [(-180.0, -60.0), (-60.0, 60.0), (60.0, 180.0)].map { range in
            let line = terminator(at: date, step: 2).filter { $0.longitude >= range.0 && $0.longitude <= range.1 }
            return line + [CLLocationCoordinate2D(latitude: pole, longitude: range.1),
                           CLLocationCoordinate2D(latitude: pole, longitude: range.0)]
        }
    }

    /// Czy w danym miejscu jest noc (Słońce pod horyzontem).
    static func isNight(_ coordinate: CLLocationCoordinate2D, at date: Date) -> Bool {
        let sun = subsolarPoint(at: date)
        let rad = Double.pi / 180
        let elevation = sin(coordinate.latitude * rad) * sin(sun.latitude * rad)
            + cos(coordinate.latitude * rad) * cos(sun.latitude * rad) * cos((coordinate.longitude - sun.longitude) * rad)
        return elevation < 0
    }
}

/// Odbiór raportów z PSKReporter (XML: elementy receptionReport) - odpytywanie najwyżej co 5 minut.
@MainActor
final class HeardMeService: ObservableObject {
    static let shared = HeardMeService()
    static let minimumInterval: TimeInterval = 300
    static let windows: [(seconds: Int, name: String)] = [(900, "15 min"), (3600, "1 h"), (21_600, "6 h"), (86_400, "24 h")]

    @Published var windowSeconds: Int { didSet { UserDefaults.standard.set(windowSeconds, forKey: "heard.window") } }
    @Published var bandFilter = ""
    @Published var autoRefresh: Bool { didSet { UserDefaults.standard.set(autoRefresh, forKey: "heard.auto") } }
    @Published private var pskReports: [HeardReport] = []
    @Published private var rbnReports: [HeardReport] = []
    /// Raporty z obu źródeł - najnowszy od każdego odbiorcy na każdym paśmie.
    var reports: [HeardReport] { Self.latestPerReceiver(pskReports + rbnReports) }
    @Published private(set) var status = ""
    /// Reverse Beacon Network na żywo (telnet.reversebeacon.net:7000 - skimmery CW i RTTY).
    @Published var rbnEnabled: Bool {
        didSet {
            UserDefaults.standard.set(rbnEnabled, forKey: "heard.rbn")
            if rbnEnabled, autoTask != nil { startRBN() } else if !rbnEnabled { rbn.stop(); rbnStatus = "" }
        }
    }
    @Published private(set) var rbnStatus = ""
    /// Które źródła pokazać na mapie i liście (osobno PSKReporter i RBN - żeby się nie mieszały).
    @Published var showPSK: Bool { didSet { UserDefaults.standard.set(showPSK, forKey: "heard.showPSK") } }
    @Published var showRBN: Bool { didSet { UserDefaults.standard.set(showRBN, forKey: "heard.showRBN") } }
    private let rbn = RBNListener()
    @Published private(set) var lastFetch: Date?
    @Published private(set) var loading = false
    private var autoTask: Task<Void, Never>?

    private init() {
        let saved = UserDefaults.standard.integer(forKey: "heard.window")
        windowSeconds = Self.windows.contains { $0.seconds == saved } ? saved : 3600
        autoRefresh = UserDefaults.standard.object(forKey: "heard.auto") as? Bool ?? true
        rbnEnabled = UserDefaults.standard.object(forKey: "heard.rbn") as? Bool ?? true
        showPSK = UserDefaults.standard.object(forKey: "heard.showPSK") as? Bool ?? true
        showRBN = UserDefaults.standard.object(forKey: "heard.showRBN") as? Bool ?? true
    }

    private func sourceShown(_ r: HeardReport) -> Bool { r.source == "RBN" ? showRBN : showPSK }

    /// Liczba odbiorców z danego źródła w bieżącym okresie i paśmie (przy przełącznikach źródeł).
    func count(source: String) -> Int {
        let cutoff = Date().addingTimeInterval(-Double(windowSeconds))
        return reports.filter { $0.source == source && $0.time >= cutoff && (bandFilter.isEmpty || $0.band == bandFilter) }.count
    }

    private func startRBN() {
        let call = myCall
        guard QRZClient.baseCall(call).count >= 3 else { return }
        rbn.onStatus = { [weak self] text in self?.rbnStatus = text }
        rbn.onSpot = { [weak self] spot in
            guard let self else { return }
            let match = CTYDatabase.shared.table?.lookup(spot.skimmer)
            let report = HeardReport(receiver: spot.skimmer, grid: "", hz: spot.hz, mode: spot.mode, snr: spot.snr,
                                     time: Date(), source: "RBN",
                                     fixedCoordinate: match.map { CLLocationCoordinate2D(latitude: $0.entity.latitude,
                                                                                        longitude: $0.entity.longitude) })
            let cutoff = Date().addingTimeInterval(-86_400)
            self.rbnReports = Self.latestPerReceiver(self.rbnReports.filter { $0.time > cutoff } + [report])
        }
        rbn.start(call: call)
    }

    var myCall: String { AppServices.shared.logbook.myCall.uppercased() }
    var myGrid: String { AppServices.shared.logbook.myGrid }

    /// Okres i pasmo filtrowane lokalnie (pobierane jest zawsze ostatnie 24 h) - przełączanie bez nowych zapytań.
    var filtered: [HeardReport] {
        let cutoff = Date().addingTimeInterval(-Double(windowSeconds))
        return reports.filter { $0.time >= cutoff && (bandFilter.isEmpty || $0.band == bandFilter) && sourceShown($0) }
    }

    /// Liczba odbiorców w danym okresie (z bieżącym filtrem pasma).
    func count(within seconds: Int) -> Int {
        let cutoff = Date().addingTimeInterval(-Double(seconds))
        return reports.filter { $0.time >= cutoff && (bandFilter.isEmpty || $0.band == bandFilter) && sourceShown($0) }.count
    }

    /// Zakres czasu pobranych raportów - np. gdy najstarszy jest sprzed 40 min, okresy 1 h / 6 h / 24 h są równe.
    var dataSpan: String? {
        guard let oldest = reports.map(\.time).min(), let newest = reports.map(\.time).max() else { return nil }
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "d.MM HH:mm"
        return L("Raporty od {1} do {2} UTC (PSKReporter podaje ostatnie 24 h, najnowszy raport od każdej stacji na paśmie)",
                 f.string(from: oldest), f.string(from: newest))
    }

    func distanceKm(_ report: HeardReport) -> Int? {
        guard let home = Geo.coordinate(fromGrid: myGrid), let there = report.coordinate else { return nil }
        return Int(Geo.distanceKm(home, there).rounded())
    }

    /// Okno otwarte: pierwsze pobranie i (opcja) odświeżanie co 5 minut.
    func start() {
        refresh()
        if rbnEnabled { startRBN() }
        guard autoTask == nil else { return }
        autoTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.minimumInterval * 1_000_000_000))
                guard let self else { return }
                if self.autoRefresh { self.refresh() }
            }
        }
    }

    func stop() { autoTask?.cancel(); autoTask = nil; rbn.stop() }

    func refresh() {
        guard !loading else { return }
        let call = myCall
        guard QRZClient.baseCall(call).count >= 3 else { status = L("Wpisz swój znak w Profilu stacji."); return }
        if let last = lastFetch, Date().timeIntervalSince(last) < Self.minimumInterval {
            let wait = Int(Self.minimumInterval - Date().timeIntervalSince(last))
            status = L("PSKReporter prosi o odpytywanie najwyżej co 5 minut - następne za {1} s.", wait)
            return
        }
        var components = URLComponents(string: "https://retrieve.pskreporter.info/query")!
        components.queryItems = [URLQueryItem(name: "senderCallsign", value: call),
                                 URLQueryItem(name: "flowStartSeconds", value: "-86400"),
                                 URLQueryItem(name: "rronly", value: "1"),
                                 URLQueryItem(name: "noactive", value: "1"),
                                 URLQueryItem(name: "appcontact", value: "FT710Control")]
        guard let url = components.url else { return }
        loading = true
        status = L("Pobieranie z PSKReporter…")
        Task { @MainActor in
            defer { loading = false }
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            request.setValue("FT710Control/" + ADIF.programVersion, forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else {
                status = L("PSKReporter nie odpowiada - spróbuj później.")
                lastFetch = Date()
                return
            }
            lastFetch = Date()
            pskReports = Self.latestPerReceiver(Self.parse(data))
            status = reports.isEmpty
                ? L("Brak raportów - nadawaj FT8/FT4/PSK/JS8 z włączonym raportowaniem do PSKReporter.")
                : L("{1} odbiorców · pobrano {2}", reports.count, DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short))
        }
    }

    /// Najnowszy raport dla każdej pary odbiorca + pasmo.
    static func latestPerReceiver(_ reports: [HeardReport]) -> [HeardReport] {
        var best: [String: HeardReport] = [:]
        for report in reports where report.time > (best[report.id]?.time ?? .distantPast) { best[report.id] = report }
        return best.values.sorted { $0.time > $1.time }
    }

    /// XML PSKReporter: <receptionReport receiverCallsign=… receiverLocator=… frequency=… flowStartSeconds=… mode=… sNR=…/>
    static func parse(_ data: Data) -> [HeardReport] {
        let delegate = ReportParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.reports
    }

    private final class ReportParser: NSObject, XMLParserDelegate {
        var reports: [HeardReport] = []
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            guard elementName == "receptionReport", let receiver = attributes["receiverCallsign"],
                  let grid = attributes["receiverLocator"], let freq = attributes["frequency"].flatMap(Int.init),
                  let seconds = attributes["flowStartSeconds"].flatMap(Double.init) else { return }
            reports.append(HeardReport(receiver: receiver.uppercased(), grid: grid, hz: freq,
                                       mode: attributes["mode"] ?? "", snr: attributes["sNR"].flatMap(Int.init),
                                       time: Date(timeIntervalSince1970: seconds)))
        }
    }
}

// MARK: - Mapa

/// Mapa płaska: odbiorcy (kolor pasma), Twoja stacja, linie po kole wielkim, noc i terminator.
struct HeardMeMap: NSViewRepresentable {
    let reports: [HeardReport]
    let home: CLLocationCoordinate2D?
    let now: Date
    /// Znaki odbiorców przy kropkach.
    var showLabels = false
    /// Przy znaku na mapie także raport SNR (np. „SP9XYZ -12”).
    var labelSNR = false
    /// Zwiększany przyciskiem „Cały świat” - mapa oddala się do całej Ziemi.
    var worldRequest = 0
    /// 0 - ciemna mapa (wyciszone nazwy miast), 1 - satelita z nazwami.
    var mapStyle = 0
    /// Kolor kropek i linii: true - wg siły sygnału (SNR), false - wg pasma.
    var colorBySNR = true
    /// Przyciski + / − / widok startowy nad mapą.
    var zoom: MapZoomController? = nil

    /// Kolor wg SNR: czerwony (słabo, ok. -24 dB) → żółty → zielony (mocno, +10 dB i więcej).
    static func snrColor(_ snr: Int?) -> NSColor {
        guard let snr else { return NSColor(calibratedWhite: 0.6, alpha: 1) }
        let t = min(max(Double(snr + 24) / 34, 0), 1)
        return NSColor(calibratedHue: CGFloat(t * 0.33), saturation: 0.85, brightness: 1.0, alpha: 1)
    }

    static func apply(style: Int, to map: MKMapView) {
        if style == 1 {
            let config = MKHybridMapConfiguration(elevationStyle: .flat)
            config.pointOfInterestFilter = .excludingAll
            map.preferredConfiguration = config
        } else {
            let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            config.pointOfInterestFilter = .excludingAll
            config.showsTraffic = false
            map.preferredConfiguration = config
        }
        map.appearance = NSAppearance(named: .darkAqua)            // ciemne tło i ciemne dymki (callout)
    }

    func makeNSView(context: Context) -> MKMapView {
        let map = ZoomableMKMapView()                               // kółko myszy przybliża i oddala
        Self.apply(style: mapStyle, to: map)
        context.coordinator.mapStyle = mapStyle
        map.delegate = context.coordinator
        map.showsCompass = false
        // pozwól oddalić mapę do całej Ziemi (domyślny limit MapKit nie pokazywał np. Australii)
        map.cameraZoomRange = MKMapView.CameraZoomRange(maxCenterCoordinateDistance: 60_000_000)
        // Kamera nad własnym QTH. setRegion z rozpiętością ~330° MapKit „normalizował” i środek lądował na Pacyfiku.
        let center = home ?? CLLocationCoordinate2D(latitude: 50, longitude: 15)
        map.setCamera(MKMapCamera(lookingAtCenter: center, fromDistance: Self.startDistance, pitch: 0, heading: 0),
                      animated: false)
        context.coordinator.centeredOn = home
        zoom?.map = map
        zoom?.homeRegion = MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: 60, longitudeDelta: 90))
        return map
    }

    func updateNSView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        // QTH poznane po utworzeniu mapy (profil, lokator) - wyśrodkuj raz na nim
        if let home, c.centeredOn == nil {
            c.centeredOn = home
            map.setCamera(MKMapCamera(lookingAtCenter: home, fromDistance: Self.startDistance, pitch: 0, heading: 0),
                          animated: false)
            zoom?.homeRegion = MKCoordinateRegion(center: home, span: MKCoordinateSpan(latitudeDelta: 60, longitudeDelta: 90))
        }
        if worldRequest != c.worldRequest {
            c.worldRequest = worldRequest
            let center = CLLocationCoordinate2D(latitude: min(max(home?.latitude ?? 30, -30), 30),
                                                longitude: home?.longitude ?? 15)
            map.setCamera(MKMapCamera(lookingAtCenter: center, fromDistance: 50_000_000, pitch: 0, heading: 0),
                          animated: true)
        }
        c.showLabels = showLabels
        if mapStyle != c.mapStyle {
            c.mapStyle = mapStyle
            Self.apply(style: mapStyle, to: map)
        }
        // noc i terminator - co minutę
        let minute = Int(now.timeIntervalSince1970 / 60)
        if minute != c.drawnMinute {
            c.drawnMinute = minute
            map.removeOverlays(map.overlays.filter {
                let tag = ($0 as? MKShape)?.title
                return tag == Self.nightTag || tag == Self.terminatorTag
            })
            // noc jako jedna nakładka z trzech części - osobne wielokąty dawały ciemne pionowe paski na łączeniach
            let pieces = SolarTerminator.nightPolygons(at: now).map { MKPolygon(coordinates: $0, count: $0.count) }
            let night = MKMultiPolygon(pieces)
            night.title = Self.nightTag
            map.addOverlay(night, level: .aboveRoads)
            let line = SolarTerminator.terminator(at: now)
            let terminator = MKPolyline(coordinates: line, count: line.count)
            terminator.title = Self.terminatorTag
            map.addOverlay(terminator, level: .aboveRoads)
        }
        // odbiorcy - tylko po zmianie listy
        let signature = reports.map { $0.id + "\($0.time.timeIntervalSince1970)" }.joined(separator: ",")
            + "\(home?.latitude ?? 0)" + (showLabels ? "L" : "") + (labelSNR ? "D" : "") + (colorBySNR ? "S" : "B")
        guard signature != c.drawnSignature else { return }
        c.drawnSignature = signature
        map.removeAnnotations(map.annotations)
        map.removeOverlays(map.overlays.filter { $0 is MKGeodesicPolyline })
        if let home {
            let annotation = ReceiverAnnotation(coordinate: home, color: .white, title: L("Twoja stacja"), subtitle: nil)
            annotation.isHome = true
            map.addAnnotation(annotation)
        }
        for report in reports.prefix(500) {
            guard let coordinate = report.coordinate else { continue }
            let color = colorBySNR ? Self.snrColor(report.snr) : NSColor(PropagationView.bandColor(report.band))
            let snr = report.snr.map { " \($0 > 0 ? "+" : "")\($0) dB" } ?? ""
            let annotation = ReceiverAnnotation(coordinate: coordinate, color: color, title: report.receiver,
                                                subtitle: "\(report.band) \(report.mode)\(snr)")
            annotation.label = report.receiver
                + (labelSNR ? (report.snr.map { " \($0 > 0 ? "+" : "")\($0)" } ?? "") : "")
            map.addAnnotation(annotation)
            if let home, reports.count <= 300 {
                let path = MKGeodesicPolyline(coordinates: [home, coordinate], count: 2)
                path.title = Self.colorTag(color)                         // kolor linii zapisany w title (#RRGGBB)
                map.addOverlay(path, level: .aboveRoads)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    // Nakładki to zwykłe obiekty MapKit, rozróżniane polem title (noc, terminator, pasmo linii). Własne podklasy
    // z polami Swift (PathLine z polem color) tworzone inicjalizatorem Objective-C miały niezainicjalizowane pole -
    // przypisanie koloru zwalniało przypadkowy wskaźnik (awaria 0.9.4 w updateNSView po kilkudziesięciu minutach).
    static let nightTag = "ft710.night"
    /// Wysokość kamery na starcie: Europa z okolicami nad własnym QTH (ok. 12 000 km).
    static let startDistance: CLLocationDistance = 12_000_000

    static func colorTag(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }

    static func color(fromTag tag: String?) -> NSColor {
        guard let tag, tag.hasPrefix("#"), tag.count == 7, let value = Int(tag.dropFirst(), radix: 16) else { return .gray }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
    static let terminatorTag = "ft710.terminator"

    final class ReceiverAnnotation: NSObject, MKAnnotation {
        let coordinate: CLLocationCoordinate2D
        let color: NSColor
        let title: String?
        let subtitle: String?
        var isHome = false
        /// Tekst plakietki przy kropce (znak, opcjonalnie z raportem dB).
        var label = ""
        init(coordinate: CLLocationCoordinate2D, color: NSColor, title: String?, subtitle: String?) {
            self.coordinate = coordinate; self.color = color; self.title = title; self.subtitle = subtitle
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var drawnMinute = -1
        var drawnSignature = ""
        var showLabels = false
        var worldRequest = 0
        var mapStyle = -1
        var centeredOn: CLLocationCoordinate2D?

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let night = overlay as? MKMultiPolygon, night.title == HeardMeMap.nightTag {
                let renderer = MKMultiPolygonRenderer(multiPolygon: night)
                renderer.fillColor = NSColor(calibratedRed: 0, green: 0.02, blue: 0.08, alpha: 0.5)
                renderer.strokeColor = .clear
                renderer.lineWidth = 0
                return renderer
            }
            if let path = overlay as? MKGeodesicPolyline {               // przed MKPolyline (podklasa)
                let renderer = MKPolylineRenderer(polyline: path)
                renderer.strokeColor = HeardMeMap.color(fromTag: path.title).withAlphaComponent(0.55)
                renderer.lineWidth = 1.6
                return renderer
            }
            if let line = overlay as? MKPolyline, line.title == HeardMeMap.terminatorTag {
                let renderer = MKPolylineRenderer(polyline: line)
                renderer.strokeColor = NSColor.systemOrange.withAlphaComponent(0.9)
                renderer.lineWidth = 2
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let receiver = annotation as? ReceiverAnnotation else { return nil }
            let view = MKAnnotationView(annotation: receiver, reuseIdentifier: nil)
            let size: CGFloat = receiver.isHome ? 14 : 10
            // znak przy kropce (opcja „Znaki na mapie”): kolorowy tekst na ciemnej plakietce
            let label = showLabels && !receiver.isHome ? (receiver.label.isEmpty ? (receiver.title ?? "") : receiver.label) : ""
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .bold),
                .foregroundColor: receiver.color.blended(withFraction: 0.25, of: .white) ?? receiver.color
            ]
            let textSize = label.isEmpty ? .zero : (label as NSString).size(withAttributes: attributes)
            let plate = NSSize(width: textSize.width + 8, height: textSize.height + 2)
            let width = size + (label.isEmpty ? 0 : plate.width + 3)
            let height = max(size, plate.height)
            view.image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
                let dot = NSRect(x: 0, y: (height - size) / 2, width: size, height: size)
                let ring = NSBezierPath(ovalIn: dot.insetBy(dx: 1, dy: 1))
                (receiver.isHome ? NSColor.systemRed : receiver.color).setFill()
                ring.fill()
                ring.lineWidth = 1.5
                NSColor.black.withAlphaComponent(0.85).setStroke()
                ring.stroke()
                if !label.isEmpty {
                    let rect = NSRect(x: size + 3, y: (height - plate.height) / 2, width: plate.width, height: plate.height)
                    NSColor(calibratedWhite: 0.08, alpha: 0.82).setFill()
                    NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
                    (label as NSString).draw(at: NSPoint(x: rect.minX + 4, y: rect.minY + 1), withAttributes: attributes)
                }
                return true
            }
            view.centerOffset = CGPoint(x: (width - size) / 2, y: 0)             // kropka dokładnie w punkcie
            view.canShowCallout = true
            return view
        }
    }
}

/// Okno „Kto mnie słyszy” (menu Okno): mapa odbiorców z PSKReporter, noc i linia dnia i nocy.
struct HeardMeView: View {
    @ObservedObject var service = HeardMeService.shared
    @State private var now = Date()
    @AppStorage("heard.labels") private var showLabels = false
    @AppStorage("heard.labelSNR") private var labelSNR = true
    @AppStorage("heard.mapStyle") private var mapStyle = 0
    @AppStorage("heard.colorBySNR") private var colorBySNR = true
    @StateObject private var zoom = MapZoomController()
    @State private var worldRequest = 0
    private let clock = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var bands: [String] {
        let present = Set(service.reports.map(\.band))
        return SWRSweep.bands.map(\.name).filter { present.contains($0) }      // 160 m – 23 cm
    }

    var body: some View {
        HStack(spacing: 0) {
            HeardMeMap(reports: service.filtered, home: Geo.coordinate(fromGrid: service.myGrid), now: now,
                       showLabels: showLabels, labelSNR: labelSNR, worldRequest: worldRequest, mapStyle: mapStyle, colorBySNR: colorBySNR,
                       zoom: zoom)
                .overlay(alignment: .topLeading) { MapZoomButtons(controller: zoom) }
            Divider()
            sidePanel.frame(width: 290).padding(12)
        }
        .frame(minWidth: 960, minHeight: 560)
        .onAppear { service.start() }
        .onDisappear { service.stop() }
        .onReceive(clock) { now = $0 }
    }

    /// Skala kolorów SNR pod przełącznikami.
    private var snrLegend: some View {
        HStack(spacing: 6) {
            ForEach([-24, -15, -5, 5, 10], id: \.self) { snr in
                HStack(spacing: 3) {
                    Circle().fill(Color(nsColor: HeardMeMap.snrColor(snr))).frame(width: 8, height: 8)
                    Text(snr > 0 ? "+\(snr)" : "\(snr)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Text("dB").font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var sidePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Kto mnie słyszy")).font(.title3.bold())
            Text(service.myCall.isEmpty ? "–" : service.myCall).font(.headline.monospaced())
            Picker(L("Okres"), selection: $service.windowSeconds) {
                // przy okresie liczba odbiorców - od razu widać, że okres działa (i że starszych raportów brak)
                ForEach(HeardMeService.windows, id: \.seconds) { window in
                    Text("\(window.name) (\(service.count(within: window.seconds)))").tag(window.seconds)
                }
            }
            .pickerStyle(.segmented)
            if let span = service.dataSpan {
                Text(span).font(.caption2).foregroundStyle(.secondary)
            }
            Picker(L("Pasmo"), selection: $service.bandFilter) {
                Text(L("Wszystkie")).tag("")
                ForEach(bands, id: \.self) { Text($0).tag($0) }
            }
            HStack {
                Toggle(L("Znaki na mapie"), isOn: $showLabels)
                Toggle(L("z raportem dB"), isOn: $labelSNR)
                    .disabled(!showLabels)
                Spacer()
                Button(L("Cały świat")) { worldRequest += 1 }
            }
            // etykiety nad przełącznikami - w wąskim panelu „Mapa” łamała się pionowo litera po literze
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Mapa")).font(.caption).foregroundStyle(.secondary)
                    Picker(L("Mapa"), selection: $mapStyle) {
                        Text(L("Ciemna")).tag(0)
                        Text(L("Satelita")).tag(1)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Kolor")).font(.caption).foregroundStyle(.secondary)
                    Picker(L("Kolor"), selection: $colorBySNR) {
                        Text("SNR").tag(true)
                        Text(L("Pasmo")).tag(false)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(L("Źródła na mapie i liście")).font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    Toggle(L("PSKReporter ({1})", service.count(source: "PSK")), isOn: $service.showPSK)
                        .help(L("Raporty PSKReporter (FT8, FT4, PSK, JS8…)"))
                    Toggle(L("RBN ({1})", service.count(source: "RBN")), isOn: $service.showRBN)
                        .help(L("Spoty skimmerów Reverse Beacon Network (CW, RTTY)"))
                }
            }
            if colorBySNR { snrLegend }
            HStack {
                Button(L("Odśwież")) { service.refresh() }.disabled(service.loading)
                Toggle(L("co 5 min"), isOn: $service.autoRefresh)
                if service.loading { ProgressView().controlSize(.small) }
            }
            Toggle(L("RBN na żywo (skimmery CW / RTTY)"), isOn: $service.rbnEnabled)
                .help(L("Reverse Beacon Network (reversebeacon.net): skimmery, które słyszą Twoje CQ w CW lub RTTY - na żywo, póki okno jest otwarte. Położenie skimmera - środek jego kraju."))
            if service.rbnEnabled, !service.rbnStatus.isEmpty {
                Text(Lr(service.rbnStatus)).font(.caption).foregroundStyle(.secondary)
            }
            Text(Lr(service.status)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            summary
            Divider()
            receiverList
            Text(L("Dane: PSKReporter.info i RBN (reversebeacon.net) - raporty z ostatnich {1}. Ciemna strona - noc; pomarańczowa linia - terminator (linia dnia i nocy).",
                   HeardMeService.windows.first { $0.seconds == service.windowSeconds }?.name ?? ""))
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var summary: some View {
        let list = service.filtered
        let farthest = list.compactMap { r in service.distanceKm(r).map { (r, $0) } }.max { $0.1 < $1.1 }
        let perBand = Dictionary(grouping: list, by: \.band).mapValues(\.count).sorted { $0.key < $1.key }
        let night = list.filter { r in r.coordinate.map { SolarTerminator.isNight($0, at: now) } ?? false }.count
        return VStack(alignment: .leading, spacing: 4) {
            Text(L("Odbiorców: {1}", list.count)).font(.callout.bold())
            if let farthest {
                Text(L("Najdalej: {1} – {2} km", farthest.0.receiver, farthest.1)).font(.callout)
            }
            if !list.isEmpty {
                Text(L("Po nocnej stronie: {1}", night)).font(.caption).foregroundStyle(.secondary)
            }
            if !perBand.isEmpty {
                HStack(spacing: 6) {
                    ForEach(perBand, id: \.key) { band, count in
                        Text("\(band) \(count)").font(.caption.monospacedDigit())
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(PropagationView.bandColor(band).opacity(0.35), in: RoundedRectangle(cornerRadius: 3))
                    }
                }
            }
        }
    }

    private var receiverList: some View {
        let sorted = service.filtered.sorted { (service.distanceKm($0) ?? 0) > (service.distanceKm($1) ?? 0) }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(sorted) { report in
                    HStack(spacing: 6) {
                        Text(report.source == "RBN" ? "R" : "P")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(report.source == "RBN" ? Color.orange : Color.teal)
                            .frame(width: 10)
                            .help(report.source == "RBN" ? "RBN" : "PSKReporter")
                        Text(report.receiver).bold().frame(width: 78, alignment: .leading)
                        Text(report.band).frame(width: 38, alignment: .leading).foregroundStyle(PropagationView.bandColor(report.band))
                        Text(report.snr.map { $0 > 0 ? "+\($0)" : "\($0)" } ?? "").frame(width: 30, alignment: .trailing)
                        Text(service.distanceKm(report).map { "\($0) km" } ?? "").frame(maxWidth: .infinity, alignment: .trailing)
                            .foregroundStyle(.secondary)
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .help(L("{1} · {2} · {3} UTC", report.source == "RBN" ? "RBN" : report.grid, report.mode,
                            Self.time.string(from: report.time)))
                }
            }
        }
    }

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "HH:mm"
        return f
    }()
}


/// Reverse Beacon Network na żywo: telnet.reversebeacon.net:7000 (CW / RTTY). Węzeł nadaje wszystkie spoty
/// skimmerów; zostawiamy tylko te z naszym znakiem. Linia: „DX de EA5WU-#:  7024.0  SP5XTF  CW  14 dB  22 WPM  CQ  2131Z”.
@MainActor
final class RBNListener {
    struct Spot { let skimmer: String; let hz: Int; let mode: String; let snr: Int? }

    var onSpot: ((Spot) -> Void)?
    var onStatus: ((String) -> Void)?
    private var connection: NWConnection?
    private var buffer = Data()
    private var loggedIn = false
    private var myBase = ""
    private var call = ""
    private var reconnect: Task<Void, Never>?
    private let queue = DispatchQueue(label: "ft710.rbn")

    func start(call: String) {
        guard connection == nil else { return }
        self.call = call
        myBase = QRZClient.baseCall(call.uppercased())
        loggedIn = false
        buffer.removeAll()
        onStatus?(L("RBN: łączenie…"))
        let conn = NWConnection(host: "telnet.reversebeacon.net", port: 7000, using: .tcp)
        conn.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in self?.changed(state, conn) }
        }
        connection = conn
        conn.start(queue: queue)
        receive(conn)
    }

    func stop() {
        reconnect?.cancel()
        reconnect = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
    }

    private func changed(_ state: NWConnection.State, _ conn: NWConnection) {
        guard conn === connection else { return }
        switch state {
        case .ready:
            onStatus?(L("RBN: połączono - czekam na spoty {1}", call.uppercased()))
        case .failed(let error), .waiting(let error):
            onStatus?(L("RBN: {1} - ponowna próba za minutę", error.localizedDescription))
            retryLater()
        default:
            break
        }
    }

    private func retryLater() {
        stop()
        reconnect = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.reconnect = nil
            self.start(call: self.call)
        }
    }

    private func receive(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self, conn === self.connection else { return }
                if let data, !data.isEmpty { self.handle(data, conn) }
                if done || error != nil {
                    self.onStatus?(L("RBN: rozłączono - ponowna próba za minutę"))
                    self.retryLater()
                    return
                }
                self.receive(conn)
            }
        }
    }

    private func handle(_ data: Data, _ conn: NWConnection) {
        buffer.append(data)
        if !loggedIn {
            // monit „Please enter your call:” bez końca linii
            let text = String(decoding: buffer.suffix(200), as: UTF8.self).lowercased()
            if text.contains("call:") || text.contains("login:") {
                loggedIn = true
                conn.send(content: Data((call.uppercased() + "\r\n").utf8), completion: .contentProcessed { _ in })
                buffer.removeAll()
                return
            }
        }
        guard let newline = buffer.lastIndex(of: 10) else {
            if buffer.count > 16_384 { buffer.removeAll() }
            return
        }
        let complete = buffer[buffer.startIndex..<newline]
        buffer = Data(buffer[buffer.index(after: newline)...])
        for line in String(decoding: complete, as: UTF8.self).split(whereSeparator: \.isNewline) {
            if let spot = Self.parse(String(line), myBase: myBase) { onSpot?(spot) }
        }
    }

    /// „DX de SKIMMER-#: 7024.0 CALL CW 14 dB 22 WPM CQ 2131Z” → spot, gdy CALL to nasz znak (bez /P itd.).
    nonisolated static func parse(_ line: String, myBase: String) -> Spot? {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 6, parts[0] == "DX", parts[1] == "de" else { return nil }
        let skimmer = parts[2].replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-#", with: "")
        guard let khz = Double(parts[3]) else { return nil }
        let dx = parts[4].uppercased()
        let base = dx.split(separator: "/").map(String.init).max { $0.count < $1.count } ?? dx
        guard base == myBase || dx == myBase else { return nil }
        let mode = parts[5]
        var snr: Int?
        if let db = parts.firstIndex(of: "dB"), db > 0 { snr = Int(parts[db - 1]) }
        return Spot(skimmer: skimmer, hz: Int((khz * 1000).rounded()), mode: mode, snr: snr)
    }
}
