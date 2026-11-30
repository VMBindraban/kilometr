import PDFKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct DriveLogApp: App {
    @StateObject private var store = Store()
    @StateObject private var updates = UpdateChecker()

    var body: some Scene {
        WindowGroup("Kilometr") {
            ContentView().environmentObject(store).frame(minWidth: 1020, minHeight: 500)
                .modifier(StoreErrorAlert(store: store))
                .onAppear { updates.check(manual: false) }
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updates.check(manual: true) }
                    .disabled(updates.checking)
            }
        }
        Settings {
            ProfileView().environmentObject(store).modifier(StoreErrorAlert(store: store))
        }
    }
}

private struct StoreErrorAlert: ViewModifier {
    @ObservedObject var store: Store

    func body(content: Content) -> some View {
        content.alert("Kilometr", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }
}

struct ProfileView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            TextField("Name", text: $store.profile.name)
            TextField("Car rate per km (€)", value: $store.profile.rate, format: .number)
        }
        .padding()
        .frame(width: 360)
    }
}

struct ContentView: View {
    @Environment(\.undoManager) private var undoManager
    @EnvironmentObject var store: Store
    @State private var sortOrder = [KeyPathComparator(\Entry.date)]
    @State private var selected: Month? = Month(.now)
    @State private var addingMonth = false
    @State private var proposedMonth = Month(.now)
    @State private var monthToDelete: Month?

