import Foundation
import Darwin

// MARK: - Wysyłanie UDP w formacie WSJT-X (GridTracker, JTAlert, inne programy)

/// FT-710 Control udaje dla innych programów WSJT-X: wysyła komunikaty UDP w formacie WSJT-X (QDataStream,
/// big-endian, magic 0xADBCCBDA, schemat 2) - tak jak WSJT-X z „Settings → Reporting → UDP Server”.
///
/// - Heartbeat (0) co 15 s, Status (1) co sekundę i przy zmianie - częstotliwość, tryb, DX, nadawanie;
/// - Decode (2) - każdy dekod FT8/FT4 (GridTracker rysuje stacje na mapie, liczy siatki i kraje);
/// - QSO Logged (5) i Logged ADIF (12) - po zapisaniu łączności (GridTracker oznacza ją jako zrobioną,
///   może ją przekazać dalej do LoTW/QRZ/Club Log, jeśli tak go ustawisz);
/// - odbiór odpowiedzi: Reply (4) - podwójne kliknięcie stacji w GridTracker wywołuje ją w FT-710 Control
///   (jak podwójne kliknięcie dekodu), Halt Tx (8) - zatrzymanie nadawania.
@MainActor
final class WSJTXBroadcaster {
    static let shared = WSJTXBroadcaster()

    static let enabledKey = "udpOut.enabled"
    static let hostKey = "udpOut.host"
    static let portKey = "udpOut.port"
    /// Domyślnie 2238: port 2237 zajmuje odbiór łączności z WSJT-X/JTDX w FT-710 Control (okno Dziennika).
    static let defaultPort = 2238
    private static let clientID = "FT-710 Control"

    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private var target = sockaddr_in()
    private var timer: Timer?
    private var tick = 0
    private var lastStatus: [UInt8] = []
    private var observer: NSObjectProtocol?

    var enabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    /// Start albo ponowne ustawienie po zmianie ustawień (Konfiguracja → FT8/FT4).
    func restart() {
        stop()
        guard enabled else { return }
        let d = UserDefaults.standard
        let host = (d.string(forKey: Self.hostKey) ?? "127.0.0.1").trimmingCharacters(in: .whitespaces)
        let port = d.object(forKey: Self.portKey) as? Int ?? Self.defaultPort
        guard let address = Self.resolve(host.isEmpty ? "127.0.0.1" : host, port: UInt16(clamping: port)) else {
            EventLog.shared.add("UDP", "nieznany adres \(host)")
            return
        }
        target = address
        let socketFD = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socketFD >= 0 else { return }
        var yes: Int32 = 1
        setsockopt(socketFD, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(socketFD, F_SETFL, fcntl(socketFD, F_GETFL) | O_NONBLOCK)
        fd = socketFD
        // odpowiedzi (Reply, Halt Tx) przychodzą na port, z którego wysyłamy
        let src = DispatchSource.makeReadSource(fileDescriptor: socketFD, queue: .main)
        src.setEventHandler { [weak self] in
            Task { @MainActor in self?.readReplies() }
        }
        src.setCancelHandler { Darwin.close(socketFD) }
        src.resume()
        source = src
        sendHeartbeat()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.everySecond() }
        }
        observer = NotificationCenter.default.addObserver(forName: .qsoLogged, object: nil, queue: .main) { [weak self] note in
            guard let id = note.userInfo?["id"] as? UUID else { return }      // import ADIF nie wysyła
            Task { @MainActor in self?.sendLogged(id) }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if fd >= 0 { send(Self.message(type: 6) { _ in }) }          // Close - program kończy
        source?.cancel()
        source = nil
        fd = -1
        lastStatus = []
    }

    // MARK: Wysyłanie

    private func everySecond() {
        tick += 1
        if tick % 15 == 0 { sendHeartbeat() }
        sendStatus(force: tick % 10 == 0)
    }

    private func sendHeartbeat() {
        send(Self.message(type: 0) { m in
            m.u32(3)                                               // najwyższy obsługiwany schemat
            m.utf8(ADIF.programVersion)
            m.utf8("")
        })
    }

