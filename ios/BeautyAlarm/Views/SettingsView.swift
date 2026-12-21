import BeautyAlarmCore
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Query(sort: \Product.name) private var products: [Product]
    @State private var picksFile = false
    @State private var imported: ImportResult?

    var body: some View {
        NavigationStack {
            Form {
                Section("Reminders") {
                    switch model.permission {
                    case .notDetermined:
                        Button("Turn on reminders") { Task { await model.requestPermission() } }
                    case .denied:
                        Text("Notifications are off for BeautyAlarm, so no reminders will arrive.")
                        Button("Open Settings") {
                            openURL(URL(string: UIApplication.openNotificationSettingsURLString)!)
                        }
                    default:
                        Text("Reminders are on. Set a time on each routine.")
                    }
                }
                .listRowBackground(Color.surface)

                Section {
                    ForEach(products) { product in
                        Text(product.label)
                    }
                    .onDelete { offsets in
                        for product in offsets.map({ products[$0] }) {
                            model.perform { try $0.delete(product) }
                        }
                    }
                    if products.isEmpty {
                        Text("None yet. Add them while editing a routine.")
                            .foregroundStyle(Color.inkMuted)
                    }
                } header: {
                    Text("Products")
                } footer: {
                    if !products.isEmpty { Text("Swipe to delete one that no routine uses.") }
                }
                .listRowBackground(Color.surface)

                Section("Your data") {
                    Text("Saved on this iPhone and synced to your private iCloud.")
                    switch model.cloud.status {
                    case .unknown:
                        Text("Waiting for iCloud.").foregroundStyle(Color.inkMuted)
                    case .synced(let date):
                        Text("Last synced \(date.formatted(date: .abbreviated, time: .shortened)).")
                            .foregroundStyle(Color.inkMuted)
                    case .failing:
                        Text("iCloud is not syncing. Check your connection, and that you are signed in to iCloud with iCloud Drive on. Your data is still saved here.")
                            .foregroundStyle(Color.danger)
                    }
                    Button("Import from the web app") { picksFile = true }
                }
                .listRowBackground(Color.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Color.page)
            .navigationTitle("Settings")
        }
        .fileImporter(isPresented: $picksFile, allowedContentTypes: [.json]) { result in
            var added: ImportResult?
            let worked = model.perform { store in
                let url = try result.get()
                let isScoped = url.startAccessingSecurityScopedResource()
                defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
                added = try store.importWeb(WebExport(json: Data(contentsOf: url)))
            }
            if worked { imported = added }
        }
        .alert(
            "Import finished",
            isPresented: Binding(get: { imported != nil }, set: { if !$0 { imported = nil } }),
            presenting: imported
        ) { _ in
            // Imported routines may carry reminder times.
            Button("OK") {
                if model.permission == .notDetermined { Task { await model.requestPermission() } }
            }
        } message: {
            Text($0.summary)
        }
    }
}
