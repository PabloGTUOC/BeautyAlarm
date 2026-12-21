import BeautyAlarmCore
import SwiftUI

/// Today, on the wrist: tap to mark done, swipe to skip, tap again to undo.
/// Creating and editing routines stays on the phone.
struct WatchTodayView: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.scenePhase) private var phase

    private static let rose = Color(red: 0xE7 / 255, green: 0x8A / 255, blue: 0xA8 / 255)

    var body: some View {
        let today = Today(model.state.history, day: model.today)
        let trackedToday = today.comingUp.filter { $0.state.lastCompleted == model.today }
        let later = today.comingUp.filter { $0.state.lastCompleted != model.today }

        NavigationStack {
            List {
                if let message = message(today) {
                    Text(message).foregroundStyle(.secondary).listRowBackground(Color.clear)
                }
                ForEach(today.urgent) { entry in
                    pending(entry.routine, detail: detail(entry), canSkip: false)
                }
                slot("Morning", today.pending(.morning))
                slot("Night", today.pending(.night))
                if !today.actioned.isEmpty || !trackedToday.isEmpty {
                    Section("Finished") {
                        ForEach(today.actioned) { finished($0.routine, skipped: $0.status == .skipped) }
                        ForEach(trackedToday) { finished($0.routine, skipped: false) }
                    }
                }
                if !later.isEmpty {
                    Section("Coming up") {
                        ForEach(later) { entry in
                            VStack(alignment: .leading) {
                                Text(entry.routine.name)
                                Text(entry.daysToGo.map { "\(Describe.count($0, "day")) to go" }
                                    ?? "Not recorded yet")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .navigationTitle("Today")
        }
        .tint(Self.rose)
        .onChange(of: phase, initial: true) { if phase == .active { model.refresh() } }
        .onReceive(
            NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                .receive(on: RunLoop.main)
        ) { _ in model.refresh() }
    }

    private func message(_ today: Today) -> String? {
        guard let snapshot = model.state.snapshot else {
            return "Open BeautyAlarm on your iPhone to load your routines."
        }
        if snapshot.routines.isEmpty { return "No routines yet. Add one on your iPhone." }
        if today.isEmpty || today.nothingDue { return "Nothing due today." }
        if today.isFinished {
            return today.allCompleted ? "All done for today." : "Nothing left for today."
        }
        return nil
    }

    private func detail(_ entry: Today.Tracked) -> String {
        let days = Describe.count(entry.state.daysSince ?? 0, "day")
        return entry.state.status == .overdue ? "Overdue · \(days) since" : "Due today · \(days) since"
    }

    @ViewBuilder
    private func slot(_ title: String, _ entries: [Today.Entry]) -> some View {
        if !entries.isEmpty {
            Section(title) {
                ForEach(entries) { entry in
                    pending(
                        entry.routine, detail: model.state.snapshot?.products[entry.id] ?? "",
                        canSkip: true)
                }
            }
        }
    }

    @ViewBuilder
    private func pending(_ routine: RoutineInfo, detail: String, canSkip: Bool) -> some View {
        let button = Button { model.log(routine.id, .completed) } label: {
            row(routine.name, detail, symbol: "circle")
        }
        .accessibilityLabel("Mark \(routine.name) done")
        .accessibilityValue(detail)
        if canSkip {
            button.swipeActions { Button("Skip") { model.log(routine.id, .skipped) } }
        } else {
            button
        }
    }

    private func finished(_ routine: RoutineInfo, skipped: Bool) -> some View {
        Button { model.log(routine.id, nil) } label: {
            row(routine.name, skipped ? "Skipped" : "Done",
                symbol: skipped ? "minus.circle" : "checkmark.circle.fill")
                .foregroundStyle(.secondary)
        }
        .accessibilityLabel("Undo \(routine.name)")
        .accessibilityValue(skipped ? "Skipped" : "Done")
    }

    private func row(_ name: String, _ detail: String, symbol: String) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(name).font(.headline)
                if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer()
            Image(systemName: symbol).font(.title3).foregroundStyle(Self.rose)
        }
        .frame(minHeight: 44)
    }
}