    /// Status: częstotliwość radia, tryb, DX, nadawanie. Wysyłany przy zmianie (i co 10 s).
    private func sendStatus(force: Bool) {
        // FT8 i radio należą do okna głównego - bez nich (okno zamknięte) nie ma czego zgłaszać
        guard let ft8 = DiagnosticsHub.shared.ft8, let rig = DiagnosticsHub.shared.cat else { return }
        let logbook = AppServices.shared.logbook
        let data = Self.message(type: 1) { m in
            m.u64(UInt64(max(0, rig.activeFreq)))
            m.utf8(ft8.mode.rawValue)
            m.utf8(ft8.dxCall.uppercased())
            m.utf8("")                                             // raport
            m.utf8(ft8.mode.rawValue)
            m.bool(ft8.txEnabled)
            m.bool(ft8.transmitting)
            m.bool(ft8.enabled)                                    // dekodowanie
            m.u32(UInt32(max(0, ft8.rxFreq)))
            m.u32(UInt32(max(0, ft8.txFreq)))
            m.utf8(logbook.myCall.uppercased())
            m.utf8(String(logbook.myGrid.prefix(6)))
            m.utf8(ft8.dxGrid.uppercased())
            m.bool(false)                                          // watchdog TX
            m.utf8("")                                             // sub-mode
            m.bool(false)                                          // fast mode
            m.u8(0)                                                // special operation
            m.u32(UInt32.max)                                      // frequency tolerance - brak
            m.u32(UInt32(ft8.mode.period.rounded(.down)))          // T/R period (FT4: 7)
            m.utf8("FT-710 Control")                               // konfiguracja
            m.utf8(ft8.txText)
        }
        guard force || data != lastStatus else { return }
        lastStatus = data
        send(data)
    }

    /// Dekody cyklu FT8/FT4 (bez własnych komunikatów).
    func sendDecodes(_ items: [FTDecode]) {
        guard fd >= 0 else { return }
        for item in items where !item.isTX && !item.isSeparator && !item.text.isEmpty {
            send(Self.message(type: 2) { m in
                m.bool(true)                                       // nowy
                m.u32(Self.msSinceMidnightUTC(item.slot))
                m.i32(Int32(item.snr))
                m.double(item.dt)
                m.u32(UInt32(max(0, item.freq)))
                m.utf8(item.mode == .ft8 ? "~" : "+")              // FT8 „~”, FT4 „+” jak w WSJT-X
                m.utf8(item.text)
                m.bool(false)                                      // niska pewność
                m.bool(false)                                      // spoza eteru
            })
        }
    }

    /// Zapisana łączność: QSO Logged (5) i Logged ADIF (12).
    private func sendLogged(_ id: UUID) {
        guard fd >= 0, let qso = AppServices.shared.logbook.qsos.first(where: { $0.id == id }) else { return }
        let logbook = AppServices.shared.logbook
        send(Self.message(type: 5) { m in
            m.dateTime(qso.end ?? qso.start)
            m.utf8(qso.call)
            m.utf8(qso.grid)
            m.u64(UInt64(max(0, qso.freqHz)))
            m.utf8(qso.mode)
            m.utf8(qso.rstSent)
            m.utf8(qso.rstRcvd)
            m.utf8(qso.extra["TX_PWR"] ?? "")
            m.utf8(qso.comment)
            m.utf8(qso.name)
            m.dateTime(qso.start)
            m.utf8(logbook.myCall)                                 // operator
            m.utf8(logbook.myCall)
            m.utf8(logbook.myGrid)
            m.utf8("")                                             // wymiana wysłana
            m.utf8("")                                             // wymiana odebrana
            m.utf8("")                                             // propagacja
        })
        let adif = "<adif_ver:5>3.1.4\n<programid:14>FT-710 Control\n<EOH>\n" + ADIF.record(qso)
        send(Self.message(type: 12) { m in m.utf8(adif) })
    }

