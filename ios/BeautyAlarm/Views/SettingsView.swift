import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Query(sort: \Product.name) private var products: [Product]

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
                    Text("Everything stays on this iPhone and your Apple Watch. It is part of your device backup, and deleting the app deletes it.")
                }
                .listRowBackground(Color.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Color.page)
            .navigationTitle("Settings")
        }
    }
}
