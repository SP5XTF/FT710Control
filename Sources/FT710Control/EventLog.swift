import Foundation

/// Dziennik zdarzeń programu na dysku (~/Library/Logs/FT710Control) - do logu dla autora. W odróżnieniu od dzienników
/// w oknach (ostatnie kilkadziesiąt wpisów, znikają po zamknięciu) zostaje po awarii i ponownym uruchomieniu.
/// Zapis w tle, własną kolejką. Dwa pliki po najwyżej `limit` bajtów: bieżący i poprzedni.
final class EventLog: @unchecked Sendable {
    static let shared = EventLog(folder: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/FT710Control", isDirectory: true))

    private let queue = DispatchQueue(label: "ft710.eventlog", qos: .utility)
    private let folder: URL
    private let limit: Int
    private let file: URL
    private let previous: URL
    /// Istnieje, gdy program działa: znaleziony przy starcie = poprzednio program nie zamknął się normalnie.
    private let marker: URL
    private var handle: FileHandle?
    private var size = 0
    private let stamp = ISO8601DateFormatter()

    init(folder: URL, limit: Int = 512 * 1024) {
        self.folder = folder
        self.limit = limit
        file = folder.appendingPathComponent("zdarzenia.log")
        previous = folder.appendingPathComponent("zdarzenia-poprzednie.log")
        marker = folder.appendingPathComponent("dziala")
    }

    /// Start programu: wersja, system i informacja, czy poprzednie uruchomienie zakończyło się normalnie.
    func start(version: String) {
        queue.async { [self] in
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: marker.path) {
                write("PROGRAM", "! poprzednie uruchomienie bez normalnego zamknięcia (awaria, wymuszone zakończenie albo wyłączenie Maca)")
            }
            try? Data().write(to: marker)
            write("PROGRAM", "=== start \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        }
    }

    /// Normalne zamknięcie programu - czeka na zapis.
    func finish() {
        queue.sync {
            write("PROGRAM", "=== koniec")
            try? handle?.close()
            handle = nil
            try? FileManager.default.removeItem(at: marker)
        }
    }

    func add(_ area: String, _ text: String) {
        queue.async { [self] in write(area, text) }
    }

    /// Koniec dziennika (najnowsze wpisy, całe wiersze), najwyżej `maxBytes`.
    func recent(maxBytes: Int = 100_000) -> String {
        queue.sync {
            var data = (try? Data(contentsOf: file)) ?? Data()
            if data.count < maxBytes, let older = try? Data(contentsOf: previous) { data = older + data }
            guard data.count > maxBytes else { return String(decoding: data, as: UTF8.self) }
            let tail = data.suffix(maxBytes)
            let start = tail.firstIndex(of: 0x0A).map { tail.index(after: $0) } ?? tail.startIndex
            return String(decoding: tail[start...], as: UTF8.self)
        }
    }

    /// Tylko z kolejki `queue`.
    private func write(_ area: String, _ text: String) {
        let line = "\(stamp.string(from: Date())) [\(area)] \(text.replacingOccurrences(of: "\n", with: " "))\n"
        let data = Data(line.utf8)
        if handle != nil, size + data.count > limit {
            try? handle?.close()
            handle = nil
            try? FileManager.default.removeItem(at: previous)
            try? FileManager.default.moveItem(at: file, to: previous)
        }
        if handle == nil { open() }
        guard let handle else { return }
        do {
            try handle.write(contentsOf: data)
            size += data.count
        } catch {
            try? handle.close()
            self.handle = nil                                  // np. pełny dysk - następny wpis spróbuje od nowa
        }
    }

    private func open() {
        if !FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: file)
        size = Int((try? handle?.seekToEnd()) ?? 0)
    }
}

/// Usuwanie prywatnych danych z logu, który tester może dołączyć do publicznego zgłoszenia na GitHubie.
enum LogPrivacy {
    static let hidden = "***"