    private func send(_ data: [UInt8]) {
        guard fd >= 0 else { return }
        var address = target
        _ = data.withUnsafeBytes { buffer in
            withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { addr in
                    sendto(fd, buffer.baseAddress, buffer.count, 0, addr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    // MARK: Odbiór (Reply, Halt Tx)

    private func readReplies() {
        let size = 4096
        var buffer = [UInt8](repeating: 0, count: size)
        while fd >= 0 {
            let count = recv(fd, &buffer, size, 0)
            guard count > 0 else { return }
            handle(Array(buffer[0..<count]))
        }
    }

    private func handle(_ bytes: [UInt8]) {
        var r = Reader(bytes)
        guard r.u32() == 0xADBC_CBDA, r.u32() != nil, let type = r.u32(), r.utf8() != nil else { return }
        guard let ft8 = DiagnosticsHub.shared.ft8 else { return }
        switch type {
        case 4:                                                    // Reply - wywołaj stację jak podwójnym kliknięciem
            guard r.u32() != nil, r.i32() != nil, r.double() != nil, let df = r.u32(), r.utf8() != nil,
                  let message = r.utf8() else { return }
            let match = ft8.activity.last { $0.text == message && abs($0.freq - Int(df)) < 10 }
                ?? ft8.activity.last { $0.text == message }
            // jak podwójne kliknięcie dekodu w zakładce FT8 (nadawanie nadal wymaga „Odblokuj TX”)
            if let match { ft8.call(match) }
        case 8:                                                    // Halt Tx
            ft8.haltTX(L("Nadawanie zatrzymane z GridTracker"))
        default:
            break
        }
    }

    // MARK: Format WSJT-X

    private static func message(type: UInt32, _ body: (inout Writer) -> Void) -> [UInt8] {
        var m = Writer()
        m.u32(0xADBC_CBDA)
        m.u32(2)                                                   // schemat
        m.u32(type)
        m.utf8(clientID)
        body(&m)
        return m.bytes
    }

    private static func msSinceMidnightUTC(_ date: Date) -> UInt32 {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let start = calendar.startOfDay(for: date)
        return UInt32(max(0, date.timeIntervalSince(start) * 1000))
    }

    private static func resolve(_ host: String, port: UInt16) -> sockaddr_in? {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        if inet_pton(AF_INET, host, &address.sin_addr) == 1 { return address }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let info = result, let addr = info.pointee.ai_addr else {
            return nil
        }
        defer { freeaddrinfo(result) }
        addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { address.sin_addr = $0.pointee.sin_addr }
        return address
    }

    struct Writer {
        var bytes: [UInt8] = []
        mutating func u8(_ v: UInt8) { bytes.append(v) }
        mutating func bool(_ v: Bool) { bytes.append(v ? 1 : 0) }
        mutating func u32(_ v: UInt32) { withUnsafeBytes(of: v.bigEndian) { bytes.append(contentsOf: $0) } }
        mutating func i32(_ v: Int32) { withUnsafeBytes(of: v.bigEndian) { bytes.append(contentsOf: $0) } }
        mutating func u64(_ v: UInt64) { withUnsafeBytes(of: v.bigEndian) { bytes.append(contentsOf: $0) } }
        mutating func i64(_ v: Int64) { withUnsafeBytes(of: v.bigEndian) { bytes.append(contentsOf: $0) } }
        mutating func double(_ v: Double) { u64(v.bitPattern) }
        /// QByteArray z tekstem UTF-8 (długość + bajty).
        mutating func utf8(_ s: String) {
            let data = Array(s.utf8)
            u32(UInt32(data.count))
            bytes.append(contentsOf: data)
        }
        /// QDateTime: dzień juliański, ms od północy, strefa (1 = UTC).
        mutating func dateTime(_ date: Date) {
            let seconds = date.timeIntervalSince1970
            let days = Int64((seconds / 86_400).rounded(.down))
            i64(days + 2_440_588)
            u32(UInt32((seconds - Double(days) * 86_400) * 1000))
            u8(1)
        }
    }

    struct Reader {
        let bytes: [UInt8]
        var offset = 0
        init(_ bytes: [UInt8]) { self.bytes = bytes }

        private mutating func take(_ n: Int) -> [UInt8]? {
            guard offset + n <= bytes.count else { return nil }
            defer { offset += n }
            return Array(bytes[offset..<offset + n])
        }
        mutating func u32() -> UInt32? {
            guard let b = take(4) else { return nil }
            return b.reduce(UInt32(0)) { acc, byte in acc << 8 | UInt32(byte) }
        }
        mutating func i32() -> Int32? { u32().map { Int32(bitPattern: $0) } }
        mutating func double() -> Double? {
            guard let b = take(8) else { return nil }
            return Double(bitPattern: b.reduce(UInt64(0)) { acc, byte in acc << 8 | UInt64(byte) })
        }
        mutating func utf8() -> String? {
            guard let length = u32() else { return nil }
            if length == 0xFFFF_FFFF { return "" }
            return take(Int(length)).map { String(decoding: $0, as: UTF8.self) }
        }
    }
}
