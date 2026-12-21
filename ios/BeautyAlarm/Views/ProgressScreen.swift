import BeautyAlarmCore
import SwiftData
import SwiftUI

struct ProgressScreen: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Routine.createdAt) private var routines: [Routine]
    @Query private var logs: [LogEntry]
    @State private var selected: LocalDay?

    private static let weeks = 12

    var body: some View {
        let history = History(routines, logs)
        let streak = history.streak(today: model.today)
        let adherence = history.adherence(days: 30, today: model.today)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    (Text("\(streak.current)").font(.title.weight(.bold)).foregroundStyle(Color.ink)
                        + Text(" \(streak.current == 1 ? "day" : "days") in a row"
                            + (streak.longest > streak.current ? ", best so far \(streak.longest)." : ".")))
                        .foregroundStyle(Color.inkMuted)

                    SectionTitle(text: "Last \(Self.weeks) weeks")
                    heatmap(history).card()

                    if !adherence.isEmpty {
                        SectionTitle(text: "Last 30 days")
                        VStack(spacing: 14) { ForEach(adherence, content: bar) }.card()
                    }
                }
                .padding(16)
            }
            .background(Color.page)
            .navigationTitle("Progress")
        }
    }

    /// Columns are whole weeks with Monday at the top (D2).
    private func heatmap(_ history: History) -> some View {
        let first = model.today.startOfWeek - 7 * (Self.weeks - 1)
        return VStack(alignment: .leading, spacing: 10) {
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                GridRow {
                    Color.clear.frame(width: 14, height: 1)
                    ForEach(0..<Self.weeks, id: \.self) { week in
                        // Overlaid so a month name can be wider than its column.
                        Color.clear.frame(height: 14).overlay(alignment: .leading) {
                            Text(monthLabel(first + 7 * week, isFirst: week == 0))
                                .font(.caption2).fixedSize()
                        }
                    }
                }
                ForEach(0..<7, id: \.self) { row in
                    GridRow {
                        Text(row % 2 == 0 ? Describe.weekdays[row].prefix(1) : "")
                            .font(.caption2).frame(width: 14)
                        ForEach(0..<Self.weeks, id: \.self) { week in
                            cell(history.summary(of: first + 7 * week + row))
                        }
                    }
                }
            }
            .foregroundStyle(Color.inkMuted)

            Text(selected.map { describe(history.summary(of: $0)) } ?? "Tap a day for details.")
                .font(.footnote).monospacedDigit()

            HStack(spacing: 4) {
                Text("Less")
                ForEach(1..<5) { level in
                    RoundedRectangle(cornerRadius: 3).fill(Color.levels[level]).frame(width: 14, height: 14)
                }
                Text("More")
            }
            .font(.caption)
            .accessibilityHidden(true)
        }
        .foregroundStyle(Color.inkMuted)
    }

    @ViewBuilder
    private func cell(_ day: DaySummary) -> some View {
        if day.day > model.today {
            Color.clear.aspectRatio(1, contentMode: .fit)
        } else {
            Button { selected = day.day } label: {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.levels[day.level])
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if selected == day.day {
                            RoundedRectangle(cornerRadius: 4).strokeBorder(Color.ink, lineWidth: 2)
                        }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(describe(day))
        }
    }

    private func monthLabel(_ monday: LocalDay, isFirst: Bool) -> String {
        let changed = monday.components.month != (monday - 7).components.month
        return isFirst || changed ? monday.date().formatted(.dateTime.month(.abbreviated)) : ""
    }

    private func describe(_ day: DaySummary) -> String {
        let date = day.day.date().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        if day.due == 0 { return "\(date): nothing due" }
        let skipped = day.skipped > 0 ? ", \(day.skipped) skipped" : ""
        return "\(date): \(day.completed) of \(day.due) done\(skipped)"
    }

    private func bar(_ row: Adherence) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(row.name).foregroundStyle(Color.ink)
                Spacer()
                Text("\(row.completed)/\(row.due) · \(row.ratio.formatted(.percent.precision(.fractionLength(0))))")
                    .font(.footnote).monospacedDigit().foregroundStyle(Color.inkMuted)
            }
            ProgressView(value: row.ratio).tint(.accent).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}
