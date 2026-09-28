import Foundation

struct FavoriteSyncDocument: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    var schemaVersion = currentSchemaVersion
    var updatedAt: Date
    var items: [ClipItem]
    var categories: [ClipCategory]
}

struct SettingsSyncDocument: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    var schemaVersion = currentSchemaVersion
    var updatedAt: Date
    var launchOnLogin: Bool
    var showInMenuBar: Bool
    var soundEnabled: Bool
    var pasteToActiveApp: Bool
    var plainTextOnly: Bool
    var shortcutKeyCode: UInt16
    var shortcutModifiers: UInt
}

enum ICloudSyncStatus: Equatable, Sendable {
    case preparing
    case active
    case unavailable
    case failed(String)

    var title: String {
        switch self {
        case .preparing: return "iCloud 正在连接…"
        case .active: return "iCloud 收藏与设置已同步"
        case .unavailable: return "iCloud 不可用，已使用本机数据"
        case .failed(let message): return "iCloud 同步失败：\(message)"
        }
    }

    var symbol: String {
        switch self {
        case .active: return "checkmark.icloud.fill"
        case .preparing: return "icloud"
        case .unavailable, .failed: return "exclamationmark.icloud.fill"
        }
    }
}

actor ICloudDocumentsSync {
    static let containerIdentifier = "iCloud.cn.zxm.lobsterclipboard"

    typealias ContainerURLProvider = @Sendable () -> URL?
    typealias FavoritesReceiver = @Sendable (FavoriteSyncDocument) -> Void
    typealias SettingsReceiver = @Sendable (SettingsSyncDocument) -> Void
    typealias StatusReceiver = @Sendable (ICloudSyncStatus) -> Void

    private let containerURLProvider: ContainerURLProvider
    private let pollingNanoseconds: UInt64
    private var rootURL: URL?
    private var lastFavoritesData: Data?
    private var lastSettingsData: Data?
    private var latestFavoritesUpdatedAt: Date?
    private var latestSettingsUpdatedAt: Date?
    private var pendingFavorites: FavoriteSyncDocument?
    private var pendingSettings: SettingsSyncDocument?
    private var favoritesReceiver: FavoritesReceiver?
    private var settingsReceiver: SettingsReceiver?
    private var statusReceiver: StatusReceiver?
    private var pollingTask: Task<Void, Never>?

    init(
        pollingInterval: TimeInterval = 5,
        containerURLProvider: @escaping ContainerURLProvider = {
            FileManager.default.url(forUbiquityContainerIdentifier: ICloudDocumentsSync.containerIdentifier)
        }
    ) {
        self.containerURLProvider = containerURLProvider
        pollingNanoseconds = UInt64(max(1, pollingInterval) * 1_000_000_000)
    }

    func start(
        initialFavorites: FavoriteSyncDocument,
        initialSettings: SettingsSyncDocument,
        onFavorites: @escaping FavoritesReceiver,
        onSettings: @escaping SettingsReceiver,
        onStatus: @escaping StatusReceiver
    ) {
        favoritesReceiver = onFavorites
        settingsReceiver = onSettings
        statusReceiver = onStatus
        pendingFavorites = initialFavorites
        pendingSettings = initialSettings
        onStatus(.preparing)
        startPolling()
        connectIfPossible()
    }

    private func connectIfPossible() {
        guard rootURL == nil else { return }
        guard let containerURL = containerURLProvider() else {
            statusReceiver?(.unavailable)
            return
        }
        do {
            let documents = containerURL
                .appendingPathComponent("Documents", isDirectory: true)
                .appendingPathComponent("PastePro", isDirectory: true)
            try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
            rootURL = documents
            if let initialFavorites = pendingFavorites { try loadOrSeedFavorites(initialFavorites) }
            if let initialSettings = pendingSettings { try loadOrSeedSettings(initialSettings) }
            statusReceiver?(.active)
        } catch {
            rootURL = nil
            statusReceiver?(.failed(error.localizedDescription))
        }
    }

    func stop() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    func saveFavorites(_ document: FavoriteSyncDocument) {
        pendingFavorites = document
        latestFavoritesUpdatedAt = document.updatedAt
        guard let url = favoritesURL else { return }
        do {
            lastFavoritesData = try write(document, to: url)
            statusReceiver?(.active)
        } catch {
            statusReceiver?(.failed(error.localizedDescription))
        }
    }

    func saveSettings(_ document: SettingsSyncDocument) {
        pendingSettings = document
        latestSettingsUpdatedAt = document.updatedAt
        guard let url = settingsURL else { return }
        do {
            lastSettingsData = try write(document, to: url)
            statusReceiver?(.active)
        } catch {
            statusReceiver?(.failed(error.localizedDescription))
        }
    }

    func refreshNow() {
        if rootURL == nil {
            connectIfPossible()
            return
        }
        do {
            try refreshFavorites()
            try refreshSettings()
        } catch {
            statusReceiver?(.failed(error.localizedDescription))
        }
    }

    private var favoritesURL: URL? { rootURL?.appendingPathComponent("favorites.json") }
    private var settingsURL: URL? { rootURL?.appendingPathComponent("settings.json") }

    private func loadOrSeedFavorites(_ initial: FavoriteSyncDocument) throws {
        guard let url = favoritesURL else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            let (document, data): (FavoriteSyncDocument, Data) = try read(from: url)
            lastFavoritesData = data
            pendingFavorites = document
            latestFavoritesUpdatedAt = document.updatedAt
            favoritesReceiver?(document)
        } else {
            lastFavoritesData = try write(initial, to: url)
            latestFavoritesUpdatedAt = initial.updatedAt
        }
    }

    private func loadOrSeedSettings(_ initial: SettingsSyncDocument) throws {
        guard let url = settingsURL else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            let (document, data): (SettingsSyncDocument, Data) = try read(from: url)
            lastSettingsData = data
            pendingSettings = document
            latestSettingsUpdatedAt = document.updatedAt
            settingsReceiver?(document)
        } else {
            lastSettingsData = try write(initial, to: url)
            latestSettingsUpdatedAt = initial.updatedAt
        }
    }

    private func refreshFavorites() throws {
        guard let url = favoritesURL, FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        let data = try coordinatedRead(from: url)
        guard data != lastFavoritesData else { return }
        let document = try decoder.decode(FavoriteSyncDocument.self, from: data)
        guard document.schemaVersion == FavoriteSyncDocument.currentSchemaVersion else { throw SyncError.unsupportedFavoritesSchema }
        lastFavoritesData = data
        if let latestFavoritesUpdatedAt, document.updatedAt <= latestFavoritesUpdatedAt {
            if let pendingFavorites, pendingFavorites.updatedAt == latestFavoritesUpdatedAt {
                lastFavoritesData = try write(pendingFavorites, to: url)
            }
            return
        }
        latestFavoritesUpdatedAt = document.updatedAt
        pendingFavorites = document
        favoritesReceiver?(document)
        statusReceiver?(.active)
    }

    private func refreshSettings() throws {
        guard let url = settingsURL, FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        let data = try coordinatedRead(from: url)
        guard data != lastSettingsData else { return }
        let document = try decoder.decode(SettingsSyncDocument.self, from: data)
        guard document.schemaVersion == SettingsSyncDocument.currentSchemaVersion else { throw SyncError.unsupportedSettingsSchema }
        lastSettingsData = data
        if let latestSettingsUpdatedAt, document.updatedAt <= latestSettingsUpdatedAt {
            if let pendingSettings, pendingSettings.updatedAt == latestSettingsUpdatedAt {
                lastSettingsData = try write(pendingSettings, to: url)
            }
            return
        }
        latestSettingsUpdatedAt = document.updatedAt
        pendingSettings = document
        settingsReceiver?(document)
        statusReceiver?(.active)
    }

    private func startPolling() {
        pollingTask?.cancel()
        let interval = pollingNanoseconds
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: interval)
                guard !Task.isCancelled else { return }
                await self?.refreshNow()
            }
        }
    }

    private var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }

    private var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws -> Data {
        let data = try encoder.encode(value)
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var writeError: Error?
        coordinator.coordinate(writingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
            do { try data.write(to: coordinatedURL, options: .atomic) }
            catch { writeError = error }
        }
        if let coordinationError { throw coordinationError }
        if let writeError { throw writeError }
        return data
    }

    private func read<T: Decodable>(from url: URL) throws -> (T, Data) {
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        let data = try coordinatedRead(from: url)
        let value = try decoder.decode(T.self, from: data)
        return (value, data)
    }

    private func coordinatedRead(from url: URL) throws -> Data {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var readResult: Result<Data, Error>?
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
            readResult = Result { try Data(contentsOf: coordinatedURL) }
        }
        if let coordinationError { throw coordinationError }
        guard let readResult else { throw SyncError.fileCoordinationFailed }
        return try readResult.get()
    }

    private enum SyncError: LocalizedError {
        case unsupportedFavoritesSchema
        case unsupportedSettingsSchema
        case fileCoordinationFailed

        var errorDescription: String? {
            switch self {
            case .unsupportedFavoritesSchema: return "收藏文件版本过新"
            case .unsupportedSettingsSchema: return "设置文件版本过新"
            case .fileCoordinationFailed: return "iCloud 文件协调失败"
            }
        }
    }
}
