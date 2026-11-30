import AppKit
import CoreText
import PDFKit
private let pageSize = CGSize(width: 842, height: 595) // A4 landscape

@MainActor
enum Report {
    struct UnreadableReceipt: LocalizedError {
        let name: String
        let entry: Entry
        var errorDescription: String? {
            "Couldn’t include “\(displayName(name))” for “\(entry.description)” on \(dayFormat.string(from: entry.date)). Reattach or remove it, then export again."
        }
    }

    static func pdf(month: Month, store: Store) throws -> PDFDocument {
        let entries = store.entries(in: month)
        var nextReceipt = 1
        var labels: [Entry.ID: String] = [:]
        for entry in entries where !entry.attachments.isEmpty {
            let last = nextReceipt + entry.attachments.count - 1
            labels[entry.id] = last == nextReceipt ? "Receipt \(last)" : "Receipts \(nextReceipt)–\(last)"
            nextReceipt = last + 1
        }
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: data), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { throw CocoaError(.fileWriteUnknown) }

        let table = ReportTable(ctx: ctx)
        table.draw(entries: entries, month: month, name: store.profile.name, total: store.total(entries),
                   labels: labels, receipts: nextReceipt - 1)
        var number = 0
        for entry in entries {
            for name in entry.attachments {
                number += 1
                let url = store.url(name)
                let failure = UnreadableReceipt(name: name, entry: entry)
                if url.pathExtension.lowercased() == "pdf" {
                    guard let pdf = PDFDocument(url: url), !pdf.isLocked, pdf.pageCount > 0 else { throw failure }
                    for i in 0..<pdf.pageCount {
                        guard let page = pdf.page(at: i) else { throw failure }
                        let bounds = page.bounds(for: .cropBox)
                        let sideways = page.rotation % 180 != 0
                        let size = sideways ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
                        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { throw failure }
                        append(number: number, size: size, to: ctx) {
                            page.draw(with: .cropBox, to: ctx)
                        }
                    }
                } else {
                    guard let image = NSImage(contentsOf: url),
                          let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw failure }
                    let size = CGSize(width: 595, height: 842)
                    let scale = min(size.width / CGFloat(bitmap.width), size.height / CGFloat(bitmap.height))
                    let width = CGFloat(bitmap.width) * scale, height = CGFloat(bitmap.height) * scale
                    append(number: number, size: size, to: ctx) {
                        ctx.draw(bitmap, in: CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2,
                                                    width: width, height: height))
                    }
                }
            }
        }
        ctx.closePDF()
        guard let document = PDFDocument(data: data as Data) else { throw CocoaError(.fileWriteUnknown) }
        return document
    }

    private static func append(number: Int, size: CGSize, to ctx: CGContext, draw: () -> Void) {
        // Reserve a strip above the original receipt so the number never covers its contents.
        var box = CGRect(x: 0, y: 0, width: max(120, size.width), height: size.height + 28)
        let mediaBox = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
        ctx.beginPDFPage([kCGPDFContextMediaBox: mediaBox] as CFDictionary)
        ctx.saveGState()
        draw()
        ctx.restoreGState()
        let label = NSAttributedString(string: "Receipt \(number)", attributes: [.font: NSFont.boldSystemFont(ofSize: 12)])
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: 8, y: size.height + 8)
        CTLineDraw(CTLineCreateWithAttributedString(label), ctx)
        ctx.endPDFPage()
    }
}

private struct ReportTable {
    let ctx: CGContext

    private let margin: CGFloat = 42
    private let lineHeight: CGFloat = 14
    private let ink = NSColor(srgbRed: 0.15, green: 0.12, blue: 0.18, alpha: 1)
    private let muted = NSColor(white: 0.33, alpha: 1)
    private let accent = NSColor(srgbRed: 0.60, green: 0.11, blue: 0.37, alpha: 1)
    private let tint = NSColor(srgbRed: 0.96, green: 0.94, blue: 0.96, alpha: 1)
    private let rule = NSColor(white: 0.86, alpha: 1)
    private let columns: [(title: String, width: CGFloat, trailing: Bool)] = [
        ("Date", 75, false), ("Category", 76, false), ("Description", 142, false),
        ("Km", 52, true), ("€/km", 51, true), ("Notes", 180, false),
        ("Receipts", 96, false), ("Amount", 86, true),
    ]

    // Heights and baselines are measured from the top of the printed page.
    private func fill(x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat, color: NSColor) {
        ctx.setFillColor(color.cgColor)
        ctx.fill(CGRect(x: x, y: pageSize.height - top - height, width: width, height: height))
    }

