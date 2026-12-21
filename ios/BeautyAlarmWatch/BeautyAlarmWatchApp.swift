import SwiftUI

@main
struct BeautyAlarmWatchApp: App {
    @State private var model = WatchModel()

    var body: some Scene {
        WindowGroup { WatchTodayView().environment(model) }
    }
}
