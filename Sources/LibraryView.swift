import AppKit
import SwiftUI

private struct NameEditor: Identifiable {
    enum Purpose { case createCategory(UUID?), renameCategory(UUID), renameItem(UUID) }
    let id = UUID()
    let title: String
    let initialValue: String
    let purpose: Purpose
}

struct LibraryView: View {
    @ObservedObject var store: ClipboardStore
    @ObservedObject var actions: ClipboardActions
    @ObservedObject var presentation: PanelPresentationState
    let openSettings: () -> Void
    let openAbout: () -> Void
    let dismiss: () -> Void
    let execute: (ClipItem, ClipCommand) -> Void
    @State private var search = ""
    @State private var selectedID: UUID?
    @State private var selectedCategoryID: UUID?
    @State private var isSearching = false
    @State private var editor: NameEditor?
    @State private var deletingCategory: ClipCategory?
    @State private var clearingHistory = false
    @State private var errorMessage: String?
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool

    private var visible: [ClipItem] { store.filteredItems(categoryID: selectedCategoryID, query: search) }
    private var selectedItem: ClipItem? { visible.first(where: { $0.id == selectedID }) }
    private var canUseCardShortcuts: Bool {
        !searchFocused && editor == nil && !clearingHistory && deletingCategory == nil && errorMessage == nil
    }

