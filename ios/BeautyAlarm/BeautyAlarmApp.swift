import SwiftData
import SwiftUI

@main
struct BeautyAlarmApp: App {
    private let container: ModelContainer
    @State private var model: AppModel

    init() {
        // UI tests start from an empty store that vanishes with the process.
        let inMemory = ProcessInfo.processInfo.arguments.contains("-inMemoryStore")
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-initCloudSchema") {
            do { try CloudSync.initializeSchema() } catch { print("CloudKit schema failed: \(error)") }
        }
        #endif
        do {
            // Automatic: syncs when the app is signed with an iCloud container and
            // stays local when it is not, as in CI (D18).
            container = try ModelContainer(
                for: Routine.self, Product.self, RoutineStep.self, LogEntry.self,
                configurations: ModelConfiguration(
                    isStoredInMemoryOnly: inMemory, cloudKitDatabase: inMemory ? .none : .automatic))
        } catch {
            // Never delete and recreate here: that would erase the user's history.
            fatalError("Could not open the database: \(error)")
        }
        _model = State(initialValue: AppModel(context: container.mainContext))
    }

    var body: some Scene {
        WindowGroup {
            RootView().environment(model)
        }
        .modelContainer(container)
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.screen) {
            TodayView()
                .tabItem { Label("Today", systemImage: "checklist") }
                .tag(AppModel.Screen.today)
            RoutinesView()
                .tabItem { Label("Routines", systemImage: "list.bullet") }
                .tag(AppModel.Screen.routines)
            ProgressScreen()
                .tabItem { Label("Progress", systemImage: "calendar") }
                .tag(AppModel.Screen.progress)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppModel.Screen.settings)
        }
        .tint(.accent)
        .errorAlert()
        .onChange(of: phase, initial: true) {
            if phase == .active { Task { await model.refresh() } }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                .receive(on: RunLoop.main)
        ) { _ in
            Task { await model.refresh() }
        }
    }
}
