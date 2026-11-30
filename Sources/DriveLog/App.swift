import SwiftUI
import UniformTypeIdentifiers

@main
struct DriveLogApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        WindowGroup("Kilometr") {
            ContentView().environmentObject(store).frame(minWidth: 900, minHeight: 500)
        }
        Settings {
            ProfileView().environmentObject(store)
        }
    }
}

struct ProfileView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            TextField("Name", text: $store.profile.name)
            TextField("Rate per km (€)", value: $store.profile.rate, format: .number)
        }
        .padding()
        .frame(width: 360)
    }
}

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var selected: Month? = Month(.now)

    var body: some View {
        NavigationSplitView {
            List(store.months, selection: $selected) { m in
                HStack {
                    Text(m.title)
                    Spacer()
                    Text(euro(store.total(store.entries(in: m)))).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            if let selected {
                MonthView(month: selected)
            } else {
                Text("Select a month").foregroundStyle(.secondary)
            }
        }
    }
}

struct MonthView: View {
    @EnvironmentObject var store: Store
    let month: Month
    @State private var selection = Set<Entry.ID>()
    @State private var editing: Entry?
    @State private var error: String?

    var body: some View {
        let rows = store.entries(in: month)
        VStack(spacing: 0) {
            Table(rows, selection: $selection) {
                TableColumn("Date") { Text(dayFormat.string(from: $0.date)).monospacedDigit() }.width(80)
                TableColumn("Category") { Text($0.category).bold() }.width(80)
                TableColumn("Description", value: \.description)
                TableColumn("KM") { e in Text(e.km.map { String(format: "%.2f", $0) } ?? "").monospacedDigit() }.width(60)
                TableColumn("Notes", value: \.notes)
                TableColumn("Amount") { Text(euro($0.total(rate: store.profile.rate))).monospacedDigit() }.width(80)
                TableColumn("") { e in
                    if !e.attachments.isEmpty { Label("\(e.attachments.count)", systemImage: "paperclip") }
                }.width(40)
            }
            .contextMenu(forSelectionType: Entry.ID.self) { ids in
                if let e = single(ids) {
                    Button("Edit…") { editing = e }
                    Button("Duplicate…") { editing = store.copy(of: e) }
                }
                Button("Delete", role: .destructive) { store.delete(ids) }.disabled(ids.isEmpty)
            } primaryAction: { ids in
                editing = single(ids)
            }
            .onDeleteCommand { store.delete(selection) }

            HStack {
                let km = rows.compactMap(\.km).reduce(0, +)
                Text("\(rows.count) entries · \(String(format: "%.1f", km)) km").foregroundStyle(.secondary)
                Spacer()
                Text(euro(store.total(rows))).font(.title2.bold()).monospacedDigit()
            }
            .padding()
        }
        .navigationTitle(month.title)
        .toolbar {
            Button { editing = store.template(drive: true, in: month) } label: { Label("Add Drive", systemImage: "car") }
            Button { editing = store.template(drive: false, in: month) } label: { Label("Add Expense", systemImage: "creditcard") }
            Button { export() } label: { Label("Export PDF", systemImage: "square.and.arrow.up") }
                .disabled(rows.isEmpty)
        }
        .sheet(item: $editing) { EntryForm(entry: $0) }
        .alert("Export failed", isPresented: .constant(error != nil)) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func single(_ ids: Set<Entry.ID>) -> Entry? {
        ids.count == 1 ? store.entries.first { $0.id == ids.first } : nil
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "Expense report - \(month.title).pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if Report.pdf(month: month, store: store).write(to: url) {
            NSWorkspace.shared.open(url)
        } else {
            error = "Could not write \(url.path)"
        }
    }
}

struct EntryForm: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var entry: Entry
    @State private var isDrive: Bool
    @State private var km: Double
    @State private var newFiles: [URL] = []
    @State private var importing = false
    @State private var error: String?

    init(entry: Entry) {
        _entry = State(initialValue: entry)
        _isDrive = State(initialValue: entry.isDrive)
        _km = State(initialValue: entry.km ?? 0)
    }

    var body: some View {
        Form {
            Picker("Type", selection: $isDrive) {
                Text("Drive").tag(true)
                Text("Expense").tag(false)
            }
            .pickerStyle(.segmented)
            DatePicker("Date", selection: $entry.date, displayedComponents: .date)
            TextField("Category", text: $entry.category)
            TextField("Description", text: $entry.description)
            if isDrive {
                TextField("Distance (km)", value: $km, format: .number)
                LabeledContent("Amount", value: euro(Entry(km: km).total(rate: store.profile.rate)))
            } else {
                TextField("Amount (€)", value: $entry.amount, format: .number.precision(.fractionLength(2)))
            }
            TextField("Notes", text: $entry.notes, axis: .vertical)

            Section("Attachments (receipts)") {
                ForEach(entry.attachments, id: \.self) { name in
                    fileRow(displayName(name), open: store.url(name)) { entry.attachments.removeAll { $0 == name } }
                }
                ForEach(newFiles, id: \.self) { url in
                    fileRow(url.lastPathComponent, open: url) { newFiles.removeAll { $0 == url } }
                }
                Button("Add Attachment…") { importing = true }
                Text("Or drop PDFs and images here.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .dropDestination(for: URL.self) { urls, _ in
            newFiles += urls
            return true
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image], allowsMultipleSelection: true) {
            if case .success(let urls) = $0 { newFiles += urls }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
        }
        .alert("Could not save", isPresented: .constant(error != nil)) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func fileRow(_ title: String, open url: URL, remove: @escaping () -> Void) -> some View {
        HStack {
            Button(title) { NSWorkspace.shared.open(url) }.buttonStyle(.link)
            Spacer()
            Button(action: remove) { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
        }
    }

    private func save() {
        entry.km = isDrive ? km : nil
        do {
            try store.upsert(entry, adding: newFiles)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