    var body: some View {
        ZStack {
            StripMaterial().ignoresSafeArea()
            Color(white: 0.925).opacity(0.88).ignoresSafeArea()
            VStack(spacing: 0) {
                toolbar
                if visible.isEmpty {
                    VStack(spacing: 10) {
                        Text(search.isEmpty ? "粘贴板为空" : "没有匹配的内容")
                            .font(.system(size: 26, weight: .semibold)).foregroundStyle(.tertiary)
                        Text(search.isEmpty ? (selectedCategoryID == nil ? "复制内容后会显示在这里" : "右键点击卡片，通过“固定”添加到此分类") : "试试其他关键词")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: StripLayout.cardGap) {
                                ForEach(Array(visible.enumerated()), id: \.element.id) { index, item in
                                    TimelineCard(item: item, index: index + 1, selected: selectedID == item.id,
                                                 select: { selectedID = item.id }, activate: { execute(item, ClipInteractionPolicy.cardDoubleClickCommand) })
                                        .id(item.id)
                                        .contextMenu { cardMenu(item) }
                                }
                            }
                            .padding(.horizontal, 24)
                            .padding(.top, StripLayout.cardTop)
                            .padding(.bottom, StripLayout.bottomInset)
                        }
                        .id(presentation.generation)
                        .onChange(of: selectedCategoryID) { _, _ in
                            if let first = visible.first { proxy.scrollTo(first.id, anchor: .leading) }
                        }
                    }.frame(height: StripLayout.cardTop + StripLayout.cardSize + StripLayout.bottomInset)
                }
            }
        }
        .frame(maxWidth: .infinity).frame(height: StripLayout.height)
        .focusable().focusEffectDisabled().focused($listFocused)
        .overlay(alignment: .top) { Color.black.opacity(0.18).frame(height: 0.5) }
        .onAppear { resetForPresentation(); errorMessage = store.lastError }
        .onChange(of: presentation.generation) { _, _ in resetForPresentation() }
        .onChange(of: selectedCategoryID) { _, _ in listFocused = !isSearching }
        .onChange(of: editor?.id) { _, id in if id == nil { listFocused = !isSearching } }
        .onChange(of: visible.map(\.id)) { _, ids in
            if selectedID == nil || !ids.contains(selectedID!) { selectedID = ids.first }
        }
        .onChange(of: store.categories.map(\.id)) { _, ids in
            if let id = selectedCategoryID, !ids.contains(id) { selectedCategoryID = nil }
        }
        .onChange(of: store.lastError) { _, message in if editor == nil { errorMessage = message } }
        .onExitCommand {
            if isSearching { isSearching = false; search = ""; searchFocused = false } else { dismiss() }
        }
        .onKeyPress(keys: [.return], phases: .down) { press in
            guard canUseCardShortcuts, let item = selectedItem else { return .ignored }
            execute(item, press.modifiers.contains(.shift) ? .pastePlain : .paste); return .handled
        }
        .onKeyPress(.space) {
            guard canUseCardShortcuts, let item = selectedItem else { return .ignored }
            execute(item, .preview); return .handled
        }
        .sheet(item: $editor) { value in
            NameEditorSheet(title: value.title, initialValue: value.initialValue,
                            cancel: { editor = nil }, save: { saveEditor(value, name: $0) })
        }
        .alert(clearingHistory ? "清除未收藏的历史？" : deletingCategory == nil ? "无法完成操作" : "删除分类？", isPresented: Binding(
            get: { clearingHistory || deletingCategory != nil || errorMessage != nil },
            set: { if !$0 { clearingHistory = false; deletingCategory = nil; errorMessage = nil } })) {
                if clearingHistory {
                    Button("取消", role: .cancel) { clearingHistory = false }.keyboardShortcut(.defaultAction)
                    Button("清除历史", role: .destructive) { store.clearUnstarred(); clearingHistory = false }
                } else
                if let category = deletingCategory {
                    Button("取消", role: .cancel) { deletingCategory = nil }.keyboardShortcut(.defaultAction)
                    Button("删除分类", role: .destructive) { store.deleteCategory(category.id); deletingCategory = nil }
                } else { Button("好") { errorMessage = nil } }
            } message: {
                Text(clearingHistory ? "此操作会删除未收藏且未固定到分类的记录。收藏和分类中的内容会保留。" : deletingCategory.map { "删除“\($0.name)”只会解除此分类中的固定，原内容仍保留在剪贴板。" } ?? errorMessage ?? "")
            }
    }

    private func resetForPresentation() {
        search = ""
        isSearching = false
        searchFocused = false
        selectedCategoryID = nil
        selectedID = store.filteredItems().first?.id
        listFocused = true
    }

    private var toolbar: some View {
        GeometryReader { geometry in
            ZStack {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        if isSearching {
                            TextField("搜索剪贴板", text: $search).textFieldStyle(.roundedBorder)
                                .frame(width: 210).focused($searchFocused)
                        }
                        Button {
                            isSearching.toggle(); listFocused = !isSearching; searchFocused = isSearching
                            if !isSearching { search = "" }
                        } label: {
                            Image(systemName: "magnifyingglass").font(.system(size: 17)).frame(width: 28, height: 28)
                        }.buttonStyle(.plain).help("搜索")
                        Button { selectedCategoryID = nil } label: {
                            Label("剪贴板", systemImage: "clock.arrow.circlepath")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.black.opacity(0.78))
                                .padding(.horizontal, 9).frame(height: 28)
                                .background(selectedCategoryID == nil ? Color.black.opacity(0.085) : .clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain).help("显示所有剪贴板历史")
                        ForEach(store.categories) { category in
                            CategoryTab(category: category, selected: selectedCategoryID == category.id,
                                        select: { selectedCategoryID = category.id },
                                        rename: { editor = NameEditor(title: "重命名分类", initialValue: category.name, purpose: .renameCategory(category.id)) },
                                        delete: { deletingCategory = category },
                                        changeColor: { store.setCategoryColor(category.id, color: $0) })
                                .frame(width: categoryWidth(category.name), height: 28)
                        }
                        Button { createCategory() } label: {
                            Image(systemName: "plus").font(.system(size: 18)).frame(width: 28, height: 28)
                        }.buttonStyle(.plain).help("创建粘贴板分类")
                    }.padding(.horizontal, 2).padding(.vertical, 4)
                }
                .frame(width: max(100, min(toolbarWidth, geometry.size.width - 104)), height: 40)
                .foregroundStyle(Color.black.opacity(0.48))
                HStack { Spacer()
                    Menu {
                        Button("关于 Paste Pro…", action: openAbout)
                        Button("设置…", action: openSettings)
                        Divider()
                        Button("清除未收藏…", role: .destructive) { clearingHistory = true }
                        Divider()
                        Button("退出 Paste Pro") { NSApp.terminate(nil) }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color.black.opacity(0.48)).frame(width: 36, height: 28)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("关于、设置与退出").padding(.trailing, 12)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(height: StripLayout.toolbarHeight)
    }

    private var toolbarWidth: CGFloat {
        28 + 104 + 28 + CGFloat(store.categories.count + 2) * 12 + 4
            + store.categories.reduce(CGFloat(0)) { $0 + categoryWidth($1.name) }
            + (isSearching ? 222 : 0)
    }
    private func categoryWidth(_ name: String) -> CGFloat {
        min(160, max(58, (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width + 39))
    }

    @ViewBuilder private func cardMenu(_ item: ClipItem) -> some View {
        Button("粘贴到 \(actions.targetName)") { execute(item, .paste) }.keyboardShortcut(.return, modifiers: [])
        Button("以纯文本粘贴") { execute(item, .pastePlain) }.keyboardShortcut(.return, modifiers: [.shift]).disabled(item.kind != .text)
        Button("复制") { execute(item, .copy) }.keyboardShortcut("c")
        Divider()
        Button("重命名") { editor = NameEditor(title: "重命名项目", initialValue: item.title ?? "", purpose: .renameItem(item.id)) }.keyboardShortcut("r")
        Button("删除", role: .destructive) { store.delete(item) }
        Divider()
        Menu("固定") {
            ForEach(store.categories) { category in
                Toggle(isOn: Binding(get: { item.categoryIDs.contains(category.id) }, set: { _ in store.togglePin(item, to: category.id) })) {
                    Label { Text(category.name) } icon: { Image(systemName: "circle.fill").foregroundStyle(category.color.color) }
                }
            }
            if !store.categories.isEmpty { Divider() }
            Button("创建粘贴板…") { createCategory(pin: item.id) }
        }
        Button(item.isFavorite ? "取消收藏" : "收藏") { store.toggleFavorite(item) }
        Divider()
        Button("快速查看") { execute(item, .preview) }.keyboardShortcut(.space, modifiers: [])
        Menu("分享") { Button("系统分享…") { execute(item, .share) } }
    }

    private func createCategory(pin: UUID? = nil) {
        editor = NameEditor(title: "创建粘贴板", initialValue: "", purpose: .createCategory(pin))
    }
    private func saveEditor(_ value: NameEditor, name: String) -> String? {
        switch value.purpose {
        case .createCategory(let itemID):
            guard let category = store.createCategory(name: name, pinning: itemID) else { return store.lastError ?? "无法创建分类" }
            selectedCategoryID = category.id
        case .renameCategory(let id):
            guard store.renameCategory(id, to: name) else { return store.lastError ?? "无法重命名分类" }
        case .renameItem(let id):
            guard let item = store.items.first(where: { $0.id == id }), store.renameItem(item, to: name) else { return store.lastError ?? "此项目已不存在" }
        }
        editor = nil; return nil
    }
}

private struct NameEditorSheet: View {
    let title: String
    let cancel: () -> Void
    let save: (String) -> String?
    @State private var value: String
    @State private var error: String?
    @FocusState private var focused: Bool
    init(title: String, initialValue: String, cancel: @escaping () -> Void, save: @escaping (String) -> String?) {
        self.title = title; self.cancel = cancel; self.save = save; _value = State(initialValue: initialValue)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.system(size: 17, weight: .semibold))
            TextField("名称", text: $value).textFieldStyle(.roundedBorder).focused($focused)
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(.red) }
            HStack { Spacer(); Button("取消", action: cancel).keyboardShortcut(.cancelAction)
                Button("保存") { error = save(value) }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 340).onAppear { focused = true }
    }
}

