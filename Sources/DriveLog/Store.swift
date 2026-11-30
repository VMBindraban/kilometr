import Foundation

enum EntryKind: String, Codable, CaseIterable {
    case drive = "Drive", train = "Train", expense = "Expense"

    var defaultCategory: String { self == .drive ? "Car" : rawValue }
}

struct Entry: Identifiable, Codable, Hashable {
    var id = UUID()
    var date = Date()
    var category = "Car"
    var description = ""
    /// Set for drives; the amount is then km × rate.
    var km: Double?
    var rate: Double?
    var amount: Double = 0
    var notes = ""
    var attachments: [String] = []

    var storedKind: EntryKind?
    var kind: EntryKind { storedKind ?? (km == nil ? .expense : .drive) }
    var isDrive: Bool { kind == .drive }

    var total: Double {
        guard isDrive, let km else { return amount }
        return (km * (rate ?? 0) * 100).rounded() / 100
    }
}

struct Profile: Codable {
    var name = NSFullUserName()
    var rate = 0.23
}

struct Month: Hashable, Comparable, Identifiable, Codable {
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

enum ClaimStatus: String, Codable, CaseIterable {
    case draft = "Draft", submitted = "Submitted", paid = "Paid"
}

struct OfficeTrip: Codable {
    var description = "To office"
    var km = 0.0
    var parking = 0.0
    var trainFare: Double?

    var defaultCost: Double { trainFare ?? parking }
    var hasValidCosts: Bool {
        defaultCost.isFinite && defaultCost >= 0 && (trainFare != nil || (km.isFinite && km > 0))
    }
}

struct OfficeDay: Identifiable {
    let date: Date
    var cost: Double?
    var receipts: [URL] = []
    var id: Date { date }
}

@MainActor
final class Store: ObservableObject {
    private struct Saved: Codable {
        var profile = Profile()
        var entries: [Entry] = []
        var addedMonths: Set<Month>?
        var hiddenCurrentMonth: Month?
        var statuses: [Month: ClaimStatus]?
        var monthlyRates: [Month: Double]?
        var officeTrip: OfficeTrip?
    }

    @Published private var saved = Saved()
    @Published var error: String?
    var entries: [Entry] { saved.entries }
    var officeTrip: OfficeTrip { saved.officeTrip ?? OfficeTrip() }
    var profile: Profile {
        get { saved.profile }
        set {
            var next = saved
            guard newValue.rate.isFinite, newValue.rate >= 0 else {
                error = "Enter a non-negative rate per kilometre."
                return
            }
            next.profile = newValue
            do { try persist(next) } catch { self.error = error.localizedDescription }
        }
    }

    let dir: URL
    var attachmentsDir: URL { dir.appending(path: "Attachments") }
    private var file: URL { dir.appending(path: "data.json") }

    init(dir: URL = URL.applicationSupportDirectory.appending(path: "DriveLog")) {
        self.dir = dir
        do {
            try FileManager.default.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            let data = try Data(contentsOf: file)
            var loaded: Saved
            do {
                loaded = try JSONDecoder.iso.decode(Saved.self, from: data)
            } catch {
                try data.write(to: dir.appending(path: "data-\(UUID()).unreadable.json"))
                throw error
            }
            let legacy = loaded.entries.indices.filter { loaded.entries[$0].isDrive && loaded.entries[$0].rate == nil }
            for i in legacy { loaded.entries[i].rate = loaded.profile.rate }
            saved = loaded
            if !legacy.isEmpty { try persist(loaded) }
        } catch { self.error = error.localizedDescription }
    }

    private func persist(_ next: Saved) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(next).write(to: file, options: .atomic)
        saved = next
    }

    func status(for month: Month) -> ClaimStatus { saved.statuses?[month] ?? .draft }

    func monthsToConfirm(for dates: [Date], editing id: UUID? = nil, confirmed: [Month: ClaimStatus] = [:]) -> [Month] {
        let original = id.flatMap { id in entries.first { $0.id == id } }.map { Month($0.date) }
        return Set(dates.map(Month.init)).filter { month in
            let status = status(for: month)
            return month != original && status != .draft && status != confirmed[month]
        }.sorted()
    }

    func monthlyRate(for month: Month) -> Double? { saved.monthlyRates?[month] }

