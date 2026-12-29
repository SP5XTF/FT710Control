import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Log dla autora: jeden plik tekstowy (opis testera + raport diagnostyczny + dziennik zdarzeń + skrót awarii).
/// Program sam niczego nie wysyła - tester widzi treść i wybiera sposób: e-mail, udostępnianie, plik albo GitHub.
@MainActor
enum TesterLog {
    /// Adres autora z Info.plist (wpisuje go build_app.sh z FT710_LOG_EMAIL albo FT710_CONTACT); pusty = brak.
    static var authorEmail: String? {
        let value = Bundle.main.object(forInfoDictionaryKey: "FT710LogEmail") as? String ?? ""
        return value.contains("@") ? value : nil
    }

    static var subject: String { L("Log z FT-710 Control {1}", ADIF.programVersion) }

    static func fullText(description: String, report: String) -> String {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return "== \(L("Opis problemu")) ==\n" + (trimmed.isEmpty ? "–" : trimmed) + "\n\n" + report
    }

    private static var fileName: String {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        return "FT710Control-log-\(stamp).txt"
    }

    /// Plik tymczasowy do wysłania.
    private static func temporaryFile(_ text: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            SettingsBackup.info(L("Nie udało się zapisać logu"), error.localizedDescription)
            return nil
        }
    }

    /// Nowa wiadomość w domyślnym programie pocztowym, z adresem autora i załączonym plikiem - wysyła ją tester.
    static func email(_ text: String, description: String) {
        guard let address = authorEmail, let url = temporaryFile(text) else { return }
        let items: [Any] = [description.isEmpty ? L("Opis problemu") + ": " : description, url]
        guard let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: items) else {
            SettingsBackup.info(L("Brak programu pocztowego"),
                                L("Zapisz plik i wyślij go na adres {1}.", address))
            return
        }
        service.recipients = [address]
        service.subject = subject
        service.perform(withItems: items)
    }

    /// Systemowe menu udostępniania (Mail, Wiadomości, AirDrop…) przy kursorze.
    static func share(_ text: String) {
        guard let window = NSApp.keyWindow, let view = window.contentView, let url = temporaryFile(text) else { return }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        NSSharingServicePicker(items: [url])
            .show(relativeTo: NSRect(origin: point, size: NSSize(width: 1, height: 1)), of: view, preferredEdge: .minY)
    }

    /// Zapis do wybranego pliku; false - anulowano albo błąd.
    @discardableResult
    static func save(_ text: String) -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = fileName
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return true
        } catch {
            SettingsBackup.info(L("Nie udało się zapisać logu"), error.localizedDescription)
            return false
        }
    }

    /// Zapis pliku, potem formularz nowego zgłoszenia - plik tester przeciąga do niego sam.
    static func reportOnGitHub(_ text: String, description: String) {
        guard save(text), let url = issueURL(description: description) else { return }
        NSWorkspace.shared.open(url)
    }

    static func issueURL(description: String) -> URL? {
        let body = [description.isEmpty ? L("Opis problemu") + ": " : String(description.prefix(3000)), "",
                    "FT-710 Control \(ADIF.programVersion), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)", "",
                    L("(przeciągnij tutaj zapisany plik logu)")].joined(separator: "\n")
        var parts = URLComponents(string: "https://github.com/sp5xtf/FT710Control/issues/new")
        parts?.queryItems = [URLQueryItem(name: "body", value: body)]
        // „+” w zapytaniu GitHub odczytałby jako spację
        let query = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = query
        return parts?.url
    }
}

/// Okno „Wyślij log do autora” (menu Pomoc, Konfiguracja → Program).
struct TesterLogView: View {
    @State private var description = ""
    @State private var report = ""

    private var text: String { TesterLog.fullText(description: description, report: report) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Wyślij log do autora")).font(.title2.bold())
            Text(L("Co się stało? Co robiłeś, czego się spodziewałeś i o której godzinie to było."))
            TextEditor(text: $description)
                .font(.body)
                .frame(height: 90)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.4)))
            HStack {
                Text(L("Do pliku trafi:")).font(.headline)
                Spacer()
                Button(L("Odśwież")) { refresh() }
            }
            TextEditor(text: .constant(report))
                .font(.system(size: 11, design: .monospaced))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.4)))
            Text(L("Program sam niczego nie wysyła. W pliku nie ma haseł, loginów, adresów e-mail, imienia ani QTH, ale są znaki wywoławcze i częstotliwości. Zgłoszenia na GitHubie są publiczne."))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(L("Zgłoś na GitHubie…")) { TesterLog.reportOnGitHub(text, description: description) }
                    .help(L("Zapisuje plik i otwiera formularz zgłoszenia - plik przeciągnij do niego"))
                Spacer()
                Button(L("Zapisz plik…")) { TesterLog.save(text) }
                Button(L("Udostępnij…")) { TesterLog.share(text) }
                    .help(L("Mail, Wiadomości, AirDrop i inne programy"))
                if TesterLog.authorEmail != nil {
                    Button(L("Wyślij e-mailem…")) { TesterLog.email(text, description: description) }
                        .buttonStyle(.borderedProminent)
                        .help(L("Otwiera nową wiadomość do autora z załączonym plikiem"))
                }
            }
        }
        .padding(20)
        .frame(minWidth: 680, minHeight: 560)
        .onAppear { refresh() }
    }

    private func refresh() { report = DiagnosticsHub.shared.report() }
}