private struct CategoryTab: NSViewRepresentable {
    let category: ClipCategory
    let selected: Bool
    let select: () -> Void
    let rename: () -> Void
    let delete: () -> Void
    let changeColor: (CategoryColor) -> Void
    func makeNSView(context: Context) -> CategoryTabButton { CategoryTabButton() }
    func updateNSView(_ button: CategoryTabButton, context: Context) {
        button.configure(category: category, selected: selected, select: select, rename: rename, delete: delete, changeColor: changeColor)
    }
}

private final class CategoryTabButton: NSButton {
    private var selectAction: (() -> Void)?
    private var renameAction: (() -> Void)?
    private var deleteAction: (() -> Void)?
    private var changeColorAction: ((CategoryColor) -> Void)?
    private var category: ClipCategory?
    override init(frame: NSRect) {
        super.init(frame: frame)
        setButtonType(.momentaryChange); isBordered = false; wantsLayer = true; layer?.cornerRadius = 6
        imagePosition = .imageLeading; imageHugsTitle = true; alignment = .center
        font = .systemFont(ofSize: 13, weight: .medium); target = self; action = #selector(selectTab)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(category: ClipCategory, selected: Bool, select: @escaping () -> Void,
                   rename: @escaping () -> Void, delete: @escaping () -> Void, changeColor: @escaping (CategoryColor) -> Void) {
        self.category = category; selectAction = select; renameAction = rename; deleteAction = delete; changeColorAction = changeColor
        title = "  " + category.name
        image = Self.swatch(category.color, size: 13)
        layer?.backgroundColor = (selected ? NSColor.black.withAlphaComponent(0.085) : NSColor.clear).cgColor
        toolTip = "\(category.name) · 右键重命名、删除或更改颜色"
        setAccessibilityLabel(category.name); setAccessibilityValue(selected ? "已选中" : "未选中")
    }
    override func rightMouseDown(with event: NSEvent) { showCategoryMenu(event) }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { showCategoryMenu(event) } else { super.mouseDown(with: event) }
    }
    private func showCategoryMenu(_ event: NSEvent) {
        guard let category else { return }
        let menu = NSMenu(); menu.font = .systemFont(ofSize: 13)
        let rename = NSMenuItem(title: "重命名", action: #selector(renameTab), keyEquivalent: ""); rename.target = self; menu.addItem(rename)
        let delete = NSMenuItem(title: "删除", action: #selector(deleteTab), keyEquivalent: ""); delete.target = self; menu.addItem(delete)
        menu.addItem(.separator())
        let palette = NSMenuItem()
        let paletteView = NSHostingView(rootView: CategoryPalette(selected: category.color) { [weak self, weak menu] color in
            menu?.cancelTracking(); self?.changeColorAction?(color)
        })
        paletteView.frame = NSRect(x: 0, y: 0, width: 208, height: 32)
        palette.view = paletteView; menu.addItem(palette)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    @objc private func selectTab() { selectAction?() }
    @objc private func renameTab() { renameAction?() }
    @objc private func deleteTab() { deleteAction?() }
    private static func swatch(_ color: CategoryColor, size: CGFloat) -> NSImage? {
        NSImage(systemSymbolName: "circle.fill", accessibilityDescription: color.title)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular))?
            .withSymbolConfiguration(.init(paletteColors: [NSColor(color.color)]))
    }
}

