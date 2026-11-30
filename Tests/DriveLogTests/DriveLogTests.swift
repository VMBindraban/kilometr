import AppKit
import PDFKit
import Foundation
import Testing
@testable import DriveLog

@MainActor
@Test func juneReportMatchesSample() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Store(dir: dir)
    let june = { (day: Int) in Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: day))! }

    let receipt = dir.appending(path: "receipt.png")
    let image = NSImage(size: NSSize(width: 40, height: 40), flipped: false) { _ in NSColor.red.setFill(); NSBezierPath.fill(NSRect(x: 0, y: 0, width: 40, height: 40)); return true }
    try NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: receipt)

    for (day, parking) in [(5, 7.0), (10, 12), (11, 7), (19, 7), (26, 7)] {
        try store.upsert(Entry(date: june(day), description: "To office, in km", km: 174.6), adding: [])
        try store.upsert(Entry(date: june(day), description: "Parking", amount: parking), adding: day == 10 ? [receipt] : [])
    }
    try store.upsert(Entry(date: Calendar.current.date(from: DateComponents(year: 2026, month: 7, day: 1))!, amount: 99), adding: [])

    let month = Month(june(1))
    #expect(store.entries(in: month).count == 10)
    #expect(euro(store.total(store.entries(in: month))) == "€240.80") // rows round to €40.16 each
    #expect(store.months.contains(month))

    // Reload from disk: data and attachment survive.
    let reloaded = Store(dir: dir)
    #expect(reloaded.entries.count == 11)
    let withReceipt = try #require(reloaded.entries.first { !$0.attachments.isEmpty })
    #expect(FileManager.default.fileExists(atPath: reloaded.url(withReceipt.attachments[0]).path))

    let pdf = try Report.pdf(month: month, store: reloaded)
    #expect(pdf.pageCount == 2) // report page + receipt page
    #expect(pdf.page(at: 0)?.string?.contains("€240.80") == true)
    let receiptPage = try #require(pdf.page(at: 1))
    #expect(receiptPage.string?.contains("Receipt 1") == true)
    let pageRef = try #require(receiptPage.pageRef)
    let box = pageRef.getBoxRect(.mediaBox)
    var pixel = [UInt8](repeating: 0, count: 4)
    try pixel.withUnsafeMutableBytes { buffer in
        let ctx = try #require(CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                         bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.translateBy(x: -box.midX, y: -box.midY)
        ctx.drawPDFPage(pageRef)
    }
    #expect(pixel[0] > 200 && pixel[1] < 50 && pixel[3] == 255)
    try #require(pdf.write(to: FileManager.default.temporaryDirectory.appending(path: "drive-log-sample.pdf")))

    try reloaded.delete([withReceipt.id])
    #expect(!FileManager.default.fileExists(atPath: reloaded.url(withReceipt.attachments[0]).path))
}

@MainActor
@Test func migratesRatesAndKeepsSubmittedTotals() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let legacy = """
    {"profile":{"name":"Driver","rate":0.31},"entries":[{
      "id":"AE3F584F-E128-421D-A066-8DD75C85A040","date":"2026-06-02T12:00:00Z",
      "category":"Car","description":"Office","km":100,"amount":0,"notes":"","attachments":[]
    }]}
    """
    try Data(legacy.utf8).write(to: dir.appending(path: "data.json"))
    let store = Store(dir: dir)
    let drive = try #require(store.entries.first)
    let month = Month(drive.date)
    #expect(drive.rate == 0.31)
    #expect(store.status(for: month) == .draft)
    try store.setStatus(.submitted, for: month)
    store.profile.rate = 0.42
    var edited = drive
    edited.notes = "Round trip"
    try store.upsert(edited, adding: [])
    let reloaded = Store(dir: dir)
    #expect(reloaded.entries.first?.total == 31)
    #expect(reloaded.template(.drive, in: month).rate == 0.42)
    #expect(reloaded.copy(of: drive).rate == 0.42)
    #expect(reloaded.status(for: month) == .submitted)
    let report = try Report.pdf(month: month, store: reloaded)
    #expect(report.string?.contains("€31.00") == true)
    #expect(report.string?.contains("0.31") == true)
    try reloaded.setStatus(.paid, for: month)
    #expect(Store(dir: dir).status(for: month) == .paid)
}

