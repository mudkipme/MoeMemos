import SwiftUI

@MainActor
struct MemoDatePicker: View {
    private let onSelect: (Date) -> Void
    private let onReset: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date

    init(date: Date, onReset: (() -> Void)? = nil, onSelect: @escaping (Date) -> Void) {
        _date = State(initialValue: date)
        self.onReset = onReset
        self.onSelect = onSelect
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(
                        "input.time",
                        selection: $date,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                }
                Section {
                    if let onReset {
                        Button("input.time.reset") {
                            onReset()
                            dismiss()
                        }
                    } else {
                        Button("input.time.now") {
                            date = Date()
                        }
                    }
                }
            }
            .navigationTitle(Text("input.time"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.done") {
                        onSelect(date)
                        dismiss()
                    }
                }
            }
        }
    }
}