    var body: some View {
        NavigationSplitView {
            List(store.months, selection: $selected) { m in
                HStack {
                    VStack(alignment: .leading) {
                        Text(m.title)
                        Text(store.status(for: m).rawValue).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(euro(store.total(store.entries(in: m)))).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    HStack(spacing: 12) {
                        Button {
                            proposedMonth = selected.map { shifted($0, by: 1) } ?? Month(.now)
                            addingMonth = true
                        } label: { Label("Add month", systemImage: "plus") }
                        .help("Add a month")
                        .popover(isPresented: $addingMonth) {
                            VStack(spacing: 14) {
                                HStack {
                                    Button { proposedMonth = shifted(proposedMonth, by: -1) } label: {
                                        Label("Previous month", systemImage: "chevron.left")
                                    }
                                    Text(proposedMonth.title).font(.headline).frame(minWidth: 135)
                                    Button { proposedMonth = shifted(proposedMonth, by: 1) } label: {
                                        Label("Next month", systemImage: "chevron.right")
                                    }
                                }
                                .labelStyle(.iconOnly)
                                Button("Add Month") {
                                    do {
                                        try store.addMonth(proposedMonth)
                                        selected = proposedMonth
                                        addingMonth = false
                                    } catch { store.error = error.localizedDescription }
                                }
                                .keyboardShortcut(.defaultAction)
                            }
                            .buttonStyle(.bordered)
                            .padding()
                        }
                        Button { monthToDelete = selected } label: { Label("Delete month", systemImage: "minus") }
                            .help("Delete the selected month")
                            .disabled(selected == nil)
                        Spacer()
                        SettingsLink { Label("Open Settings", systemImage: "gearshape") }
                            .help("Open Kilometr Settings")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
            }
            .alert(item: $monthToDelete) { month in
                Alert(title: Text("Delete \(month.title)?"),
                      message: Text("This removes the month, its entries, receipts, and claim settings. You can undo this with ⌘Z."),
                      primaryButton: .destructive(Text("Delete Month")) {
                          do { try store.deleteMonth(month, undoManager: undoManager) }
                          catch { store.error = error.localizedDescription }
                      },
                      secondaryButton: .cancel())
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            if let selected {
                MonthView(month: selected, sortOrder: $sortOrder) { self.selected = $0 }.id(selected)
            } else {
                Text("Select a month").foregroundStyle(.secondary)
            }
        }
        .onChange(of: store.months, initial: true) { _, months in
            if let selected, months.contains(selected) { return }
            let current = Month(.now)
            selected = months.contains(current) ? current : months.first
        }
    }

    private func shifted(_ month: Month, by offset: Int) -> Month {
        Month(Calendar.current.date(byAdding: .month, value: offset, to: month.start)!)
    }
}

struct MonthView: View {
    @Environment(\.undoManager) private var undoManager
    @EnvironmentObject var store: Store
    let month: Month
    @Binding var sortOrder: [KeyPathComparator<Entry>]
    let selectMonth: (Month) -> Void
    @State private var confirmedClaims: [Month: ClaimStatus] = [:]
    @State private var showingOfficeDays = false
    @State private var showingMileageRate = false
    @State private var selection = Set<Entry.ID>()
    @State private var editing: Entry?
    @State private var error: String?

    var body: some View {
        let rows = store.entries(in: month)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Claim status")
                Picker("Claim status", selection: Binding(
                    get: { store.status(for: month) },
                    set: { status in
                        do { try store.setStatus(status, for: month) }
                        catch { self.error = error.localizedDescription }
                    }
                )) {
                    ForEach(ClaimStatus.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
                .controlSize(.large)
                .font(.title3)
                .labelsHidden()
                .frame(width: 140)
                Spacer()
                Button { showingMileageRate = true } label: {
                    Text("Mileage rate · €\(store.rate(for: month).formatted())/km")
                }
                .help("Edit mileage rate for \(month.title)")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Divider()
            Table(rows.sorted(using: sortOrder), selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Date", value: \.date) { Text(dayFormat.string(from: $0.date)).monospacedDigit() }.width(80)
                TableColumn("Category", value: \.category) { Text($0.category).bold() }.width(80)
                TableColumn("Description", value: \.description)
                TableColumn("KM", sortUsing: KeyPathComparator(\Entry.km)) { e in Text(e.km.map { String(format: "%.2f", $0) } ?? "").monospacedDigit() }.width(60)
                TableColumn("Notes", value: \.notes)
                TableColumn("Amount", value: \.total) { Text(euro($0.total)).monospacedDigit() }.width(80)
                TableColumn("Receipts", value: \.attachments.count) { e in
                    if !e.attachments.isEmpty { Label("\(e.attachments.count)", systemImage: "paperclip") }
                }.width(75)
            }
            .contextMenu(forSelectionType: Entry.ID.self) { ids in
                if let e = single(ids) {
                    Button("Edit…") { editing = e }
                    Button("Duplicate…") { beginAdding { editing = store.copy(of: e) } }
                }
                Button("Delete", role: .destructive) { delete(ids) }.disabled(ids.isEmpty)
            } primaryAction: { ids in
                editing = single(ids)
            }
            .onDeleteCommand { delete(selection) }

            Divider()
            HStack {
                let km = rows.compactMap(\.km).reduce(0, +)
                Text("\(rows.count) entries · \(String(format: "%.1f", km)) km")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Total").foregroundStyle(.secondary)
                Text(euro(store.total(rows))).font(.headline).monospacedDigit()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .navigationTitle(month.title)
        .toolbar {
            Button {
                beginAdding { editing = store.template(.drive, in: month) }
            } label: { Label("Add Drive", systemImage: "car") }
            .help("Add a drive and record its distance in kilometres")

            Button {
                beginAdding { editing = store.template(.train, in: month) }
            } label: { Label("Add Train Journey", systemImage: "tram.fill") }
            .help("Record a train journey, ticket fare, and receipt")

            Button {
                beginAdding { editing = store.template(.expense, in: month) }
            } label: { Label("Add Expense", systemImage: "creditcard") }
            .help("Record an expense and attach receipts")

            Button {
                beginAdding { showingOfficeDays = true }
            } label: { Label("Log Office Days", systemImage: "calendar.badge.plus") }
            .help("Log car or train commutes for several dates at once")

            Button { export() } label: { Label("Export PDF", systemImage: "square.and.arrow.up") }
                .help("Export this month’s report and receipts as a PDF")
                .disabled(rows.isEmpty)
        }
        .sheet(isPresented: $showingMileageRate) {
            MonthlyRateForm(month: month, override: store.monthlyRate(for: month), defaultRate: store.profile.rate)
        }
        .sheet(item: $editing, onDismiss: { confirmedClaims = [:] }) {
            EntryForm(entry: $0, confirmedClaims: confirmedClaims)
        }
        .sheet(isPresented: $showingOfficeDays, onDismiss: { confirmedClaims = [:] }) {
            OfficeDaysForm(month: month, trip: store.officeTrip, confirmedClaims: confirmedClaims, selectMonth: selectMonth)
        }
        .alert("Kilometr", isPresented: .constant(error != nil)) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func beginAdding(_ openForm: () -> Void) {
        confirmedClaims = [:]
        let status = store.status(for: month)
        if status != .draft {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Add to the \(month.title) claim?"
            alert.informativeText = "This claim is already \(status.rawValue.lowercased())."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Continue")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            confirmedClaims[month] = status
        }
        openForm()
    }

    private func delete(_ ids: Set<Entry.ID>) {
        do { try store.delete(ids, undoManager: undoManager) }
        catch { self.error = error.localizedDescription }
    }

    private func single(_ ids: Set<Entry.ID>) -> Entry? {
        ids.count == 1 ? store.entries.first { $0.id == ids.first } : nil
    }

    private func export() {
        let report: PDFDocument
        do { report = try Report.pdf(month: month, store: store) }
        catch {
            self.error = error.localizedDescription
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "Expense report - \(month.title).pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if report.write(to: url) {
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
    @State private var kind: EntryKind
    @State private var km: Double
    @State private var newFiles: [URL] = []
    @State private var importing = false
    @State private var error: String?

    let confirmedClaims: [Month: ClaimStatus]

    init(entry: Entry, confirmedClaims: [Month: ClaimStatus]) {
        self.confirmedClaims = confirmedClaims
        _entry = State(initialValue: entry)
        _kind = State(initialValue: entry.kind)
        _km = State(initialValue: entry.km ?? 0)
    }

    var body: some View {
        Form {
            Picker("Type", selection: $kind) {
                ForEach(EntryKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: kind) { old, new in
                if new == .train || entry.category == old.defaultCategory { entry.category = new.defaultCategory }
            }
            DatePicker("Date", selection: $entry.date, displayedComponents: .date)
            TextField("Category", text: $entry.category)
            TextField(kind == .train ? "Route" : "Description", text: $entry.description)
            if kind == .drive {
                TextField("Distance (km)", value: $km, format: .number)
                let rate = store.rate(for: Month(entry.date), editing: entry.id)
                LabeledContent("Rate per km", value: "€" + rate.formatted())
                LabeledContent("Amount", value: euro(Entry(km: km, rate: rate).total))
            } else {
                TextField(kind == .train ? "Ticket fare (€)" : "Amount (€)", value: $entry.amount, format: .number.precision(.fractionLength(2)))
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
            ToolbarItem(placement: .confirmationAction) {
                ClaimSaveButton(title: "Save", dates: [entry.date], editing: entry.id, confirmed: confirmedClaims, save: save)
                    .disabled(kind == .train && (!entry.amount.isFinite || entry.amount < 0))
            }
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
        entry.storedKind = kind
        entry.km = kind == .drive ? km : nil
        do {
            try store.upsert(entry, adding: newFiles)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