@MainActor
@Test func officeDaysSaveTogetherAndUndoRestoresReceipts() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Store(dir: dir)
    let first = Month(.now).start
    let second = Calendar.current.date(byAdding: .day, value: 1, to: first)!
    let source = dir.appending(path: "parking.pdf")
    let contents = Data("parking receipt".utf8)
    try contents.write(to: source)
    let trip = OfficeTrip(description: "Office return", km: 80, parking: 6)
    let missing = dir.appending(path: "missing.pdf")
    let firstDay = OfficeDay(date: first, cost: 8, receipts: [source])
    #expect(throws: (any Error).self) {
        try store.logOfficeDays([firstDay, OfficeDay(date: second, receipts: [missing])], trip: trip)
    }
    #expect(store.entries.isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: store.attachmentsDir.path).isEmpty)
    try store.logOfficeDays([firstDay, OfficeDay(date: second)], trip: trip)
    let original = store.entries
    #expect(original.map(\.total) == [18.4, 8, 18.4, 6])
    #expect(Store(dir: dir).officeTrip.km == 80)
    let attachment = try #require(original[1].attachments.first)
    let manager = UndoManager()
    manager.groupsByEvent = false
    manager.beginUndoGrouping()
    try store.delete([original[1].id, original[3].id], undoManager: manager)
    manager.endUndoGrouping()
    #expect(!FileManager.default.fileExists(atPath: store.url(attachment).path))
    manager.undo()
    #expect(Store(dir: dir).entries == original)
    #expect(try Data(contentsOf: store.url(attachment)) == contents)
    manager.redo()
    #expect(store.entries == [original[0], original[2]])
    manager.undo()
    #expect(Store(dir: dir).entries == original)
}

@MainActor
@Test func numbersAllReceiptPagesAndRejectsUnreadableReceipts() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Store(dir: dir)
    let first = dir.appending(path: "invoice.pdf")
    let second = dir.appending(path: "parking.pdf")
    let source = PDFDocument()
    for _ in 0..<2 { source.insert(PDFPage(), at: source.pageCount) }
    try #require(source.write(to: first))
    try #require(source.write(to: second))
    try store.upsert(Entry(description: "Parking", amount: 9), adding: [first, second])
    let month = Month(.now)
    let report = try Report.pdf(month: month, store: store)
    #expect(report.pageCount == 5)
    #expect(report.page(at: 0)?.string?.contains("Receipts 1–2") == true)
    for i in 1...4 {
        #expect(report.page(at: i)?.string?.contains("Receipt \(i <= 2 ? 1 : 2)") == true)
    }
    let stored = try #require(store.entries.first?.attachments.last)
    try FileManager.default.removeItem(at: store.url(stored))
    #expect(throws: Report.UnreadableReceipt.self) { try Report.pdf(month: month, store: store) }
}

@MainActor
@Test func comparesGitHubReleaseVersionsNumerically() throws {
    #expect(try UpdateChecker.isNewer("v1.10", than: "1.9.9"))
    #expect(try UpdateChecker.isNewer("1.1.1", than: "1.1"))
    #expect(try !UpdateChecker.isNewer("v1.1.0", than: "1.1"))
    #expect(try !UpdateChecker.isNewer("v1.0", than: "1.1"))
    for invalid in ["v", "", "v1..2", "v1.2-beta", "1/2"] {
        #expect(throws: (any Error).self) { try UpdateChecker.isNewer(invalid, than: "1.1") }
    }
}