    /// Wartość ustawienia do logu: konta, loginy, imię i nazwisko oraz QTH ukryte, lokator skrócony do 4 znaków.
    static func setting(_ key: String, _ value: String) -> String {
        guard !value.isEmpty else { return value }
        let lower = key.lowercased()
        if lower == "mygrid" { return String(value.prefix(4)) }
        if ["account", "username", "login", "email"].contains(where: { lower.contains($0) }) { return hidden }
        if ["myname", "myqth"].contains(lower) || lower.hasPrefix("svc.") && lower.hasSuffix(".location") { return hidden }
        return value
    }

    /// Adresy e-mail, adres tunelu do pracy zdalnej i nazwa użytkownika Maca w ścieżkach.
    static func clean(_ text: String) -> String {
        var result = text
        for (pattern, replacement) in [
            (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, hidden),
            (#"https://[a-z0-9-]+\.trycloudflare\.com"#, "https://\(hidden).trycloudflare.com"),
            (#"/Users/[^/\s"]+"#, "/Users/\(hidden)")
        ] {
            result = result.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return result
    }
}

/// Raport awarii zapisany przez macOS (~/Library/Logs/DiagnosticReports/FT710Control-….ips) - do logu dla autora.
enum CrashReport {
    /// Najnowszy raport awarii programu z ostatnich `days` dni.
    static func latest(days: Double = 14) -> (date: Date, text: String)? {
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let newest = files
            .filter { $0.lastPathComponent.hasPrefix("FT710Control") && $0.pathExtension == "ips" }
            .compactMap { url -> (date: Date, url: URL)? in
                (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate.map { (date: $0, url: url) }
            }
            .max { $0.date < $1.date }
        guard let newest, Date().timeIntervalSince(newest.date) < days * 86_400,
              let text = try? String(contentsOf: newest.url, encoding: .utf8) else { return nil }
        return (newest.date, summary(text))
    }

    /// Skrót raportu .ips (pierwszy wiersz - nagłówek JSON, dalej treść JSON): przyczyna i stos wątku, który się
    /// zatrzymał. Pełny raport ma kilkaset kB. Nieznany format - początek pliku bez zmian.
    static func summary(_ ips: String) -> String {
        let parts = ips.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2, let body = object(String(parts[1])) else { return String(ips.prefix(20_000)) }
        var lines: [String] = []
        if let header = object(String(parts[0])) {
            lines.append("\(header["app_version"] ?? "?") (\(header["build_version"] ?? "?")), \(header["os_version"] ?? "?")")
        }
        for key in ["captureTime", "procLaunch", "exception", "termination", "asi"] {
            if let value = body[key] { lines.append("\(key): \(flat(value))") }
        }
        let images = body["usedImages"] as? [[String: Any]] ?? []
        func stack(_ title: String, _ frames: [[String: Any]]) {
            lines.append("\(title):")
            for (i, frame) in frames.prefix(40).enumerated() {
                let index = frame["imageIndex"] as? Int ?? -1
                let image = images.indices.contains(index) ? images[index]["name"] as? String ?? "?" : "?"
                let place = (frame["symbol"] as? String).map { "\($0) + \(frame["symbolLocation"] as? Int ?? 0)" }
                    ?? "0x" + String(frame["imageOffset"] as? Int ?? 0, radix: 16)
                lines.append("  \(i)  \(image)  \(place)")
            }
        }
        if let frames = body["lastExceptionBacktrace"] as? [[String: Any]] { stack("lastExceptionBacktrace", frames) }
        if let index = body["faultingThread"] as? Int, let threads = body["threads"] as? [[String: Any]],
           threads.indices.contains(index), let frames = threads[index]["frames"] as? [[String: Any]] {
            stack("faultingThread \(index)", frames)
        }
        return lines.joined(separator: "\n")
    }

    private static func object(_ json: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
    }

    private static func flat(_ value: Any) -> String {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return "\(value)" }
        return String(decoding: data, as: UTF8.self)
    }
}
