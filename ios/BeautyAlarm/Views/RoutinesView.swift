import BeautyAlarmCore
import SwiftData
import SwiftUI

struct RoutinesView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Routine.createdAt) private var routines: [Routine]
    @State private var adds = false
    @State private var editing: Routine?
    @State private var deleting: Routine?

    var body: some View {
        NavigationStack {
            List {
                ForEach(routines) { routine in
                    Button { editing = routine } label: { row(routine) }
                        .swipeActions {
                            // Not destructive-role: that animates the row away
                            // before the question has been answered.
                            Button("Delete") { deleting = routine }.tint(.red)
                        }
                }
                .listRowBackground(Color.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Color.page)
            .overlay {
                if routines.isEmpty {
                    ContentUnavailableView("No routines yet", systemImage: "list.bullet",
                        description: Text("Add the first one."))
                }
            }
            .navigationTitle("Routines")
            .toolbar {
                Button { adds = true } label: { Label("Add routine", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $adds) { RoutineEditor(routine: nil) }
        .sheet(item: $editing) { RoutineEditor(routine: $0) }
        .confirmationDialog(
            "Delete \(deleting?.name ?? "") and its history?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting
        ) { routine in
            Button("Delete", role: .destructive) { model.perform { try $0.delete(routine) } }
        }
    }

    private func row(_ routine: Routine) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(routine.name).font(.headline).foregroundStyle(Color.ink)
            if !routine.productLine.isEmpty { Text(routine.productLine).font(.subheadline) }
            Text(cadence(routine.info)).font(.footnote).monospacedDigit()
        }
        .foregroundStyle(Color.inkMuted)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
    }

    private func cadence(_ info: RoutineInfo) -> String {
        var parts = info.kind == .tracked
            ? ["Every \(Describe.count(info.targetInterval, "day"))"]
            : [Describe.days(info.daysOfWeek), info.period.rawValue]
        if let minute = info.reminderMinute { parts.append(clock(minute)) }
        if !info.isActive { parts.append("paused") }
        return parts.joined(separator: " · ")
    }
}
