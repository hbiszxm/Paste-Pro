import Foundation

final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    func set(_ value: Value) { lock.lock(); stored = value; lock.unlock() }
    func get() -> Value { lock.lock(); defer { lock.unlock() }; return stored }
}

@main
struct ICloudDocumentsSyncTests {
    private static var checks = 0

    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("paste-pro-icloud-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let category = ClipCategory(name: "常用", color: .orange)
        let item = ClipItem(kind: .text, text: "需要同步", isFavorite: true, categoryIDs: [category.id])
        let favorites = FavoriteSyncDocument(updatedAt: Date(timeIntervalSince1970: 100), items: [item], categories: [category])
        let settings = SettingsSyncDocument(
            updatedAt: Date(timeIntervalSince1970: 100),
            launchOnLogin: true,
            showInMenuBar: false,
            soundEnabled: true,
            pasteToActiveApp: true,
            plainTextOnly: false,
            shortcutKeyCode: 9,
            shortcutModifiers: 1
        )
        let receivedFavorites = LockedBox<FavoriteSyncDocument?>(nil)
        let receivedSettings = LockedBox<SettingsSyncDocument?>(nil)
        let receivedStatus = LockedBox<ICloudSyncStatus?>(nil)
        let sync = ICloudDocumentsSync(pollingInterval: 60, containerURLProvider: { root })
        await sync.start(
            initialFavorites: favorites,
            initialSettings: settings,
            onFavorites: { receivedFavorites.set($0) },
            onSettings: { receivedSettings.set($0) },
            onStatus: { receivedStatus.set($0) }
        )

        let documents = root.appendingPathComponent("Documents/PastePro", isDirectory: true)
        let favoritesURL = documents.appendingPathComponent("favorites.json")
        let settingsURL = documents.appendingPathComponent("settings.json")
        expect(FileManager.default.fileExists(atPath: favoritesURL.path), "first launch creates favorites.json")
        expect(FileManager.default.fileExists(atPath: settingsURL.path), "first launch creates settings.json")
        expect(receivedStatus.get() == .active, "available container reports active")
        expect(receivedFavorites.get() == nil && receivedSettings.get() == nil, "new cloud directory seeds local state without echoing it back")

        var remoteFavorites = favorites
        remoteFavorites.updatedAt = Date(timeIntervalSince1970: 200)
        remoteFavorites.items[0].title = "已在其他 Mac 修改"
        try encode(remoteFavorites).write(to: favoritesURL, options: .atomic)
        var remoteSettings = settings
        remoteSettings.updatedAt = Date(timeIntervalSince1970: 200)
        remoteSettings.plainTextOnly = true
        try encode(remoteSettings).write(to: settingsURL, options: .atomic)
        await sync.refreshNow()
        expect(receivedFavorites.get()?.updatedAt == remoteFavorites.updatedAt, "changed favorites file timestamp is delivered")
        expect(receivedFavorites.get()?.items.first?.title == "已在其他 Mac 修改", "changed favorites file content is delivered")
        expect(receivedSettings.get() == remoteSettings, "changed settings file is delivered")

        let localUpdate = FavoriteSyncDocument(updatedAt: Date(timeIntervalSince1970: 300), items: [], categories: [])
        await sync.saveFavorites(localUpdate)
        let saved: FavoriteSyncDocument = try decode(Data(contentsOf: favoritesURL))
        expect(saved == localUpdate, "local favorite changes replace the cloud configuration file")

        var staleRemote = remoteFavorites
        staleRemote.updatedAt = Date(timeIntervalSince1970: 250)
        try encode(staleRemote).write(to: favoritesURL, options: .atomic)
        await sync.refreshNow()
        let restored: FavoriteSyncDocument = try decode(Data(contentsOf: favoritesURL))
        expect(restored == localUpdate, "an older delayed iCloud version cannot overwrite newer local changes")
        await sync.stop()

        let unavailableStatus = LockedBox<ICloudSyncStatus?>(nil)
        let delayedContainer = LockedBox<URL?>(nil)
        let recoveredRoot = root.appendingPathComponent("recovered", isDirectory: true)
        let unavailable = ICloudDocumentsSync(pollingInterval: 60, containerURLProvider: { delayedContainer.get() })
        await unavailable.start(
            initialFavorites: favorites,
            initialSettings: settings,
            onFavorites: { _ in },
            onSettings: { _ in },
            onStatus: { unavailableStatus.set($0) }
        )
        expect(unavailableStatus.get() == .unavailable, "missing iCloud entitlement/account falls back without touching local data")
        delayedContainer.set(recoveredRoot)
        await unavailable.refreshNow()
        expect(unavailableStatus.get() == .active, "sync reconnects when the iCloud container becomes available later")
        expect(FileManager.default.fileExists(atPath: recoveredRoot.appendingPathComponent("Documents/PastePro/favorites.json").path), "reconnect uploads the pending local favorites file")
        await unavailable.stop()
        print("PASS ICloudDocumentsSync: \(checks) checks; isolated temporary iCloud container")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ description: String, file: StaticString = #file, line: UInt = #line) {
        checks += 1
        guard condition() else { fatalError("FAIL \(description)", file: file, line: line) }
    }

    private static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return try encoder.encode(value)
    }

    private static func decode<T: Decodable>(_ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try decoder.decode(T.self, from: data)
    }
}
