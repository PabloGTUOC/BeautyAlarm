import BeautyAlarmCore
import SwiftData
import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \Routine.createdAt) private var routines: [Routine]
    @Query private var logs: [LogEntry]
    @State private var showsDone = false
    @State private var addsRoutine = false

    var body: some View {
        let history = History(routines, logs)
        let today = Today(history, day: model.today)
        let lines = Dictionary(
            routines.map { ($0.id, $0.productLine) }, uniquingKeysWith: { first, _ in first })

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(model.today.date().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .foregroundStyle(Color.inkMuted)

                    summary(today, history)

                    ForEach(today.urgent) { entry in
                        TrackerCard(entry: entry, products: lines[entry.id] ?? "") {
                            model.log(entry.id, .completed)
                        }
                    }
                    slot("Morning", .morning, .morning, today, lines)
                    slot("Night", .night, .night, today, lines)
                    done(today, lines)
                    comingUp(today)
                }
                .padding(16)
                .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: today.entries)
                .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: today.tracking)
            }
            .background(Color.page)
            .navigationTitle("Today")
        }
        .sensoryFeedback(.success, trigger: logs.count) { $1 > $0 }
        .sheet(isPresented: $addsRoutine) { RoutineEditor(routine: nil) }
    }

    /// First run and a rest day both have nothing to list and need opposite copy.
    @ViewBuilder
    private func summary(_ today: Today, _ history: History) -> some View {
        if routines.isEmpty {
            VStack(spacing: 10) {
                Text("No routines yet.").font(.headline)
                Text("Add your first one and it will show up here on the days it is due.")
                    .foregroundStyle(Color.inkMuted)
                    .multilineTextAlignment(.center)
                Button("Add a routine") { addsRoutine = true }
                    .buttonStyle(ActionButtonStyle(prominent: true, fullWidth: false))
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 48)
        } else if today.isEmpty || today.nothingDue {
            Text("Nothing due today.").font(.title3).foregroundStyle(Color.inkMuted)
        } else if today.isFinished {
            VStack(spacing: 4) {
                Text(today.allCompleted ? "All done for today." : "Nothing left for today.")
                    .font(.title3.weight(.semibold))
                if today.allCompleted {
                    Text("\(Describe.count(history.streak(today: model.today).current, "day")) in a row.")
                        .foregroundStyle(Color.inkMuted)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .card(tint: .accent)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func slot(
        _ title: String, _ period: TimePeriod, _ dot: Color, _ today: Today, _ lines: [UUID: String]
    ) -> some View {
        let pending = today.pending(period)
        if !pending.isEmpty {
            SectionTitle(text: title, dot: dot, trailing: today.slotCount(period))
            ForEach(pending) { row($0, lines) }
        }
    }

    private func row(_ entry: Today.Entry, _ lines: [UUID: String]) -> some View {
        RoutineCard(entry: entry, products: lines[entry.id] ?? "") { model.log(entry.id, $0) }
    }

    /// Finished items fold away but stay one tap from their Undo.
    @ViewBuilder
    private func done(_ today: Today, _ lines: [UUID: String]) -> some View {
        if !today.actioned.isEmpty {
            DisclosureGroup(isExpanded: $showsDone) {
                VStack(spacing: 10) { ForEach(today.actioned) { row($0, lines) } }
                    .padding(.top, 6)
            } label: {
                Label(today.doneSummary, systemImage: "checkmark")
                    .frame(minHeight: 44)
            }
            .tint(.inkMuted)
            .foregroundStyle(Color.inkMuted)
        }
    }

    /// One quiet list: cards would give the least urgent things equal weight.
    @ViewBuilder
    private func comingUp(_ today: Today) -> some View {
        if !today.comingUp.isEmpty {
            SectionTitle(text: "Coming up")
            VStack(spacing: 0) {
                ForEach(today.comingUp) { entry in
                    if entry.id != today.comingUp.first?.id { Divider() }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.routine.name).foregroundStyle(Color.ink)
                            Text(entry.daysToGo.map { "\(Describe.count($0, "day")) to go" } ?? "Not recorded yet")
                                .font(.footnote).monospacedDigit()
                                .foregroundStyle(Color.inkMuted)
                        }
                        Spacer()
                        // Still actionable: you might get a haircut early. Done
                        // today can be taken back, as an ordinary routine can.
                        if entry.state.daysSince == 0, entry.state.lastCompleted != nil {
                            Button("Undo") { model.log(entry.id, nil) }
                                .buttonStyle(ActionButtonStyle(fullWidth: false))
                                .accessibilityLabel("Undo \(entry.routine.name)")
                        } else {
                            Button("Done") { model.log(entry.id, .completed) }
                                .buttonStyle(ActionButtonStyle(fullWidth: false))
                                .accessibilityLabel("Mark \(entry.routine.name) done")
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
            .card()
        }
    }
}

private struct RoutineCard: View {
    var entry: Today.Entry
    var products: String
    var log: (LogStatus?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.routine.name)
                    .font(.headline)
                    .strikethrough(entry.status == .completed)
                    .foregroundStyle(entry.status == nil ? Color.ink : Color.inkMuted)
                Spacer()
                Text(detail).font(.footnote).monospacedDigit().foregroundStyle(Color.inkMuted)
            }
            if !products.isEmpty {
                Text(products).font(.subheadline).foregroundStyle(Color.inkMuted)
            }
            HStack(spacing: 10) {
                if entry.status == nil {
                    Button("Skip") { log(.skipped) }
                        .buttonStyle(ActionButtonStyle())
                        .accessibilityLabel("Skip \(entry.routine.name)")
                    Button("Done") { log(.completed) }
                        .buttonStyle(ActionButtonStyle(prominent: true))
                        .accessibilityLabel("Mark \(entry.routine.name) done")
                } else {
                    Button("Undo") { log(nil) }
                        .buttonStyle(ActionButtonStyle())
                        .accessibilityLabel("Undo \(entry.routine.name)")
                }
            }
        }
        .card()
    }

    private var detail: String {
        switch entry.status {
        case .completed: "Done"
        case .skipped: "Skipped"
        case nil: entry.routine.reminderMinute.map(clock) ?? ""
        }
    }
}

/// Due or overdue. The word carries the state, never the tint alone.
private struct TrackerCard: View {
    var entry: Today.Tracked
    var products: String
    var done: () -> Void

    var body: some View {
        let overdue = entry.state.status == .overdue
        let days = entry.state.daysSince ?? 0
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.routine.name).font(.headline)
                Spacer()
                Text(overdue ? "Overdue" : "Due today")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(overdue ? Color.danger : Color.accent)
            }
            (Text("\(days)").font(.title2.weight(.bold))
                + Text(" \(days == 1 ? "day" : "days") since the last one"))
                .monospacedDigit()
            if !products.isEmpty {
                Text(products).font(.subheadline).foregroundStyle(Color.inkMuted)
            }
            Text("Target every \(Describe.count(entry.routine.targetInterval, "day"))")
                .font(.footnote).foregroundStyle(Color.inkMuted)
            Button("Mark done", action: done)
                .buttonStyle(ActionButtonStyle(prominent: true))
                .accessibilityLabel("Mark \(entry.routine.name) done")
        }
        .foregroundStyle(Color.ink)
        .card(tint: overdue ? .danger : .accent)
    }
}