    func rate(for month: Month, editing id: UUID? = nil) -> Double {
        if let rate = monthlyRate(for: month) { return rate }
        if let id, let entry = entries.first(where: { $0.id == id }), Month(entry.date) == month,
           let rate = entry.rate { return rate }
        return profile.rate
    }

    func setMonthlyRate(_ rate: Double?, for month: Month) throws {
        if let rate, !rate.isFinite || rate < 0 { throw CocoaError(.validationNumberTooSmall) }
        guard rate != monthlyRate(for: month) else { return }
        var next = saved
        var rates = next.monthlyRates ?? [:]
        rates[month] = rate
        next.monthlyRates = rates
        for i in next.entries.indices where next.entries[i].isDrive && Month(next.entries[i].date) == month {
            next.entries[i].rate = rate ?? profile.rate
        }
        try persist(next)
    }

    func setStatus(_ status: ClaimStatus, for month: Month) throws {
        var next = saved
        var statuses = next.statuses ?? [:]
        statuses[month] = status == .draft ? nil : status
        next.statuses = statuses
        try persist(next)
    }

    var months: [Month] {
        let current = Month(.now)
        var visible = saved.addedMonths ?? []
        if saved.hiddenCurrentMonth != current { visible.insert(current) }
        visible.formUnion(entries.map { Month($0.date) })
        if let statuses = saved.statuses { visible.formUnion(statuses.keys) }
        if let rates = saved.monthlyRates { visible.formUnion(rates.keys) }
        return visible.sorted(by: >)
    }

    func addMonth(_ month: Month) throws {
        var next = saved
        var added = next.addedMonths ?? []
        added.insert(month)
        next.addedMonths = added
        if next.hiddenCurrentMonth == month { next.hiddenCurrentMonth = nil }
        try persist(next)
    }

    func deleteMonth(_ month: Month, undoManager: UndoManager?) throws {
        try delete(Set(entries(in: month).map(\.id)), month: month, undoManager: undoManager)
    }

    func entries(in month: Month) -> [Entry] {
        entries.filter { Month($0.date) == month }.sorted { $0.date < $1.date }
    }

    func total(_ entries: [Entry]) -> Double {
        entries.reduce(0) { $0 + $1.total }
    }

    func url(_ attachment: String) -> URL { attachmentsDir.appending(path: attachment) }

    /// New entry prefilled from the latest one of the same kind, dated in `month`.
    func template(_ kind: EntryKind, in month: Month) -> Entry {
        let latest = entries.filter { $0.kind == kind }.max { $0.date < $1.date }
            ?? Entry(category: kind.defaultCategory, description: kind == .drive ? "To office, in km" : (kind == .expense ? "Parking" : ""),
                     km: kind == .drive ? 0 : nil, storedKind: kind)
        var e = copy(of: latest)
        e.notes = ""
        e.date = Month(.now) == month ? .now : month.start
        e.rate = kind == .drive ? rate(for: month) : nil
        return e
    }

    func copy(of entry: Entry) -> Entry {
        var e = entry
        e.id = UUID()
        e.rate = e.isDrive ? rate(for: Month(e.date)) : nil
        e.attachments = []
        return e
    }

    func upsert(_ entry: Entry, adding files: [URL]) throws {
        var entry = entry
        if entry.kind == .train, !entry.amount.isFinite || entry.amount < 0 { throw CocoaError(.validationNumberTooSmall) }
        if !entry.isDrive { entry.km = nil }
        entry.rate = entry.isDrive ? rate(for: Month(entry.date), editing: entry.id) : nil
        var next = saved
        var copied: [String] = []
        do {
            try copyReceipts(files, to: &entry, copied: &copied)
            var removed: Set<String> = []
            if let i = entries.firstIndex(where: { $0.id == entry.id }) {
                removed = Set(entries[i].attachments).subtracting(entry.attachments)
                next.entries[i] = entry
            } else {
                next.entries.append(entry)
            }
            try persist(next)
            removeFiles(removed)
        } catch {
            removeFiles(copied)
            throw error
        }
    }

