import CoreData
import Observation
import SwiftData

/// Reports on iCloud sync (D18). SwiftData does the syncing itself, through Core
/// Data's CloudKit container, whose notifications are the only view into it.
@MainActor
@Observable
final class CloudSync {
    enum Status: Equatable {
        /// Nothing heard yet, which is also what a build without iCloud shows.
        case unknown
        case synced(Date)
        case failing
    }

    private(set) var status = Status.unknown
    /// Changes from another device have been saved here.
    @ObservationIgnored var onImport: (() -> Void)?
    @ObservationIgnored private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                as? NSPersistentCloudKitContainer.Event, let end = event.endDate
            else { return }
            let succeeded = event.succeeded
            let isImport = event.type == .import
            MainActor.assumeIsolated {
                self?.status = succeeded ? .synced(end) : .failing
                if succeeded, isImport { self?.onImport?() }
            }
        }
    }

    #if DEBUG
    /// Writes the full schema to CloudKit's development environment. Ordinary
    /// syncing only creates fields it has seen a value for, so an optional one
    /// nobody has used would be missing once the schema is deployed. Run it with
    /// the `-initCloudSchema` launch argument; see ios/README.md.
    static func initializeSchema() throws {
        guard let bundle = Bundle.main.bundleIdentifier,
            let model = NSManagedObjectModel.makeManagedObjectModel(for: [
                Routine.self, Product.self, RoutineStep.self, LogEntry.self,
            ])
        else { return }
        // A throwaway store, so this never touches the user's data.
        let url = URL.temporaryDirectory.appending(path: "schema-\(UUID().uuidString).store")
        let description = NSPersistentStoreDescription(url: url)
        description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(
            containerIdentifier: "iCloud.\(bundle)")
        description.shouldAddStoreAsynchronously = false
        let container = NSPersistentCloudKitContainer(name: "Schema", managedObjectModel: model)
        container.persistentStoreDescriptions = [description]
        var failure: Error?
        container.loadPersistentStores { failure = $1 }
        if let failure { throw failure }
        try container.initializeCloudKitSchema()
        print("CloudKit schema initialized")
    }
    #endif
}