private struct CategoryPalette: View {
    let selected: CategoryColor
    let choose: (CategoryColor) -> Void
    var body: some View {
        HStack(spacing: 4) {
            ForEach(CategoryColor.allCases) { color in
                Button { choose(color) } label: {
                    Image(systemName: "circle.fill").font(.system(size: 14))
                        .foregroundStyle(color.color).frame(width: 20, height: 24)
                        .overlay { if selected == color { Circle().stroke(Color.gray.opacity(0.45), lineWidth: 1).frame(width: 21, height: 21) } }
                }.buttonStyle(.plain).help(color.title).accessibilityLabel(color.title)
            }
        }.padding(.horizontal, 10).frame(height: 32)
    }
}

private struct TimelineCard: View {
    let item: ClipItem
    let index: Int
    let selected: Bool
    let select: () -> Void
    let activate: () -> Void
    private var tint: Color {
        if item.sourceBundleID == "com.microsoft.edgemac" { return Color(red: 0, green: 0.77, blue: 0.89) }
        if item.sourceBundleID?.hasPrefix("com.tencent") == true { return Color(red: 0, green: 0.82, blue: 0.44) }
        if item.sourceBundleID == "com.openai.codex" { return Color(white: 0.50) }
        return item.kind == .image ? Color(red: 0, green: 0.82, blue: 0.44) : Color(red: 0, green: 0.77, blue: 0.89)
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title ?? item.kind.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(relativeTime).font(.system(size: 12)).opacity(0.9)
                }.padding(.leading, 12)
                Spacer(minLength: 6)
                SourceIcon(bundleID: item.sourceBundleID)
                    .frame(width: StripLayout.sourceIconSlotWidth, height: StripLayout.cardHeaderHeight, alignment: .center).clipped()
            }.foregroundStyle(.white).frame(height: StripLayout.cardHeaderHeight).background(tint)
            ZStack(alignment: .bottom) {
                if item.kind == .image, let data = item.imageData, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Checkerboard())
                } else {
                    Text(item.text).font(.system(size: 13)).foregroundStyle(Color.black.opacity(0.8))
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 30).clipped()
                }
                ZStack {
                    Text(footerText).padding(.horizontal, 5).padding(.vertical, 2)
                        .background(item.kind == .image ? Color.white.opacity(0.72) : .clear, in: RoundedRectangle(cornerRadius: 4))
                    HStack { if !item.categoryIDs.isEmpty { Image(systemName: "pin.fill").font(.system(size: 10)).padding(.leading, 10) }
                        Spacer(); Text("\(index)").padding(.horizontal, 4).padding(.vertical, 2)
                            .background(item.kind == .image ? Color.white.opacity(0.72) : .clear, in: RoundedRectangle(cornerRadius: 4))
                    }.padding(.trailing, 6)
                }.font(.system(size: 12)).foregroundStyle(Color.black.opacity(0.46)).padding(.bottom, 6)
            }.frame(height: StripLayout.cardSize - StripLayout.cardHeaderHeight).background(.white)
        }
        .frame(width: StripLayout.cardSize, height: StripLayout.cardSize)
        .background(.white, in: RoundedRectangle(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(selected ? Color(red: 0, green: 0.48, blue: 1) : .clear, lineWidth: 4))
        .shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture(count: 2, perform: activate).onTapGesture(perform: select)
    }
    private var relativeTime: String {
        let seconds = max(0, Int(Date().timeIntervalSince(item.createdAt)))
        return seconds < 60 ? "现在" : seconds < 3600 ? "\(seconds / 60)分钟前" : "\(seconds / 3600)小时前"
    }
    private var footerText: String {
        if item.kind == .image, let data = item.imageData, let bitmap = NSBitmapImageRep(data: data) { return "\(bitmap.pixelsWide) × \(bitmap.pixelsHigh)" }
        return "\(item.text.count) 个字符"
    }
}
