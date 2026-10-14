import AppKit
import SwiftUI

enum ClipKind: String, Codable, Hashable, Sendable {
    case text, image, file
    var symbol: String { switch self { case .text: return "text.alignleft"; case .image: return "photo"; case .file: return "doc" } }
    var title: String { switch self { case .text: return "文本"; case .image: return "图片"; case .file: return "文件" } }
}

enum CategoryColor: String, Codable, CaseIterable, Identifiable, Sendable {
    case red, orange, yellow, green, blue, purple, pink, gray
    var id: String { rawValue }
    var title: String {
        switch self { case .red: return "红色"; case .orange: return "橙色"; case .yellow: return "黄色"; case .green: return "绿色"; case .blue: return "蓝色"; case .purple: return "紫色"; case .pink: return "粉色"; case .gray: return "灰色" }
    }
    var color: Color {
        switch self {
        case .red: return Color(red: 0.98, green: 0.32, blue: 0.31)
        case .orange: return Color(red: 1, green: 0.58, blue: 0.04)
        case .yellow: return Color(red: 1, green: 0.75, blue: 0)
        case .green: return Color(red: 0.31, green: 0.79, blue: 0.36)
        case .blue: return Color(red: 0.35, green: 0.65, blue: 0.97)
        case .purple: return Color(red: 0.70, green: 0.36, blue: 0.87)
        case .pink: return Color(red: 1, green: 0.28, blue: 0.47)
        case .gray: return Color(red: 0.55, green: 0.55, blue: 0.57)
        }
    }
}

struct ClipCategory: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var color: CategoryColor = .gray
}

struct ClipItem: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var kind: ClipKind
    var text: String
    var createdAt = Date()
    var isFavorite = false
    var title: String?
    var categoryIDs: Set<UUID> = []
    var imageData: Data?
    var sourceBundleID: String?
    // Read only during migration; new records encode stable category IDs instead.
    fileprivate var legacyCategory: String?

    init(id: UUID = UUID(), kind: ClipKind, text: String, createdAt: Date = Date(), isFavorite: Bool = false, title: String? = nil, categoryIDs: Set<UUID> = [], imageData: Data? = nil, sourceBundleID: String? = nil) {
        self.id = id; self.kind = kind; self.text = text; self.createdAt = createdAt
        self.isFavorite = isFavorite; self.title = title; self.categoryIDs = categoryIDs
        self.imageData = imageData; self.sourceBundleID = sourceBundleID
    }

    private enum CodingKeys: String, CodingKey { case id, kind, text, createdAt, isFavorite, title, categoryIDs, imageData, sourceBundleID, category }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        kind = try values.decode(ClipKind.self, forKey: .kind)
        text = try values.decode(String.self, forKey: .text)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        isFavorite = try values.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        title = try values.decodeIfPresent(String.self, forKey: .title)
        categoryIDs = try values.decodeIfPresent(Set<UUID>.self, forKey: .categoryIDs) ?? []
        imageData = try values.decodeIfPresent(Data.self, forKey: .imageData)
        sourceBundleID = try values.decodeIfPresent(String.self, forKey: .sourceBundleID)
        legacyCategory = try values.decodeIfPresent(String.self, forKey: .category)
    }
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id); try values.encode(kind, forKey: .kind)
        try values.encode(text, forKey: .text); try values.encode(createdAt, forKey: .createdAt)
        try values.encode(isFavorite, forKey: .isFavorite)
        try values.encodeIfPresent(title, forKey: .title)
        try values.encode(categoryIDs.sorted { $0.uuidString < $1.uuidString }, forKey: .categoryIDs)
        try values.encodeIfPresent(imageData, forKey: .imageData)
        try values.encodeIfPresent(sourceBundleID, forKey: .sourceBundleID)
    }
}

@MainActor
final class ClipboardStore: ObservableObject {
    @Published private(set) var items: [ClipItem] = []
    @Published private(set) var categories: [ClipCategory] = []
    @Published private(set) var lastError: String?
    private var board: NSPasteboard?
    private var lastChangeCount = 0
    private var timer: Timer?
    private let storageURL: URL
    private var storageReadable = true
    var cloudSaveHandler: ((FavoriteSyncDocument) -> Void)?

