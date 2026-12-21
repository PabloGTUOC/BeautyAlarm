import BeautyAlarmCore
import SwiftData
import SwiftUI

struct RoutineEditor: View {
    let routine: Routine?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Product.name) private var catalogue: [Product]
    @State private var draft: RoutineDraft
    @State private var newName = ""
    @State private var newBrand = ""

    init(routine: Routine?) {
        self.routine = routine
        var draft = RoutineDraft()
        if let routine {
            draft.info = routine.info
            draft.products = routine.products
            if draft.info.daysOfWeek.isEmpty { draft.info.daysOfWeek = Set(1...7) }
            draft.lastDone = History([routine], routine.logs ?? [])
                .tracker(routine.info, on: .today()).lastCompleted
        }
        _draft = State(initialValue: draft)
    }

    private var isTracked: Bool { draft.info.kind == .tracked }

    var body: some View {
        NavigationStack {
            Form {
                what
                products
                when
                if isTracked { lastDone } else { ends }
                Section {
                    Toggle("Active", isOn: $draft.info.isActive)
                } footer: {
                    Text("Turn off to pause it without losing its history.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.page)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(routine == nil ? "New routine" : "Edit routine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
        .tint(.accent)
        .errorAlert()
    }

    private var what: some View {
        Section {
            TextField(isTracked ? "Haircut" : "Night routine", text: $draft.info.name)
                .accessibilityLabel("Routine name")
            Picker("Type", selection: $draft.info.kind) {
                Text("On a schedule").tag(RoutineKind.scheduled)
                Text("Every so often").tag(RoutineKind.tracked)
            }
            .pickerStyle(.segmented)
        } header: {
            Text("What it is")
        } footer: {
            Text(isTracked
                ? "Tracked by how long since you last did it: a haircut, a facial."
                : "Recurs on the weekdays you pick.")
        }
    }

    private var products: some View {
        Section {
            ForEach(Array(draft.products.enumerated()), id: \.element.id) { index, product in
                HStack {
                    Text("\(index + 1)").monospacedDigit().foregroundStyle(Color.inkMuted)
                    Text(product.label)
                }
                .accessibilityElement(children: .combine)
            }
            .onMove { draft.products.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { draft.products.remove(atOffsets: $0) }

            // A product appears at most once in a routine.
            let available = catalogue.filter { product in
                !draft.products.contains { $0.id == product.id }
            }
            if !available.isEmpty {
                Menu("Add an existing product") {
                    ForEach(available) { product in
                        Button(product.label) { draft.products.append(product) }
                    }
                }
            }
            TextField("New product", text: $newName)
            if !newName.trimmed.isEmpty {
                TextField("Brand (optional)", text: $newBrand)
                Button("Add \(newName.trimmed)") { addNewProduct() }
            }
        } header: {
            Text(isTracked ? "Products (optional)" : "Products")
        } footer: {
            if draft.products.count > 1 {
                Text("Applied in this order. Touch and hold to move one, swipe to remove it.")
            }
        }
    }

    private var when: some View {
        Section("When") {
            if isTracked {
                Stepper(value: $draft.info.targetInterval, in: 1...3650) {
                    HStack {
                        Text("Days between")
                        TextField("Days", value: $draft.info.targetInterval, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .accessibilityLabel("Days between")
                    }
                }
            } else {
                weekdays
                Picker("Time of day", selection: $draft.info.period) {
                    Text("Morning").tag(TimePeriod.morning)
                    Text("Night").tag(TimePeriod.night)
                }
            }
            Toggle("Remind me", isOn: Binding(
                get: { draft.info.reminderMinute != nil },
                set: { draft.info.reminderMinute = $0 ? defaultReminder : nil }))
            if let minute = draft.info.reminderMinute {
                DatePicker("At", selection: Binding(
                    get: { clockDate(minute) },
                    set: {
                        let time = Calendar.current.dateComponents([.hour, .minute], from: $0)
                        draft.info.reminderMinute = time.hour! * 60 + time.minute!
                    }), displayedComponents: .hourAndMinute)
            }
        }
    }

    private var defaultReminder: Int {
        !isTracked && draft.info.period == .night ? 22 * 60 : 8 * 60
    }

    private var weekdays: some View {
        HStack(spacing: 4) {
            ForEach(1...7, id: \.self) { iso in
                let isOn = draft.info.daysOfWeek.contains(iso)
                let name = Describe.weekdays[iso - 1]
                Button {
                    draft.info.daysOfWeek.formSymmetricDifference([iso])
                } label: {
                    Text(name.prefix(1))
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(isOn ? Color.onAccent : Color.ink)
                        .background(isOn ? Color.accent : Color.surfaceAlt, in: .rect(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private var lastDone: some View {
        Section {
            optionalDay("Last done", $draft.lastDone, in: Date.distantPast...model.today.date())
        } footer: {
            Text("Set this when you start, so the count is right from day one. It is added to your history.")
        }
    }

    private var ends: some View {
        Section {
            optionalDay("Ends", $draft.info.endDay, in: Date.distantPast...Date.distantFuture)
        }
    }

    @ViewBuilder
    private func optionalDay(
        _ title: String, _ day: Binding<LocalDay?>, in range: ClosedRange<Date>
    ) -> some View {
        Toggle(title, isOn: Binding(
            get: { day.wrappedValue != nil },
            set: { day.wrappedValue = $0 ? model.today : nil }))
        if let value = day.wrappedValue {
            DatePicker("On", selection: Binding(
                get: { value.date() }, set: { day.wrappedValue = LocalDay($0) }),
                in: range, displayedComponents: .date)
        }
    }

    private func addNewProduct() {
        model.perform { store in
            let product = try store.findOrCreateProduct(name: newName, brand: newBrand)
            if !draft.products.contains(where: { $0.id == product.id }) {
                draft.products.append(product)
            }
            newName = ""
            newBrand = ""
        }
    }

    private func save() {
        guard model.perform({ try $0.save(draft, to: routine, today: model.today) }) else { return }
        // Asked here because this is when the reason is obvious.
        if draft.info.reminderMinute != nil, model.permission == .notDetermined {
            Task { await model.requestPermission() }
        }
        dismiss()
    }
}
