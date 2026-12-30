import Foundation

@MainActor
enum AutomaticBackups {
    static let interval: TimeInterval = 20 * 60 * 60
    private static var isRunning = false

    static func isEnabled(_ location: BackupLocation, settings: AppSettings = .shared) -> Bool {
        switch location {
        case .device: settings.automaticDeviceBackups
        case .iCloudDrive: settings.automaticICloudBackups
        }
    }

    static func setEnabled(_ enabled: Bool, for location: BackupLocation, settings: AppSettings = .shared) {
        switch location {
        case .device: settings.automaticDeviceBackups = enabled
        case .iCloudDrive: settings.automaticICloudBackups = enabled
        }
    }

    static func runIfDue(deps: AppDependencies, settings: AppSettings = .shared) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }

        let locations = BackupLocation.allCases.filter { isEnabled($0, settings: settings) }
        let now = deps.clock.now
        let interval = interval
        let due = await Task.detached(priority: .background) {
            locations.compactMap { location -> BackupLibrary? in
                guard let directory = location.directory() else { return nil }
                let library = BackupLibrary(directory: directory)
                let newest = (try? library.files())?.first(where: \.isAutomatic)?.createdAt
                return newest.map { now.timeIntervalSince($0) < interval } == true ? nil : library
            }
        }.value
        // An empty install must not rotate out the backups a previous device left in iCloud Drive.
        guard !due.isEmpty, let archive = try? await deps.makeBackupArchive(), !archive.transactions.isEmpty else {
            return
        }
        await Task.detached(priority: .background) {
            guard let data = try? archive.encoded() else { return }
            for library in due {
                guard (try? library.save(data, createdAt: archive.createdAt, automatic: true)) != nil else { continue }
                try? library.pruneAutomatic()
            }
        }.value
    }
}
