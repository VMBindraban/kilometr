import Foundation

struct Entry: Identifiable, Codable, Hashable {
    var id = UUID()
    var date = Date()
    var category = "Car"
    var description = ""
    /// Set for drives; the amount is then km × rate.
    var km: Double?
    var amount: Double = 0
    var notes = ""
    var attachments: [String] = []

    var isDrive: Bool { km != nil }

    func total(rate: Double) -> Double {
        guard let km else { return amount }
        return (km * rate * 100).rounded() / 100
    }
}

struct Profile: Codable {
    var name = NSFullUserName()
    var rate = 0.23
}

struct Month: Hashable, Comparable, Identifiable {
    let year: Int
    let month: Int
    var id: Self { self }

    init(_ date: Date) {
        let c = Calendar.current.dateComponents([.year, .month], from: date)
        year = c.year!
        month = c.month!
    }

    var start: Date { Calendar.current.date(from: DateComponents(year: year, month: month, day: 1))! }
    var title: String { start.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "en_GB"))) }

    static func < (a: Month, b: Month) -> Bool { (a.year, a.month) < (b.year, b.month) }
}

let dayFormat: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "dd/MM/yyyy"
    return f
}()

func euro(_ value: Double) -> String { String(format: "€%.2f", value) }

@MainActor
final class Store: ObservableObject {
    @Published var entries: [Entry] = [] { didSet { persist() } }
    @Published var profile = Profile() { didSet { persist() } }

    let dir: URL
    var attachmentsDir: URL { dir.appending(path: "Attachments") }
    private var file: URL { dir.appending(path: "data.json") }

    private struct Saved: Codable {
        var profile: Profile
        var entries: [Entry]
    }

    init(dir: URL = URL.applicationSupportDirectory.appending(path: "DriveLog")) {
        self.dir = dir
        try? FileManager.default.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
        guard let data = try? Data(contentsOf: file) else { return }
        do {
            let saved = try JSONDecoder.iso.decode(Saved.self, from: data)
            entries = saved.entries
            profile = saved.profile
        } catch {
            // Keep the unreadable file so the next save can't destroy the only copy.
            try? FileManager.default.copyItem(at: file, to: dir.appending(path: "data-\(Int(Date().timeIntervalSince1970)).unreadable.json"))
        }
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(Saved(profile: profile, entries: entries)).write(to: file, options: .atomic)
    }

    var months: [Month] {
        Set(entries.map { Month($0.date) }).union([Month(.now)]).sorted(by: >)
    }

    func entries(in month: Month) -> [Entry] {
        entries.filter { Month($0.date) == month }.sorted { $0.date < $1.date }
    }

    func total(_ entries: [Entry]) -> Double {
        entries.reduce(0) { $0 + $1.total(rate: profile.rate) }
    }

    func url(_ attachment: String) -> URL { attachmentsDir.appending(path: attachment) }

    /// New entry prefilled from the latest one of the same kind, dated in `month`.
    func template(drive: Bool, in month: Month) -> Entry {
        var e = entries.filter { $0.isDrive == drive }.max { $0.date < $1.date }
            ?? Entry(description: drive ? "To office, in km" : "Parking", km: drive ? 0 : nil)
        e.id = UUID()
        e.notes = ""
        e.attachments = []
        e.date = Month(.now) == month ? .now : month.start
        return e
    }

    func copy(of entry: Entry) -> Entry {
        var e = entry
        e.id = UUID()
        e.attachments = []
        return e
    }

    func upsert(_ entry: Entry, adding files: [URL]) throws {
        var entry = entry
        for src in files {
            let name = "\(UUID().uuidString.prefix(8))-\(src.lastPathComponent)"
            let scoped = src.startAccessingSecurityScopedResource()
            defer { if scoped { src.stopAccessingSecurityScopedResource() } }
            try FileManager.default.copyItem(at: src, to: url(name))
            entry.attachments.append(name)
        }
        if let i = entries.firstIndex(where: { $0.id == entry.id }) {
            removeFiles(Set(entries[i].attachments).subtracting(entry.attachments))
            entries[i] = entry
        } else {
            entries.append(entry)
        }
    }

    func delete(_ ids: Set<Entry.ID>) {
        removeFiles(entries.filter { ids.contains($0.id) }.flatMap(\.attachments))
        entries.removeAll { ids.contains($0.id) }
    }

    private func removeFiles<S: Sequence>(_ names: S) where S.Element == String {
        for name in names { try? FileManager.default.removeItem(at: url(name)) }
    }
}

extension JSONDecoder {
    static var iso: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

/// Stored names carry an 8-char id prefix plus a dash.
func displayName(_ attachment: String) -> String { String(attachment.dropFirst(9)) }
