import AppKit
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

    let pdf = Report.pdf(month: month, store: reloaded)
    #expect(pdf.pageCount == 2) // report page + receipt page
    #expect(pdf.page(at: 0)?.string?.contains("€240.80") == true)
    try #require(pdf.write(to: FileManager.default.temporaryDirectory.appending(path: "drive-log-sample.pdf")))

    reloaded.delete([withReceipt.id])
    #expect(!FileManager.default.fileExists(atPath: reloaded.url(withReceipt.attachments[0]).path))
}
