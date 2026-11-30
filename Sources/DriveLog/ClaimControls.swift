import SwiftUI

struct ClaimSaveButton: View {
    @EnvironmentObject private var store: Store
    let title: String
    let dates: [Date]
    var editing: UUID? = nil
    let confirmed: [Month: ClaimStatus]
    let save: () -> Void
    @State private var warning = ""
    @State private var confirming = false

    var body: some View {
        Button(title) {
            let months = store.monthsToConfirm(for: dates, editing: editing, confirmed: confirmed)
            if months.isEmpty {
                save()
            } else {
                warning = months.map { "\($0.title) is already \(store.status(for: $0).rawValue.lowercased())." }
                    .joined(separator: "\n")
                confirming = true
            }
        }
        .alert("Add items to this claim?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Add Anyway", action: save)
        } message: { Text(warning) }
    }
}

struct MonthlyRateForm: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    let month: Month
    @State private var useDefault: Bool
    @State private var amount: String
    @State private var error: String?

    init(month: Month, override: Double?, defaultRate: Double) {
        self.month = month
        _useDefault = State(initialValue: override == nil)
        _amount = State(initialValue: (override ?? defaultRate).formatted(.number.grouping(.never).precision(.fractionLength(0...12))))
    }

    private var customRate: Double? {
        guard let rate = Double(amount.replacingOccurrences(of: ",", with: ".")), rate.isFinite, rate >= 0 else { return nil }
        return rate
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Mileage rate for \(month.title)").font(.title2.bold())
            Toggle("Use app rate (€\(store.profile.rate.formatted())/km)", isOn: $useDefault)
            if !useDefault {
                LabeledContent("Rate per km (€)") {
                    TextField("Rate per km (€)", text: $amount).labelsHidden().frame(width: 100)
                }
            }
            Text("Changing the rate recalculates all drives in this month.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    do {
                        try store.setMonthlyRate(useDefault ? nil : customRate, for: month)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!useDefault && customRate == nil)
            }
        }
        .padding(20)
        .frame(minWidth: 380)
        .alert("Could not save mileage rate", isPresented: .constant(error != nil)) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }
}