    private func copyReceipts(_ files: [URL], to entry: inout Entry, copied: inout [String]) throws {
        for src in files {
            let name = "\(UUID().uuidString.prefix(8))-\(src.lastPathComponent)"
            let scoped = src.startAccessingSecurityScopedResource()
            defer { if scoped { src.stopAccessingSecurityScopedResource() } }
            try FileManager.default.copyItem(at: src, to: url(name))
            copied.append(name)
            entry.attachments.append(name)
        }
    }

    func logOfficeDays(_ days: [OfficeDay], trip: OfficeTrip) throws {
        guard !days.isEmpty, trip.hasValidCosts,
              !trip.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              Set(days.map { Calendar.current.startOfDay(for: $0.date) }).count == days.count else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        var next = saved
        next.officeTrip = trip
        var copied: [String] = []
        do {
            for day in days.sorted(by: { $0.date < $1.date }) {
                let cost = day.cost ?? trip.defaultCost
                guard cost.isFinite, cost >= 0 else { throw CocoaError(.validationNumberTooSmall) }
                if trip.trainFare != nil {
                    var train = Entry(date: day.date, category: "Train", description: trip.description, amount: cost, storedKind: .train)
                    try copyReceipts(day.receipts, to: &train, copied: &copied)
                    next.entries.append(train)
                    continue
                }
                next.entries.append(Entry(date: day.date, description: trip.description, km: trip.km, rate: rate(for: Month(day.date))))
                if cost > 0 || !day.receipts.isEmpty {
                    var expense = Entry(date: day.date, description: "Parking", amount: cost)
                    try copyReceipts(day.receipts, to: &expense, copied: &copied)
                    next.entries.append(expense)
                }
            }
            try persist(next)
        } catch {
            removeFiles(copied)
            throw error
        }
    }

    func delete(_ ids: Set<Entry.ID>, undoManager: UndoManager? = nil) throws {
        try delete(ids, month: nil, undoManager: undoManager)
    }

    private func delete(_ ids: Set<Entry.ID>, month: Month?, undoManager: UndoManager?) throws {
        let removed = entries.enumerated().filter { ids.contains($0.element.id) }
        guard !removed.isEmpty || month != nil else { return }
        let wasAdded = month.map { saved.addedMonths?.contains($0) == true } ?? false
        let status = month.flatMap { saved.statuses?[$0] }
        let rate = month.flatMap { saved.monthlyRates?[$0] }
        let hiddenMonth = saved.hiddenCurrentMonth
        var next = saved
        if let month {
            next.addedMonths?.remove(month)
            next.statuses?[month] = nil
            next.monthlyRates?[month] = nil
            if month == Month(.now) { next.hiddenCurrentMonth = month }
        }
        next.entries.removeAll { ids.contains($0.id) }
        let names = Set(removed.flatMap { $0.element.attachments }).subtracting(next.entries.flatMap(\.attachments))
        var receipts: [String: Data] = [:]
        if undoManager != nil {
            for name in names where FileManager.default.fileExists(atPath: url(name).path) {
                receipts[name] = try Data(contentsOf: url(name), options: .mappedIfSafe)
            }
        }
        try persist(next)
        removeFiles(names)
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] store in
            do {
                var restored = store.saved
                if let month {
                    if wasAdded { restored.addedMonths = (restored.addedMonths ?? []).union([month]) }
                    if let status { restored.statuses?[month] = status }
                    if let rate { restored.monthlyRates?[month] = rate }
                    if restored.hiddenCurrentMonth == month { restored.hiddenCurrentMonth = hiddenMonth }
                }
                for (i, entry) in removed {
                    var entry = entry
                    if entry.isDrive, let rate = restored.monthlyRates?[Month(entry.date)] { entry.rate = rate }
                    restored.entries.insert(entry, at: min(i, restored.entries.count))
                }
                for (name, data) in receipts { try data.write(to: store.url(name), options: .atomic) }
                try store.persist(restored)
                undoManager?.registerUndo(withTarget: store) { [weak undoManager] store in
                    do { try store.delete(ids, month: month, undoManager: undoManager) }
                    catch { store.error = error.localizedDescription }
                }
            } catch { store.error = error.localizedDescription }
        }
        let action = removed.count == 1 ? "Delete Entry" : "Delete Entries"
        undoManager?.setActionName(month == nil ? action : "Delete Month")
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
