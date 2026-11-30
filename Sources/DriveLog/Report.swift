import AppKit
import PDFKit
import SwiftUI

private let pink = Color(red: 0.86, green: 0.09, blue: 0.47)
private let navy = Color(red: 0.17, green: 0.22, blue: 0.55)
private let gray = Color(white: 0.38)
private let pageSize = CGSize(width: 842, height: 595) // A4 landscape
private let rowsPerPage = 15

@MainActor
enum Report {
    /// Report table pages, then every attachment in entry order (PDF pages as-is, images fitted to A4).
    static func pdf(month: Month, store: Store) -> PDFDocument {
        let entries = store.entries(in: month)
        let pages = stride(from: 0, to: max(entries.count, 1), by: rowsPerPage).map {
            Array(entries[$0..<min($0 + rowsPerPage, entries.count)])
        }

        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: pageSize)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        for (i, rows) in pages.enumerated() {
            let page = ReportPage(
                title: "Travel expenses \(month.title)",
                profile: store.profile,
                rows: rows,
                total: i == pages.count - 1 ? store.total(entries) : nil,
                pageLabel: pages.count > 1 ? "Page \(i + 1) of \(pages.count)" : nil
            )
            ImageRenderer(content: page).render { _, draw in
                ctx.beginPDFPage(nil)
                draw(ctx)
                ctx.endPDFPage()
            }
        }
        ctx.closePDF()

        let doc = PDFDocument(data: data as Data)!
        let a4Portrait = NSValue(rect: CGRect(x: 0, y: 0, width: 595, height: 842))
        for name in entries.flatMap(\.attachments) {
            let url = store.url(name)
            if url.pathExtension.lowercased() == "pdf", let pdf = PDFDocument(url: url) {
                for i in 0..<pdf.pageCount {
                    if let p = pdf.page(at: i)?.copy() as? PDFPage { doc.insert(p, at: doc.pageCount) }
                }
            } else if let image = NSImage(contentsOf: url),
                      let p = PDFPage(image: image, options: [.mediaBox: a4Portrait, .compressionQuality: 0.8]) {
                doc.insert(p, at: doc.pageCount)
            }
        }
        return doc
    }
}

struct ReportPage: View {
    let title: String
    let profile: Profile
    let rows: [Entry]
    let total: Double?
    let pageLabel: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(pink)

            HStack(alignment: .top) {
                field("Name", profile.name)
                Spacer()
                field("Travel expenses for each KM", String(format: "%.2f", profile.rate))
                    .frame(width: 250, alignment: .leading)
            }
            .padding(.top, 22)

            row(["Date", "Category", "Description", "KM", "Notes", "Amount"], color: navy, weight: .bold, size: 11)
                .padding(.top, 26)
                .padding(.bottom, 6)
            ForEach(rows) { e in
                row([
                    dayFormat.string(from: e.date), e.category, e.description,
                    e.km.map { String(format: "%.2f", $0) } ?? "", e.notes, euro(e.total(rate: profile.rate)),
                ], color: gray)
                .padding(.vertical, 5)
            }

            if let total {
                Rectangle().fill(Color(white: 0.7)).frame(height: 0.75).padding(.top, 24)
                HStack {
                    Spacer()
                    Text(euro(total)).font(.system(size: 20, weight: .bold)).foregroundStyle(pink)
                }
                .padding(.top, 8)
            }
            Spacer(minLength: 0)
            if let pageLabel {
                Text(pageLabel).font(.system(size: 8)).foregroundStyle(gray).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .font(.system(size: 9.5))
        .padding(.horizontal, 140)
        .padding(.top, 70)
        .padding(.bottom, 30)
        .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
        .background(Color.white)
    }

    private func field(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 11, weight: .bold)).foregroundStyle(Color(white: 0.27))
            Text(value).foregroundStyle(gray)
        }
    }

    private func row(_ cells: [String], color: Color, weight: Font.Weight = .regular, size: CGFloat = 9.5) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(cells[0]).frame(width: 70, alignment: .leading)
            Text(cells[1]).fontWeight(.bold).frame(width: 70, alignment: .leading)
            Text(cells[2]).frame(width: 110, alignment: .leading)
            Text(cells[3]).frame(width: 45, alignment: .trailing)
            Text(cells[4]).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6)
            Text(cells[5]).frame(width: 60, alignment: .trailing)
        }
        .font(.system(size: size, weight: weight))
        .foregroundStyle(color)
    }
}
