import SwiftUI
import CoreLocation

// MARK: - Pola formularza nowej łączności

/// Pole z opisem nad nim (jak w QLog).
struct EntryField<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            content
        }
    }
}

extension View {
    /// Ciemne, zaokrąglone tło pola; podświetlona ramka, gdy pole ma fokus.
    func entryBox(height: CGFloat = 28, highlighted: Bool = false) -> some View {
        self
            .padding(.horizontal, 8)
            .frame(height: height)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(highlighted ? Theme.accent : Color.white.opacity(0.10), lineWidth: highlighted ? 1.5 : 1))
    }
}

// MARK: - Informacje o stacji

/// Kraj z flagą, odległość i azymut (krótka i długa droga), czas lokalny stacji, czy już była w dzienniku.
struct StationInfoBox: View {
    let call: String
    let grid: String
    let record: QRZRecord?
    let myGrid: String
    let previous: [QSO]
    @ObservedObject private var cty = CTYDatabase.shared

    private var match: CTYMatch? {
        guard call.count >= 2 else { return nil }
        return cty.table?.lookup(call)
    }

    /// Położenie stacji: lokator z formularza, z QRZ, a w ostateczności środek kraju z cty.dat.
    private var target: (coordinate: CLLocationCoordinate2D, precise: Bool)? {
        if let c = Geo.coordinate(fromGrid: grid) { return (c, true) }
        if let lat = record?.latitude, let lon = record?.longitude {
            return (CLLocationCoordinate2D(latitude: lat, longitude: lon), true)
        }
        if let entity = match?.entity {
            return (CLLocationCoordinate2D(latitude: entity.latitude, longitude: entity.longitude), false)
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 8) {
            if let match {
                HStack(spacing: 10) {
                    Text(CountryFlag.emoji(for: match.entity))
                        .font(.system(size: 40))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(match.entity.name)
                            .font(.system(size: 18, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(verbatim: "\(match.continent) · CQ \(match.cqZone) · ITU \(match.ituZone) · \(match.entity.prefix)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                if let mine = Geo.coordinate(fromGrid: myGrid), let target {
                    let km = Geo.distanceKm(mine, target.coordinate)
                    let sp = Geo.bearing(mine, target.coordinate)
                    let lp = (sp + 180).truncatingRemainder(dividingBy: 360)
                    HStack {
                        Label(String(format: target.precise ? "%.0f km" : "≈ %.0f km", km), systemImage: "ruler")
                        Spacer()
                        Label(String(format: "%.0f° (LP %.0f°)", sp, lp), systemImage: "location.north.line")
                    }
                    .font(.system(size: 12).monospacedDigit())
                } else if myGrid.isEmpty {
                    Text(L("Ustaw swój lokator w Profilu stacji, aby widzieć odległość i azymut."))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack {
                        Image(systemName: "clock")
                        Text(Self.localTime(context.date, offsetHours: match.entity.utcOffsetHours))
                        Spacer()
                    }
                    .font(.system(size: 12).monospacedDigit())
                }
                status
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "person.crop.circle.badge.questionmark")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                    if cty.table == nil {
                        Text(L("Brak bazy krajów (cty.dat)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button(cty.updating ? L("Pobieranie…") : L("Pobierz bazę krajów")) { cty.update() }
                            .disabled(cty.updating)
                        if !cty.status.isEmpty {
                            Text(Lr(cty.status)).font(.caption2).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    } else {
                        Text(call.isEmpty ? L("Wpisz znak - tu pojawi się kraj, odległość, azymut i czas lokalny stacji.")
                                          : L("Nieznany prefiks"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .top)
        .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.08)))
    }

    /// „Nowa stacja” albo liczba łączności i ostatnia.
    @ViewBuilder private var status: some View {
        if let last = previous.max(by: { $0.start < $1.start }) {
            VStack(spacing: 2) {
                Text(L("Zrobione: {1} QSO", previous.count))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text(verbatim: Self.day.string(from: last.start) + " · " + last.band + " " + last.modeLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        } else if call.count >= 3 {
            Text(L("Nowa stacja"))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.ok)
                .frame(maxWidth: .infinity)
        }
    }

    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Czas lokalny stacji wg strefy kraju z cty.dat, np. „20:13 (UTC+1)”.
    static func localTime(_ date: Date, offsetHours: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: Int(offsetHours * 3600)) ?? TimeZone(identifier: "UTC")
        f.dateFormat = "HH:mm"
        let sign = offsetHours >= 0 ? "+" : "−"
        let hours = abs(offsetHours)
        let offset = hours == hours.rounded() ? String(Int(hours)) : String(format: "%.1f", hours)
        return L("czas lokalny {1} (UTC{2})", f.string(from: date), sign + offset)
    }
}

// MARK: - Flagi krajów

/// Flaga (emoji) dla kraju z cty.dat: nazwa kraju → kod ISO (z nazw systemowych + wyjątki), potem symbole regionu.
enum CountryFlag {
    /// Nazwy z cty.dat różne od angielskich nazw krajów w systemie.
    private static let overrides: [String: String] = [
        "Fed. Rep. of Germany": "DE", "European Russia": "RU", "Asiatic Russia": "RU", "Kaliningrad": "RU",
        "England": "GB", "Scotland": "GB", "Wales": "GB", "Northern Ireland": "GB", "Shetland Islands": "GB",
        "Isle of Man": "IM", "Guernsey": "GG", "Jersey": "JE", "United States": "US", "Alaska": "US", "Hawaii": "US",
        "Czech Republic": "CZ", "Slovak Republic": "SK", "Republic of Korea": "KR", "DPR of Korea": "KP",
        "Sardinia": "IT", "Sicily": "IT", "African Italy": "IT", "Balearic Islands": "ES", "Canary Islands": "ES",
        "Ceuta & Melilla": "ES", "Corsica": "FR", "European Turkey": "TR", "Asiatic Turkey": "TR",
        "Azores": "PT", "Madeira Islands": "PT", "Crete": "GR", "Dodecanese": "GR", "Mount Athos": "GR",
        "Svalbard": "SJ", "Jan Mayen": "SJ", "Aland Islands": "AX", "Market Reef": "AX", "Faroe Islands": "FO",
        "Vatican City": "VA", "Sov Mil Order of Malta": "IT", "Bosnia-Herzegovina": "BA", "North Macedonia": "MK",
        "Moldova": "MD", "Belarus": "BY", "Ukraine": "UA", "Netherlands": "NL", "Bonaire": "BQ", "Curacao": "CW",
        "Sint Maarten": "SX", "Puerto Rico": "PR", "US Virgin Islands": "VI", "Guam": "GU", "Taiwan": "TW",
        "Hong Kong": "HK", "Macao": "MO", "Kosovo": "XK", "Peoples Rep. of China": "CN", "Japan": "JP",
        "Rep. of South Sudan": "SS", "Republic of the Congo": "CG", "Dem. Rep. of the Congo": "CD",
        "Cote d'Ivoire": "CI", "United Arab Emirates": "AE", "Saudi Arabia": "SA", "Vietnam": "VN",
        "Brunei Darussalam": "BN", "Timor - Leste": "TL", "Eswatini": "SZ", "Cabo Verde": "CV"
    ]

    private static let byName: [String: String] = {
        var map: [String: String] = [:]
        let english = Locale(identifier: "en_US")
        for code in Locale.isoRegionCodes {
            if let name = english.localizedString(forRegionCode: code) { map[name.lowercased()] = code }
        }
        return map
    }()

    static func isoCode(for countryName: String) -> String? {
        overrides[countryName] ?? byName[countryName.lowercased()]
    }

    static func emoji(for entity: CTYEntity) -> String {
        guard let code = isoCode(for: entity.name), code.count == 2 else { return "🌐" }
        return code.uppercased().unicodeScalars
            .compactMap { UnicodeScalar(127_397 + $0.value) }
            .map { String($0) }
            .joined()
    }
}

/// Kolory pasm (formularz dziennika).
enum BandColors {
    static func color(_ band: String) -> Color {
        let colors: [String: Color] = ["160m": .brown, "80m": .purple, "60m": .indigo, "40m": .blue, "30m": .cyan,
                                       "20m": .green, "17m": .mint, "15m": .yellow, "12m": .orange, "10m": .red,
                                       "6m": .pink, "4m": .teal, "2m": .white, "70cm": .gray,
                                       "23cm": Color(red: 0.75, green: 0.55, blue: 1.0)]
        return colors[band] ?? .gray
    }
}