@MainActor
@Test func monthlyRatesAndClaimWarningsUseDestinationMonth() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Store(dir: dir)
    let june = Month(Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 1))!)
    let july = Month(Calendar.current.date(byAdding: .month, value: 1, to: june.start)!)
    let august = Month(Calendar.current.date(byAdding: .month, value: 2, to: june.start)!)
    var drive = Entry(date: june.start, km: 100)
    try store.upsert(drive, adding: [])
    try store.upsert(Entry(date: june.start, amount: 7), adding: [])
    #expect(store.rate(for: june) == store.profile.rate)
    #expect(store.monthsToConfirm(for: [june.start]).isEmpty)
    try store.setMonthlyRate(0.42, for: june)
    #expect(store.entries.map(\.total) == [42, 7])
    #expect(Store(dir: dir).monthlyRate(for: june) == 0.42)
    #expect(store.template(.drive, in: june).rate == 0.42)
    try store.setStatus(.submitted, for: june)
    try store.setStatus(.paid, for: july)
    #expect(store.monthsToConfirm(for: [august.start, july.start, june.start, july.start]) == [june, july])
    #expect(store.monthsToConfirm(for: [june.start], confirmed: [june: .submitted]).isEmpty)
    #expect(store.monthsToConfirm(for: [june.start, july.start], confirmed: [june: .submitted]) == [july])
    #expect(store.monthsToConfirm(for: [july.start], confirmed: [july: .submitted]) == [july])
    #expect(store.monthsToConfirm(for: [june.start], editing: drive.id).isEmpty)
    #expect(store.monthsToConfirm(for: [june.start], editing: store.copy(of: drive).id) == [june])
    #expect(store.monthsToConfirm(for: [july.start], editing: drive.id) == [july])
    store.profile.rate = 0.35
    try store.logOfficeDays([OfficeDay(date: june.start), OfficeDay(date: july.start)],
                            trip: OfficeTrip(km: 100))
    #expect(store.entries.map(\.total) == [42, 7, 42, 35])
    drive.date = july.start
    try store.upsert(drive, adding: [])
    #expect(store.entries.first?.rate == 0.35)
    try store.setMonthlyRate(nil, for: june)
    #expect(store.entries.map(\.total) == [35, 7, 35, 35])
    store.profile.rate = 0.5
    #expect(store.rate(for: june) == 0.5)
    #expect(store.entries[2].total == 35)
    #expect(throws: (any Error).self) { try store.setMonthlyRate(-1, for: june) }
}

