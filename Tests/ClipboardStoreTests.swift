import AppKit
import Foundation

@main
struct ClipboardStoreTests {
    private static var checks = 0
    @MainActor
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lobster-store-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try migration(in: directory)
        try categoryLifecycle(in: directory)
        try atomicCategoryCreation(in: directory)
        try copiedItemPromotion(in: directory)
        try duplicateContentDeduplication(in: directory)
        try protectedHistory(in: directory)
        try recoverableBulkClear(in: directory)
        try persistenceFailures(in: directory)
        try favoriteDocumentSync(in: directory)
        print("PASS ClipboardStore: \(checks) checks; isolated temporary storage, no real clipboard access")
    }

    @MainActor
    private static func duplicateContentDeduplication(in directory: URL) throws {
        let url = directory.appendingPathComponent("deduplication/clips.json")
        let store = ClipboardStore(storageURL: url, monitorClipboard: false)
        let category = store.createCategory(name: "重复合并", color: .green)!
        let original = ClipItem(kind: .text, text: "相同文本", createdAt: Date(timeIntervalSince1970: 100),
                                isFavorite: true, title: "保留名称", categoryIDs: [category.id],
                                sourceBundleID: "com.example.old")
        let separator = ClipItem(kind: .text, text: "中间内容", createdAt: Date(timeIntervalSince1970: 200))
        store.add(original); store.add(separator)
        let repeated = ClipItem(kind: .text, text: "相同文本", createdAt: Date(timeIntervalSince1970: 300),
                                sourceBundleID: "com.example.new")
        store.add(repeated)
        expect(store.items.count == 2, "non-adjacent repeated text has one card")
        expect(store.items.map(\.text) == ["相同文本", "中间内容"], "repeated text moves its existing card to the front")
        expect(store.items[0].id == original.id && store.items[0].createdAt == repeated.createdAt,
               "repeated text keeps stable identity and refreshes copy time")
        expect(store.items[0].isFavorite && store.items[0].title == "保留名称" &&
               store.items[0].categoryIDs == [category.id] && store.items[0].sourceBundleID == "com.example.new",
               "deduplication keeps metadata while recording the latest source")

        let firstImage = ClipItem(kind: .image, text: "图片 · 1 KB", imageData: Data([1, 2, 3]))
        let repeatedImage = ClipItem(kind: .image, text: "图片 · 2 KB", imageData: Data([1, 2, 3]))
        let distinctImage = ClipItem(kind: .image, text: "图片 · 1 KB", imageData: Data([3, 2, 1]))
        store.add(firstImage); store.add(repeatedImage); store.add(distinctImage)
        expect(store.items.filter { $0.kind == .image }.count == 2,
               "identical image bytes deduplicate despite generated label while different bytes remain")

        let rawURL = directory.appendingPathComponent("deduplication-on-load/clips.json")
        try FileManager.default.createDirectory(at: rawURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let olderDuplicate = ClipItem(kind: .text, text: "历史重复", createdAt: Date(timeIntervalSince1970: 400),
                                      isFavorite: true, categoryIDs: [category.id])
        let newerDuplicate = ClipItem(kind: .text, text: "历史重复", createdAt: Date(timeIntervalSince1970: 500),
                                      title: "新记录")
        try JSONEncoder().encode(TestSavedData(schemaVersion: 2,
                                              items: [newerDuplicate, separator, olderDuplicate],
                                              categories: [category])).write(to: rawURL, options: .atomic)
        let loaded = ClipboardStore(storageURL: rawURL, monitorClipboard: false)
        expect(loaded.items.count == 2 && loaded.items[0].id == newerDuplicate.id,
               "existing saved duplicates collapse automatically on upgrade")
        expect(loaded.items[0].isFavorite && loaded.items[0].categoryIDs == [category.id] &&
               loaded.items[0].title == "新记录",
               "upgrade deduplication merges protected metadata")
        let loadedAgain = ClipboardStore(storageURL: rawURL, monitorClipboard: false)
        expect(loadedAgain.items == loaded.items, "cleaned history is persisted without duplicate cards")
    }

    @MainActor
    private static func copiedItemPromotion(in directory: URL) throws {
        let url = directory.appendingPathComponent("promotion/clips.json")
        let store = ClipboardStore(storageURL: url, monitorClipboard: false)
        let category = store.createCategory(name: "保留分类", color: .purple)!
        let oldest = ClipItem(kind: .text, text: "最旧内容", createdAt: Date(timeIntervalSince1970: 100),
                              isFavorite: true, title: "已命名", categoryIDs: [category.id],
                              sourceBundleID: "com.example.original")
        let middle = ClipItem(kind: .text, text: "中间内容", createdAt: Date(timeIntervalSince1970: 200))
        let newest = ClipItem(kind: .text, text: "最新内容", createdAt: Date(timeIntervalSince1970: 300))
        store.add(oldest); store.add(middle); store.add(newest)
        let copiedAt = Date(timeIntervalSince1970: 999)

        expect(store.promoteCopiedItem(oldest, at: copiedAt), "copied older item is promoted")
        expect(store.items.map(\.id) == [oldest.id, newest.id, middle.id],
               "promotion moves one existing item to the front without duplicating it")
        expect(store.items[0].createdAt == copiedAt, "promotion refreshes the copied time")
        expect(store.items[0].isFavorite && store.items[0].title == "已命名" &&
               store.items[0].categoryIDs == [category.id] &&
               store.items[0].sourceBundleID == "com.example.original",
               "promotion preserves favorite, name, category, and original source")
        let reloaded = ClipboardStore(storageURL: url, monitorClipboard: false)
        expect(reloaded.items == store.items, "promoted order and refreshed time persist")
        expect(!store.promoteCopiedItem(ClipItem(kind: .text, text: "不存在"), at: copiedAt),
               "stale missing item cannot reorder another record")
        expect(store.items == reloaded.items, "failed stale promotion leaves history unchanged")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ description: String, file: StaticString = #file, line: UInt = #line) {
        checks += 1
        guard condition() else { fatalError("FAIL \(description)", file: file, line: line) }
    }

    @MainActor
    private static func migration(in directory: URL) throws {
        let url = directory.appendingPathComponent("legacy/clips.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let workID = UUID(), favoriteID = UUID(), orphanID = UUID()
        let old = LegacyRecord(items: [
            LegacyItem(id: workID, text: "旧工作内容", category: "工作"),
            LegacyItem(id: favoriteID, text: "旧收藏", isFavorite: true),
            LegacyItem(id: orphanID, text: "旧自定义固定", category: "21")
        ], categories: ["未分类", "常用", " 工作 ", "素材", "工作"])
        let bytes = try JSONEncoder().encode(old)
        try bytes.write(to: url)
        let store = ClipboardStore(storageURL: url, monitorClipboard: false)
        expect(store.lastError == nil, "migration succeeds")
        expect(store.items.count == 3, "migration preserves every item")
        expect(store.categories.map(\.name) == ["常用", "工作", "素材", "21"], "migration trims, deduplicates, ignores unclassified, recovers item-only category")
        let work = store.categories.first { $0.name == "工作" }!
        let custom = store.categories.first { $0.name == "21" }!
        expect(store.filteredItems(categoryID: work.id).map(\.id) == [workID], "legacy category is a pin")
        expect(store.filteredItems(categoryID: custom.id).map(\.id) == [orphanID], "item-only category is a pin")
        expect(store.items.first { $0.id == favoriteID }?.isFavorite == true, "legacy favorites remain favorites")
        let backup = try Data(contentsOf: url.appendingPathExtension("pre-categories-v2.backup"))
        expect(backup == bytes, "migration backs up byte-exact original")
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        expect(saved["schemaVersion"] as? Int == 2, "new schema version written")
        let savedItems = saved["items"] as! [[String: Any]]
        expect(savedItems.allSatisfy { $0["category"] == nil && $0["categoryIDs"] != nil }, "new schema writes IDs, not legacy category strings")
        let reloaded = ClipboardStore(storageURL: url, monitorClipboard: false)
        expect(reloaded.categories == store.categories, "category IDs remain stable across restart")
        expect(reloaded.items == store.items, "migrated items survive restart")
        let backups = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path).filter { $0.hasSuffix(".backup") }
        expect(backups.count == 1, "new schema reload does not repeat migration")
        store.clearUnstarred()
        expect(store.items.count == 3, "clear history protects migrated favorites and pins")
    }

    @MainActor
    private static func categoryLifecycle(in directory: URL) throws {
        let url = directory.appendingPathComponent("lifecycle/clips.json")
        let store = ClipboardStore(storageURL: url, monitorClipboard: false)
        store.captureIfNeeded()
        expect(store.items.isEmpty && !FileManager.default.fileExists(atPath: url.path), "disabled monitor neither captures nor writes")
        expect(store.createCategory(name: " \n ") == nil && store.lastError != nil, "blank names fail visibly")
        let work = store.createCategory(name: " 工作 \n", color: .purple)!
        let notes = store.createCategory(name: "Notes", color: .yellow)!
        expect(work.name == "工作" && work.color == .purple, "create trims and sets color")
        expect(store.createCategory(name: "工作") == nil && store.lastError != nil, "duplicate names rejected")
        expect(store.createCategory(name: " notes ") == nil, "case-insensitive duplicate rejected")
        expect(!store.renameCategory(work.id, to: "Notes"), "rename duplicate rejected")
        expect(!store.renameCategory(work.id, to: "\n"), "rename blank rejected")
        expect(store.renameCategory(work.id, to: "项目"), "category rename succeeds")
        expect(store.setCategoryColor(work.id, color: .blue), "category color succeeds")
        let item = ClipItem(kind: .text, text: "正文 marker")
        store.add(item)
        expect(store.togglePin(item, to: work.id), "first pin succeeds")
        expect(store.togglePin(item, to: notes.id), "same item pins to second category using stale snapshot")
        expect(store.items[0].categoryIDs == [work.id, notes.id], "both category memberships retained")
        expect(store.filteredItems().count == 1, "pinned item stays in full history")
        expect(store.filteredItems(categoryID: work.id).count == 1 && store.filteredItems(categoryID: notes.id).count == 1, "both category filters show item")
        expect(store.renameItem(item, to: "  有用内容 \n"), "rename stale item by ID")
        expect(store.toggleFavorite(item), "favorite stale item by ID")
        expect(store.items[0].title == "有用内容" && store.items[0].isFavorite && store.items[0].categoryIDs.count == 2, "ID updates preserve prior mutations")
        expect(store.filteredItems(query: "有用").count == 1 && store.filteredItems(query: "MARKER").count == 1, "search finds name and body")
        expect(store.filteredItems(categoryID: work.id, query: "absent").isEmpty, "category plus search filters correctly")
        let reloaded = ClipboardStore(storageURL: url, monitorClipboard: false)
        expect(reloaded.categories.first { $0.id == work.id }?.name == "项目", "renamed category persists")
        expect(reloaded.categories.first { $0.id == work.id }?.color == .blue, "category color persists")
        expect(reloaded.items == store.items, "pins and item name persist")
        expect(store.togglePin(item, to: work.id), "unpin one category")
        expect(store.filteredItems(categoryID: work.id).isEmpty && store.items[0].categoryIDs == [notes.id], "unpin retains item and other membership")
        expect(store.deleteCategory(notes.id), "delete category succeeds")
        expect(store.items.count == 1 && store.items[0].categoryIDs.isEmpty, "delete category removes references not contents")
        expect(store.items[0].isFavorite, "deleting category retains favorite")
        expect(!store.togglePin(item, to: notes.id), "cannot pin deleted category")
        expect(store.renameItem(item, to: " "), "empty title resets custom name")
        expect(store.items[0].title == nil && store.items[0].text == item.text, "rename does not change copied body")
        store.delete(item)
        expect(store.items.isEmpty, "delete works by ID after changes")
        expect(!store.renameItem(item, to: "gone"), "stale deleted item cannot mutate others")
    }

    @MainActor
    private static func atomicCategoryCreation(in directory: URL) throws {
        let url = directory.appendingPathComponent("atomic/clips.json")
        let store = ClipboardStore(storageURL: url, monitorClipboard: false)
        let item = ClipItem(kind: .text, text: "atomic pin target")
        store.add(item)
        let category = store.createCategory(name: "创建并固定", color: .green, pinning: item.id)
        expect(category != nil, "atomic create and pin succeeds")
        expect(store.items[0].categoryIDs == [category!.id], "atomic creation publishes category membership")
        let reloaded = ClipboardStore(storageURL: url, monitorClipboard: false)
        expect(reloaded.categories == store.categories && reloaded.items == store.items, "atomic creation persists category and pin together")
        let beforeMissingItem = try Data(contentsOf: url)
        expect(store.createCategory(name: "无效项目分类", pinning: UUID()) == nil, "missing pin target prevents category creation")
        expect(store.lastError?.contains("项目已不存在") == true, "missing pin target reports clear error")
        let afterMissingItem = try Data(contentsOf: url)
        expect(afterMissingItem == beforeMissingItem && store.categories.count == 1, "missing target leaves disk and categories unchanged")

        let priorItems = store.items, priorCategories = store.categories
        let preservedURL = url.appendingPathExtension("before-write-failure")
        try FileManager.default.moveItem(at: url, to: preservedURL)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        expect(store.createCategory(name: "不可半创建", color: .red, pinning: item.id) == nil, "atomic creation reports failed disk save")
        expect(store.lastError?.contains("保存失败") == true, "atomic creation save error is visible")
        expect(store.items == priorItems && store.categories == priorCategories, "failed atomic save publishes neither category nor pin")
    }

    @MainActor
    private static func protectedHistory(in directory: URL) throws {
        let url = directory.appendingPathComponent("limit/clips.json")
        let store = ClipboardStore(storageURL: url, monitorClipboard: false)
        let category = store.createCategory(name: "固定")!
        let favorite = ClipItem(kind: .text, text: "old favorite", isFavorite: true)
        let pinned = ClipItem(kind: .text, text: "old pin", categoryIDs: [category.id])
        store.add(favorite); store.add(pinned)
        for number in 0..<310 { store.add(ClipItem(kind: .text, text: "history \(number)")) }
        expect(store.items.count == 302, "history keeps 300 ordinary plus all protected")
        expect(store.items.contains { $0.id == favorite.id } && store.items.contains { $0.id == pinned.id }, "old favorite and pin not evicted")
        expect(!store.items.contains { $0.text == "history 0" }, "old ordinary item evicted")
        expect(store.items.first?.text == "history 309", "history order stays newest first")
        store.add(ClipItem(kind: .text, text: "history 309"))
        expect(store.items.count == 302, "duplicate latest content not reinserted")
        let firstImage = ClipItem(kind: .image, text: "图片 · 1 KB", imageData: Data([1]))
        let secondImage = ClipItem(kind: .image, text: "图片 · 1 KB", imageData: Data([2]))
        store.add(firstImage); store.add(secondImage)
        expect(store.items.prefix(2).map(\.id) == [secondImage.id, firstImage.id], "same-sized different images not treated as duplicates")
        expect(store.deleteCategory(category.id), "remove category with old pin")
        expect(store.items.contains { $0.id == pinned.id }, "delete category does not trim its former content")
        store.togglePin(pinned, to: store.createCategory(name: "重新固定")!.id)
        store.clearUnstarred()
        expect(Set(store.items.map(\.id)) == [favorite.id, pinned.id], "clear unstarred preserves favorites and pins only")
        let reloaded = ClipboardStore(storageURL: url, monitorClipboard: false)
        expect(reloaded.items == store.items, "protected records remain after restart")
    }

    @MainActor
    private static func recoverableBulkClear(in directory: URL) throws {
        let folder = directory.appendingPathComponent("recoverable-clear", isDirectory: true)
        let url = folder.appendingPathComponent("clips.json")
        let store = ClipboardStore(storageURL: url, monitorClipboard: false)
        let category = store.createCategory(name: "备份测试")!
        let favorite = ClipItem(kind: .text, text: "keep favorite", isFavorite: true)
        let pinned = ClipItem(kind: .text, text: "keep pin", categoryIDs: [category.id])
        let ordinary = ClipItem(kind: .text, text: "recoverable ordinary")
        store.add(favorite); store.add(pinned); store.add(ordinary)
        let originalBytes = try Data(contentsOf: url)
        store.clearUnstarred()
        let firstBackups = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("clips.json.pre-clear-") && $0.pathExtension == "backup" }
        expect(firstBackups.count == 1, "bulk clear creates one uniquely named recovery backup")
        let backupBytes = try Data(contentsOf: firstBackups[0])
        expect(backupBytes == originalBytes, "bulk clear backup preserves exact original bytes including removed content")
        expect(Set(store.items.map(\.id)) == [favorite.id, pinned.id], "successful backup allows clearing ordinary records only")
        expect(store.lastError == nil, "successful backed-up clear reports no error")
        store.clearUnstarred()
        let noOpBackups = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("clips.json.pre-clear-") && $0.pathExtension == "backup" }
        expect(noOpBackups == firstBackups, "clear with no candidates creates no additional backup")
        store.add(ClipItem(kind: .text, text: "next ordinary batch"))
        store.clearUnstarred()
        let secondBackups = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("clips.json.pre-clear-") && $0.pathExtension == "backup" }
        expect(secondBackups.count == 2, "each real clear uses a distinct recovery file")
        let preservedFirstBackup = try Data(contentsOf: firstBackups[0])
        expect(preservedFirstBackup == originalBytes, "later clear never overwrites earlier recovery backup")

        store.add(ordinary)
        let beforeFailure = store.items
        let movedURL = url.appendingPathExtension("test-source-moved")
        try FileManager.default.moveItem(at: url, to: movedURL)
        store.clearUnstarred()
        expect(store.items == beforeFailure, "backup failure leaves every in-memory record unchanged")
        expect(store.lastError?.contains("无法备份历史，已取消清理") == true, "backup failure explicitly reports cancelled clear")
        expect(!FileManager.default.fileExists(atPath: url.path), "backup failure does not recreate or overwrite history")

        let emptyURL = directory.appendingPathComponent("never-written-empty.json")
        let empty = ClipboardStore(storageURL: emptyURL, monitorClipboard: false)
        empty.clearUnstarred()
        expect(empty.items.isEmpty && empty.lastError == nil && !FileManager.default.fileExists(atPath: emptyURL.path), "empty clear performs no persistence or backup")
    }

    @MainActor
    private static func persistenceFailures(in directory: URL) throws {
        let corruptURL = directory.appendingPathComponent("corrupt.json")
        let corrupt = Data("{broken-original-record".utf8)
        try corrupt.write(to: corruptURL)
        let broken = ClipboardStore(storageURL: corruptURL, monitorClipboard: false)
        expect(broken.lastError != nil, "corrupt storage error is visible")
        broken.add(ClipItem(kind: .text, text: "must not overwrite"))
        expect(broken.createCategory(name: "cannot save") == nil, "mutations fail on unreadable store")
        let unchangedCorrupt = try Data(contentsOf: corruptURL)
        expect(unchangedCorrupt == corrupt, "corrupt original never overwritten")
        expect(broken.items.isEmpty && broken.categories.isEmpty, "failed persistence not falsely published")
        let futureURL = directory.appendingPathComponent("future.json")
        let future = Data("{\"schemaVersion\":99,\"items\":[],\"categories\":[]}".utf8)
        try future.write(to: futureURL)
        let newer = ClipboardStore(storageURL: futureURL, monitorClipboard: false)
        expect(newer.lastError != nil && newer.createCategory(name: "cannot downgrade") == nil, "future schema not silently downgraded")
        let unchangedFuture = try Data(contentsOf: futureURL)
        expect(unchangedFuture == future, "future schema bytes preserved")
        let failedURL = directory.appendingPathComponent("not-a-file")
        let failed = ClipboardStore(storageURL: failedURL, monitorClipboard: false)
        try FileManager.default.createDirectory(at: failedURL, withIntermediateDirectories: true)
        expect(failed.createCategory(name: "cannot write") == nil && failed.lastError != nil, "write failure is visible")
        expect(failed.categories.isEmpty, "write failure rolls back optimistic changes")
    }

    @MainActor
    private static func favoriteDocumentSync(in directory: URL) throws {
        let url = directory.appendingPathComponent("cloud-merge/clips.json")
        let store = ClipboardStore(storageURL: url, monitorClipboard: false)
        let work = store.createCategory(name: "工作", color: .purple)!
        let favorite = ClipItem(kind: .text, text: "本机收藏", isFavorite: true)
        let pinned = ClipItem(kind: .text, text: "本机固定", categoryIDs: [work.id])
        let ordinary = ClipItem(kind: .text, text: "只在本机的普通历史")
        store.add(favorite); store.add(pinned); store.add(ordinary)

        let exported = store.favoriteSyncDocument(updatedAt: Date(timeIntervalSince1970: 100))
        expect(Set(exported.items.map(\.id)) == [favorite.id, pinned.id], "cloud file exports only favorites and pinned items")
        expect(!exported.items.contains(where: { $0.id == ordinary.id }), "ordinary clipboard history never enters cloud file")
        expect(exported.categories == [work], "cloud file exports category configuration")

        let remoteCategory = ClipCategory(name: "远程", color: .blue)
        let remoteItem = ClipItem(kind: .text, text: "其他 Mac 的收藏", isFavorite: true, categoryIDs: [remoteCategory.id])
        let remote = FavoriteSyncDocument(
            updatedAt: Date(timeIntervalSince1970: 200),
            items: [remoteItem],
            categories: [remoteCategory]
        )
        expect(store.applyFavoriteSyncDocument(remote), "remote favorites merge into local store")
        expect(store.categories == [remoteCategory], "remote categories become current configuration")
        expect(store.items.contains(where: { $0.id == remoteItem.id && $0.isFavorite }), "remote protected item is imported")
        expect(store.items.contains(where: { $0.id == ordinary.id }), "remote merge preserves ordinary local history")
        expect(store.items.first(where: { $0.id == favorite.id })?.isFavorite == false, "remote deletion unstars but does not erase local history")
        expect(store.items.first(where: { $0.id == pinned.id })?.categoryIDs.isEmpty == true, "remote unpin keeps local clipboard entry")

        let reloaded = ClipboardStore(storageURL: url, monitorClipboard: false)
        expect(reloaded.items == store.items && reloaded.categories == store.categories, "merged cloud state persists locally")
    }

    private struct LegacyRecord: Encodable { var items: [LegacyItem]; var categories: [String] }
    private struct TestSavedData: Codable {
        var schemaVersion: Int
        var items: [ClipItem]
        var categories: [ClipCategory]
    }
    private struct LegacyItem: Encodable {
        var id: UUID
        var kind = ClipKind.text
        var text: String
        var createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        var isFavorite = false
        var category = "未分类"
    }
}