    init(storageURL: URL? = nil, monitorClipboard: Bool = true) {
        self.storageURL = storageURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LobsterClipboard", isDirectory: true).appendingPathComponent("clips.json")
        load()
        if monitorClipboard {
            board = .general
            lastChangeCount = board?.changeCount ?? 0
            timer = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.captureIfNeeded() }
            }
        }
    }

    func captureIfNeeded() {
        guard storageReadable, let board, board.changeCount != lastChangeCount else { return }
        lastChangeCount = board.changeCount
        let source = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if let data = board.data(forType: .png) ?? board.data(forType: .tiff),
           let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
            add(ClipItem(kind: .image, text: "图片 · \(png.count / 1024) KB", imageData: png, sourceBundleID: source))
        } else if let urls = board.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty {
            add(ClipItem(kind: .file, text: urls.map(\.path).joined(separator: "\n"), sourceBundleID: source))
        } else if let text = board.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            add(ClipItem(kind: .text, text: text, sourceBundleID: source))
        }
    }

    func add(_ item: ClipItem) {
        let key = Self.contentKey(for: item)
        let duplicates = items.filter { Self.contentKey(for: $0) == key }
        var refreshed = item
        if let existing = duplicates.first { refreshed.id = existing.id }
        for duplicate in duplicates {
            refreshed.createdAt = max(refreshed.createdAt, duplicate.createdAt)
            refreshed.isFavorite = refreshed.isFavorite || duplicate.isFavorite
            refreshed.categoryIDs.formUnion(duplicate.categoryIDs)
            if refreshed.title == nil { refreshed.title = duplicate.title }
            if refreshed.sourceBundleID == nil { refreshed.sourceBundleID = duplicate.sourceBundleID }
        }
        var next = items.filter { $0.id != item.id && Self.contentKey(for: $0) != key }
        next.insert(refreshed, at: 0)
        commit(items: Self.limitedHistory(next), categories: categories)
    }

    @discardableResult
    func copy(_ item: ClipItem, plainText: Bool = false, promote: Bool = false) -> Bool {
        guard !plainText || item.kind != .image else { return fail("图片不能以纯文本复制。") }
        guard let board else { lastError = "剪贴板监听未启用。"; return false }
        board.clearContents()
        let copied: Bool
        if item.kind == .image, let data = item.imageData { copied = board.setData(data, forType: .png) }
        else { copied = board.setString(item.text, forType: .string) }
        lastChangeCount = board.changeCount
        if copied, promote {
            // Paste Pro owns this pasteboard change, so the monitor intentionally
            // skips it. Refresh the existing record here instead of inserting a
            // duplicate when an older card is copied or pasted again.
            _ = promoteCopiedItem(item)
        } else {
            lastError = "复制失败，请重试。"
        }
        return copied
    }

    @discardableResult
    func promoteCopiedItem(_ item: ClipItem, at copiedAt: Date = Date()) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else {
            return fail("该剪贴板项目已不存在，无法移到最前。")
        }
        var next = items
        var promoted = next.remove(at: index)
        promoted.createdAt = copiedAt
        next.insert(promoted, at: 0)
        return commit(items: next, categories: categories)
    }

    @discardableResult
    func createCategory(name: String, color: CategoryColor = .gray, pinning itemID: UUID? = nil) -> ClipCategory? {
        guard let name = validatedName(name) else { return nil }
        let category = ClipCategory(name: name, color: color)
        var nextItems = items
        if let itemID {
            guard let index = nextItems.firstIndex(where: { $0.id == itemID }) else {
                lastError = "该剪贴板项目已不存在，未创建分类。"; return nil
            }
            nextItems[index].categoryIDs.insert(category.id)
        }
        return commit(items: nextItems, categories: categories + [category]) ? category : nil
    }

    @discardableResult
    func renameCategory(_ id: UUID, to name: String) -> Bool {
        guard let index = categories.firstIndex(where: { $0.id == id }) else { return fail("分类已不存在。") }
        guard let name = validatedName(name, excluding: id) else { return false }
        var next = categories; next[index].name = name
        return commit(items: items, categories: next)
    }

    @discardableResult
    func setCategoryColor(_ id: UUID, color: CategoryColor) -> Bool {
        guard let index = categories.firstIndex(where: { $0.id == id }) else { return fail("分类已不存在。") }
        var next = categories; next[index].color = color
        return commit(items: items, categories: next)
    }

    @discardableResult
    func deleteCategory(_ id: UUID) -> Bool {
        guard categories.contains(where: { $0.id == id }) else { return fail("分类已不存在。") }
        var next = items
        for index in next.indices { next[index].categoryIDs.remove(id) }
        // Do not trim here: deleting a category must not delete its former contents.
        return commit(items: next, categories: categories.filter { $0.id != id })
    }

    @discardableResult
    func togglePin(_ item: ClipItem, to categoryID: UUID) -> Bool {
        guard categories.contains(where: { $0.id == categoryID }) else { return fail("分类已不存在。") }
        return update(item) {
            if $0.categoryIDs.contains(categoryID) { $0.categoryIDs.remove(categoryID) }
            else { $0.categoryIDs.insert(categoryID) }
        }
    }

    @discardableResult
    func renameItem(_ item: ClipItem, to name: String) -> Bool {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return update(item) { $0.title = title.isEmpty ? nil : title }
    }

    @discardableResult
    func toggleFavorite(_ item: ClipItem) -> Bool { update(item) { $0.isFavorite.toggle() } }
    func delete(_ item: ClipItem) { commit(items: items.filter { $0.id != item.id }, categories: categories) }
    func clearUnstarred() {
        let retained = items.filter { $0.isFavorite || !$0.categoryIDs.isEmpty }
        guard retained.count != items.count else { return }
        guard storageReadable else {
            lastError = "历史记录读取失败，已取消清理以保护原文件。"; return
        }
        do {
            let backup = storageURL.appendingPathExtension("pre-clear-\(UUID().uuidString).backup")
            try FileManager.default.copyItem(at: storageURL, to: backup)
        } catch {
            lastError = "无法备份历史，已取消清理：\(error.localizedDescription)"; return
        }
        commit(items: retained, categories: categories)
    }

    func filteredItems(categoryID: UUID? = nil, query: String = "") -> [ClipItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            (categoryID == nil || item.categoryIDs.contains(categoryID!)) &&
            (term.isEmpty || item.text.localizedCaseInsensitiveContains(term) || (item.title?.localizedCaseInsensitiveContains(term) ?? false))
        }
    }

    func favoriteSyncDocument(updatedAt: Date = Date()) -> FavoriteSyncDocument {
        FavoriteSyncDocument(updatedAt: updatedAt, items: Self.protectedItems(items), categories: categories)
    }

    @discardableResult
    func applyFavoriteSyncDocument(_ document: FavoriteSyncDocument) -> Bool {
        guard document.schemaVersion == FavoriteSyncDocument.currentSchemaVersion else {
            return fail("iCloud 收藏文件版本过新，请更新 Paste Pro。")
        }

        let categoryIDs = Set(document.categories.map(\.id))
        var remoteByID: [UUID: ClipItem] = [:]
        for var item in document.items {
            item.categoryIDs.formIntersection(categoryIDs)
            guard item.isFavorite || !item.categoryIDs.isEmpty else { continue }
            remoteByID[item.id] = item
        }

        var merged: [ClipItem] = []
        for local in items {
            if let remote = remoteByID.removeValue(forKey: local.id) {
                merged.append(remote)
            } else if local.isFavorite || !local.categoryIDs.isEmpty {
                // The cloud file is the source of truth for protected state. Keep
                // the local clipboard entry, but remove protection deleted on
                // another Mac instead of deleting the local history item.
                var ordinary = local
                ordinary.isFavorite = false
                ordinary.categoryIDs = []
                merged.append(ordinary)
            } else {
                merged.append(local)
            }
        }

        let existingIDs = Set(merged.map(\.id))
        let newRemoteItems = document.items.compactMap { item -> ClipItem? in
            guard !existingIDs.contains(item.id), let remote = remoteByID[item.id] else { return nil }
            return remote
        }
        return commit(
            items: Self.limitedHistory(newRemoteItems + merged),
            categories: document.categories,
            publishToCloud: false
        )
    }

    private func validatedName(_ input: String, excluding id: UUID? = nil) -> String? {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { lastError = "请输入分类名称。"; return nil }
        guard !categories.contains(where: { $0.id != id && Self.nameKey($0.name) == Self.nameKey(name) }) else {
            lastError = "已存在同名分类，请换一个名称。"; return nil
        }
        return name
    }

    private static func nameKey(_ name: String) -> String { name.precomposedStringWithCanonicalMapping.lowercased() }
    private struct ContentKey: Hashable {
        var kind: ClipKind
        var text: String
        var imageData: Data?
    }
    private static func contentKey(for item: ClipItem) -> ContentKey {
        // Image bytes are the content identity; the generated size label may
        // differ after pasteboard format conversion without making a new image.
        if item.kind == .image, let data = item.imageData {
            return ContentKey(kind: .image, text: "", imageData: data)
        }
        return ContentKey(kind: item.kind, text: item.text, imageData: nil)
    }
    private static func deduplicatedHistory(_ records: [ClipItem]) -> [ClipItem] {
        var result: [ClipItem] = []
        var indexes: [ContentKey: Int] = [:]
        for record in records {
            let key = contentKey(for: record)
            if let index = indexes[key] {
                var kept = result[index]
                kept.createdAt = max(kept.createdAt, record.createdAt)
                kept.isFavorite = kept.isFavorite || record.isFavorite
                kept.categoryIDs.formUnion(record.categoryIDs)
                if kept.title == nil { kept.title = record.title }
                if kept.sourceBundleID == nil { kept.sourceBundleID = record.sourceBundleID }
                result[index] = kept
            } else {
                indexes[key] = result.count
                result.append(record)
            }
        }
        return result
    }
    private static func limitedHistory(_ records: [ClipItem]) -> [ClipItem] {
        var ordinary = 0
        return records.filter {
            if $0.isFavorite || !$0.categoryIDs.isEmpty { return true }
            ordinary += 1; return ordinary <= 300
        }
    }
    private static func protectedItems(_ records: [ClipItem]) -> [ClipItem] {
        records.filter { $0.isFavorite || !$0.categoryIDs.isEmpty }
    }
    private func update(_ item: ClipItem, _ action: (inout ClipItem) -> Void) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return fail("该剪贴板项目已不存在。") }
        var next = items; action(&next[index])
        return commit(items: next, categories: categories)
    }
    private func fail(_ message: String) -> Bool { lastError = message; return false }

    @discardableResult
    private func commit(items nextItems: [ClipItem], categories nextCategories: [ClipCategory], publishToCloud: Bool = true) -> Bool {
        guard storageReadable else { return fail("历史记录读取失败，已暂停保存以保护原文件。") }
        do {
            let normalizedItems = Self.deduplicatedHistory(nextItems)
            let cloudContentChanged = nextCategories != categories || Self.protectedItems(normalizedItems) != Self.protectedItems(items)
            try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let record = SavedData(schemaVersion: 2, items: normalizedItems, categories: nextCategories)
            try JSONEncoder().encode(record).write(to: storageURL, options: .atomic)
            items = normalizedItems; categories = nextCategories; lastError = nil
            if publishToCloud, cloudContentChanged {
                cloudSaveHandler?(favoriteSyncDocument())
            }
            return true
        } catch { return fail("保存失败：\(error.localizedDescription)") }
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        do {
            let data = try Data(contentsOf: storageURL)
            let header = try JSONDecoder().decode(RecordHeader.self, from: data)
            if let version = header.schemaVersion {
                guard version == 2 else { throw StoreError.unsupportedVersion }
                let saved = try JSONDecoder().decode(SavedData.self, from: data)
                items = saved.items; categories = saved.categories
                let normalized = Self.limitedHistory(Self.deduplicatedHistory(saved.items))
                if normalized != saved.items, !commit(items: normalized, categories: saved.categories) {
                    storageReadable = false
                }
            } else {
                let legacy = try JSONDecoder().decode(LegacyData.self, from: data)
                var migratedCategories: [ClipCategory] = []
                var names: [String: UUID] = [:]
                func register(_ input: String) -> UUID? {
                    let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty, name != "未分类" else { return nil }
                    let key = Self.nameKey(name)
                    if let id = names[key] { return id }
                    let category = ClipCategory(name: name)
                    migratedCategories.append(category); names[key] = category.id
                    return category.id
                }
                for name in legacy.categories { _ = register(name) }
                var migratedItems = legacy.items
                for index in migratedItems.indices {
                    if let name = migratedItems[index].legacyCategory, let id = register(name) { migratedItems[index].categoryIDs.insert(id) }
                    migratedItems[index].legacyCategory = nil
                }
                // Back up the exact original bytes before the first schema rewrite.
                var backup = storageURL.appendingPathExtension("pre-categories-v2.backup")
                if FileManager.default.fileExists(atPath: backup.path) {
                    backup = storageURL.appendingPathExtension("pre-categories-v2.\(UUID().uuidString).backup")
                }
                try FileManager.default.copyItem(at: storageURL, to: backup)
                items = migratedItems; categories = migratedCategories
                if !commit(items: migratedItems, categories: migratedCategories) { storageReadable = false }
            }
        } catch {
            storageReadable = false
            lastError = "历史记录读取失败，原文件未修改：\(error.localizedDescription)"
        }
    }

    private struct RecordHeader: Decodable { var schemaVersion: Int? }
    private struct SavedData: Codable { var schemaVersion: Int; var items: [ClipItem]; var categories: [ClipCategory] }
    private struct LegacyData: Decodable { var items: [ClipItem]; var categories: [String] }
    private enum StoreError: LocalizedError {
        case unsupportedVersion
        var errorDescription: String? { "不支持此历史记录版本，请使用较新版本的软件。" }
    }
}