@MainActor
@Test func monthsAreAddedOnDemandAndCanBeDeletedAndRestored() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Store(dir: dir)
    let current = Month(.now)
    let next = Month(try #require(Calendar.current.date(byAdding: .month, value: 1, to: current.start)))
    #expect(store.months == [current])
    try store.addMonth(next)
    try store.addMonth(next)
    #expect(Store(dir: dir).months == [next, current])
    #expect(store.months == [next, current])
    var expense = store.template(.expense, in: next)
    #expect(expense.date == next.start)
    expense.amount = 15
    let receipt = dir.appending(path: "example.txt")
    let bytes = Data("Receipt".utf8)
    try bytes.write(to: receipt)
    try store.upsert(expense, adding: [receipt])
    try store.setMonthlyRate(0.42, for: next)
    try store.setStatus(.submitted, for: next)
    let original = store.entries(in: next)
    let file = store.url(try #require(original.first?.attachments.first))
    let manager = UndoManager()
    manager.groupsByEvent = false
    manager.beginUndoGrouping()
    try store.deleteMonth(next, undoManager: manager)
    manager.endUndoGrouping()
    let reloaded = Store(dir: dir)
    #expect(reloaded.months == [current])
    #expect(reloaded.entries(in: next).isEmpty)
    #expect(reloaded.monthlyRate(for: next) == nil)
    #expect(reloaded.status(for: next) == .draft)
    #expect(!FileManager.default.fileExists(atPath: file.path))
    manager.undo()
    #expect(store.months == [next, current])
    #expect(store.entries(in: next) == original)
    #expect(store.monthlyRate(for: next) == 0.42)
    #expect(store.status(for: next) == .submitted)
    #expect(try Data(contentsOf: file) == bytes)
    manager.redo()
    #expect(store.months == [current])
    try store.deleteMonth(current, undoManager: nil)
    #expect(Store(dir: dir).months.isEmpty)
    try store.addMonth(current)
    #expect(Store(dir: dir).months == [current])
}

@MainActor
@Test func reportPaginatesLongNotesAndKeepsSummaryOnFirstPage() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Store(dir: dir)
    let month = Month(.now)
    try store.upsert(Entry(date: month.start, description: "Office", km: 100), adding: [])
    let note = (1...90).map { "Waypoint-\($0)-end" }.joined(separator: "\n")
    try store.upsert(Entry(date: month.start, description: "Parking", amount: 7, notes: note), adding: [])
    let pdf = try Report.pdf(month: month, store: store)
    #expect(pdf.pageCount > 1)
    let first = try #require(pdf.page(at: 0)?.string)
    for text in ["Claim total", "€30.00", "100.0 km", "€23.00", "€7.00"] {
        #expect(first.contains(text))
    }
    let report = try #require(pdf.string)
    for i in 1...90 { #expect(report.contains("Waypoint-\(i)-end")) }
    for index in 0..<pdf.pageCount {
        let page = try #require(pdf.page(at: index))
        #expect(page.bounds(for: .mediaBox).size == CGSize(width: 842, height: 595))
        #expect(page.string?.contains("Report page \(index + 1) of \(pdf.pageCount)") == true)
    }
}

@MainActor
@Test func trainFaresSurviveReloadAndStaySeparateFromCarMileage() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Store(dir: dir)
    let month = Month(.now)
    var ticket = store.template(.train, in: month)
    ticket.description = "Amsterdam to Utrecht"
    ticket.amount = 19.50
    let file = dir.appending(path: "ticket.pdf")
    let receipt = PDFDocument()
    receipt.insert(PDFPage(), at: 0)
    try #require(receipt.write(to: file))
    try store.upsert(ticket, adding: [file])
    try store.upsert(Entry(date: month.start, km: 100), adding: [])
    try store.upsert(Entry(date: month.start, amount: 4), adding: [])
    try store.setMonthlyRate(0.40, for: month)
    let secondDay = Calendar.current.date(byAdding: .day, value: 1, to: month.start)!
    let commute = OfficeTrip(description: "Office by train", trainFare: 12)
    try store.logOfficeDays([OfficeDay(date: month.start), OfficeDay(date: secondDay, cost: 8.50, receipts: [file])], trip: commute)

    let reloaded = Store(dir: dir)
    let trains = reloaded.entries.filter { $0.kind == .train }
    #expect(trains.map(\.total) == [19.50, 12, 8.50])
    #expect(trains.allSatisfy { $0.km == nil && $0.rate == nil && $0.category == "Train" })
    #expect(reloaded.officeTrip.trainFare == 12)
    #expect(reloaded.entries.count == 5)
    #expect(reloaded.total(reloaded.entries) == 84)
    #expect(reloaded.template(.expense, in: month).kind == .expense)
    #expect(reloaded.template(.train, in: month).attachments.isEmpty)
    let duplicate = reloaded.copy(of: trains[0])
    #expect(duplicate.kind == .train && duplicate.amount == 19.50 && duplicate.attachments.isEmpty)
    let report = try Report.pdf(month: month, store: reloaded)
    #expect(report.pageCount == 3)
    let summary = try #require(report.page(at: 0)?.string)
    for label in ["Train fares", "Amsterdam to Utrecht", "€84.00", "€4.00", "100.0 km"] {
        #expect(summary.contains(label))
    }
    ticket.amount = -1
    #expect(throws: (any Error).self) { try reloaded.upsert(ticket, adding: []) }
    #expect(throws: (any Error).self) {
        try reloaded.logOfficeDays([OfficeDay(date: month.start, cost: -3)], trip: commute)
    }
    #expect(reloaded.entries.count == 5)
}