    private func draw(_ line: CTLine, x: CGFloat, baseline: CGFloat, trailing: Bool = false) {
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: trailing ? x - width : x, y: pageSize.height - baseline)
        CTLineDraw(line, ctx)
    }

    private func text(_ string: String, x: CGFloat, baseline: CGFloat, size: CGFloat,
                      weight: NSFont.Weight = .regular, color: NSColor, trailing: Bool = false) {
        let attributed = NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color,
        ])
        draw(CTLineCreateWithAttributedString(attributed), x: x, baseline: baseline, trailing: trailing)
    }

    private func lines(_ string: String, width: CGFloat, numeric: Bool) -> [CTLine] {
        let font = numeric ? NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular) : NSFont.systemFont(ofSize: 10)
        return string.components(separatedBy: "\n").flatMap { paragraph -> [CTLine] in
            let attributed = NSAttributedString(string: paragraph, attributes: [.font: font, .foregroundColor: ink])
            let setter = CTTypesetterCreateWithAttributedString(attributed)
            var result: [CTLine] = []
            var offset = 0
            repeat {
                var count = CTTypesetterSuggestLineBreak(setter, offset, Double(width))
                if count == 0, offset < attributed.length {
                    count = (paragraph as NSString).rangeOfComposedCharacterSequence(at: offset).length
                }
                result.append(CTTypesetterCreateLine(setter, CFRange(location: offset, length: count)))
                offset += count
            } while offset < attributed.length
            return result
        }
    }

    private struct RowSlice {
        let cells: [[CTLine]]
        let range: Range<Int>
    }

    func draw(entries: [Entry], month: Month, name: String, total: Double, labels: [UUID: String], receipts: Int) {
        let firstTableTop: CGFloat = 174
        let laterTableTop: CGFloat = 90
        let tableBottom = pageSize.height - 54
        let headingHeight: CGFloat = 24
        let rowPadding: CGFloat = 10
        var pages: [[RowSlice]] = [[]]
        var available = tableBottom - firstTableTop - headingHeight
        let fullPage = tableBottom - laterTableTop - headingHeight

        for entry in entries {
            let values = [dayFormat.string(from: entry.date), entry.category, entry.description,
                          entry.km.map { String(format: "%.2f", $0) } ?? "", entry.rate.map { String($0) } ?? "",
                          entry.notes, labels[entry.id] ?? "", euro(entry.total)]
            let cells = zip(values, columns).map { lines($0.0, width: $0.1.width - 12, numeric: $0.1.trailing) }
            let count = cells.map(\.count).max() ?? 1
            var start = 0
            while start < count {
                let height = CGFloat(count - start) * lineHeight + rowPadding
                // Keep ordinary entries together. Only exceptionally tall entries flow across pages.
                if available < lineHeight + rowPadding || (height > available && height <= fullPage && !pages[pages.count - 1].isEmpty) {
                    pages.append([])
                    available = fullPage
                }
                let end = min(count, start + Int((available - rowPadding) / lineHeight))
                pages[pages.count - 1].append(RowSlice(cells: cells, range: start..<end))
                available -= CGFloat(end - start) * lineHeight + rowPadding
                start = end
            }
        }

        let km = entries.compactMap(\.km).reduce(0, +)
        let mileage = entries.filter(\.isDrive).reduce(0) { $0 + $1.total }
        let trains = entries.filter { $0.kind == .train }
        let expenses = entries.filter { $0.kind == .expense }.reduce(0) { $0 + $1.total }
        let right = pageSize.width - margin
        for (i, page) in pages.enumerated() {
            ctx.beginPDFPage(nil)
            fill(x: margin, top: 28, width: 3, height: 13, color: accent)
            text("Kilometr", x: margin + 10, baseline: 39, size: 12, weight: .bold, color: ink)
            text("Travel expense report", x: right, baseline: 39, size: 11, color: muted, trailing: true)
            fill(x: margin, top: 49, width: right - margin, height: 0.7, color: rule)
            if i == 0 {
                text(month.title, x: margin, baseline: 90, size: 30, weight: .semibold, color: ink)
                text(name, x: margin, baseline: 111, size: 12, color: muted)
                text("Claim total", x: right, baseline: 72, size: 11, color: muted, trailing: true)
                text(euro(total), x: right, baseline: 102, size: 27, weight: .semibold, color: accent, trailing: true)
                var summary = [("Driving distance", String(format: "%.1f km", km)), ("Mileage reimbursement", euro(mileage))]
                if !trains.isEmpty { summary.append(("Train fares", euro(trains.reduce(0) { $0 + $1.total }))) }
                summary.append(("Other expenses", euro(expenses)))
                for (index, metric) in summary.enumerated() {
                    let x = margin + CGFloat(index) * (right - margin) / CGFloat(summary.count)
                    text(metric.0, x: x, baseline: 139, size: 10, color: muted)
                    text(metric.1, x: x, baseline: 157, size: 15, weight: .medium, color: ink)
                }
            } else {
                text(month.title, x: margin, baseline: 74, size: 19, weight: .semibold, color: ink)
            }

            var top = i == 0 ? firstTableTop : laterTableTop
            fill(x: margin, top: top, width: right - margin, height: headingHeight, color: tint)
            var x = margin
            for column in columns {
                text(column.title, x: column.trailing ? x + column.width - 6 : x + 6,
                     baseline: top + 16, size: 10, weight: .semibold, color: ink, trailing: column.trailing)
                x += column.width
            }
            top += headingHeight
            for row in page {
                x = margin
                for (cell, column) in zip(row.cells, columns) {
                    for index in row.range where index < cell.count {
                        draw(cell[index], x: column.trailing ? x + column.width - 6 : x + 6,
                             baseline: top + 15 + CGFloat(index - row.range.lowerBound) * lineHeight,
                             trailing: column.trailing)
                    }
                    x += column.width
                }
                top += CGFloat(row.range.count) * lineHeight + rowPadding
                fill(x: margin, top: top, width: right - margin, height: 0.45, color: rule)
            }
            let footer = pageSize.height - 24
            let entryCount = entries.count == 1 ? "1 entry" : "\(entries.count) entries"
            let receiptCount = receipts == 1 ? "1 receipt" : "\(receipts) receipts"
            text("\(entryCount)  ·  \(receiptCount)", x: margin, baseline: footer, size: 9, color: muted)
            text("Report page \(i + 1) of \(pages.count)", x: right, baseline: footer, size: 9, color: muted, trailing: true)
            ctx.endPDFPage()
        }
    }
}
