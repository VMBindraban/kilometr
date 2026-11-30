import SwiftUI
import UniformTypeIdentifiers

struct OfficeDaysForm: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State var month: Month
    @State var trip: OfficeTrip
    let confirmedClaims: [Month: ClaimStatus]
    let selectMonth: (Month) -> Void

    @State private var days: [OfficeDay] = []
    @State private var otherDays: [OfficeDay] = []
    @State private var previousFare = 0.0
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Log office days").font(.title2.bold())
            Form {
                Picker("Transport", selection: Binding(get: { trip.trainFare != nil }, set: { byTrain in
                    if let fare = trip.trainFare { previousFare = fare }
                    trip.trainFare = byTrain ? previousFare : nil
                    let previousDays = days
                    days = otherDays.isEmpty ? previousDays.map { OfficeDay(date: $0.date) } : otherDays
                    otherDays = previousDays
                })) {
                    Text("Car").tag(false)
                    Text("Train").tag(true)
                }
                .pickerStyle(.segmented)
                TextField(trip.trainFare == nil ? "Trip description" : "Route", text: $trip.description)
                if trip.trainFare != nil {
                    TextField("Default daily fare (€)", value: Binding(get: { trip.trainFare ?? 0 },
                                                                      set: { trip.trainFare = $0 }), format: .number)
                } else {
                    TextField("Distance per day (km)", value: $trip.km, format: .number)
                    TextField("Default parking cost (€)", value: $trip.parking, format: .number)
                }
            }
            HStack {
                Button { changeMonth(-1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Previous month")
                Spacer()
                Text(month.title).font(.headline)
                Spacer()
                Button { changeMonth(1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Next month")
            }
            calendarGrid
            if !days.isEmpty {
                Divider()
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach($days) { $day in
                            OfficeCostRow(day: $day, defaultCost: trip.defaultCost, title: trip.trainFare == nil ? "Parking (€)" : "Fare (€)")
                        }
                    }
                    .padding(2)
                }
                .frame(maxHeight: 175)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                ClaimSaveButton(title: days.count > 1 ? "Log \(days.count) days" : "Log day", dates: days.map(\.date), confirmed: confirmedClaims) {
                    do {
                        try store.logOfficeDays(days, trip: trip)
                        dismiss()
                        if let date = days.first?.date { selectMonth(Month(date)) }
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(days.isEmpty || !trip.hasValidCosts ||
                          trip.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          days.contains { ($0.cost ?? trip.defaultCost) < 0 })
            }
        }
        .padding(20)
        .frame(width: 510)
        .alert("Could not log office days", isPresented: .constant(error != nil)) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private var calendarGrid: some View {
        let calendar = Calendar.current
        let start = month.start
        let offset = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: start)!.count
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7)) {
            ForEach(0..<7, id: \.self) { i in
                Text(calendar.shortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + i) % 7])
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(0..<offset, id: \.self) { _ in Color.clear.frame(height: 1) }
            ForEach(0..<count, id: \.self) { i in
                let date = calendar.date(byAdding: .day, value: i, to: start)!
                let selected = days.contains { $0.date == date }
                Toggle(isOn: Binding(get: { selected }, set: { checked in
                    if checked {
                        days.append(OfficeDay(date: date))
                        days.sort { $0.date < $1.date }
                    } else { days.removeAll { $0.date == date } }
                })) {
                    Text("\(i + 1)").frame(maxWidth: .infinity)
                }
                .toggleStyle(.button)
                .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
            }
        }
    }

    private func changeMonth(_ step: Int) {
        month = Month(Calendar.current.date(byAdding: .month, value: step, to: month.start)!)
    }
}

private struct OfficeCostRow: View {
    @Binding var day: OfficeDay
    let defaultCost: Double
    let title: String
    @State private var importing = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text(day.date.formatted(date: .abbreviated, time: .omitted))
                Spacer()
                TextField(title, value: Binding(
                    get: { day.cost ?? defaultCost }, set: { day.cost = $0 }
                ), format: .number)
                .textFieldStyle(.roundedBorder).frame(width: 75)
                .accessibilityLabel(title)
                Button("Add receipts…") { importing = true }
            }
            ForEach(day.receipts, id: \.self) { url in
                HStack {
                    Text(url.lastPathComponent).lineLimit(1)
                    Button { day.receipts.removeAll { $0 == url } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).accessibilityLabel("Remove \(url.lastPathComponent)")
                }
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in add(urls); return true }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image], allowsMultipleSelection: true) { result in
            do { add(try result.get()) }
            catch { self.error = error.localizedDescription }
        }
        .alert("Could not add receipt", isPresented: .constant(error != nil)) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func add(_ urls: [URL]) {
        for url in urls where !day.receipts.contains(url) { day.receipts.append(url) }
    }
}
