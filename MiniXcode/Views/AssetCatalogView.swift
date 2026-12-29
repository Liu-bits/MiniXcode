import SwiftUI
import UIKit

/// 资源目录编辑器（选中 Assets.xcassets 时显示，Xcode 式）：
/// 左/上是集合列表（图标/图片/颜色），详情里颜色真编辑
/// （浅色/深色取色器 + 十六进制，写回 Contents.json），
/// 图标/图片显示槽位表。图片二进制暂不能存进文本项目，
/// 槽位如实显示「未设置图片」，不假装已导入。
struct AssetCatalogView: View {
    @ObservedObject var store: WorkspaceStore
    var catalogPath: String = AssetCatalogService.defaultCatalogPath

    @State private var selectedSetPath: String?
    @State private var showRename = false
    @State private var renameText = ""
    @State private var lightHex = ""
    @State private var darkHex = ""

    private var sets: [AssetSet] {
        guard let project = store.currentProject else { return [] }
        return AssetCatalogService.sets(in: project.files, catalogPath: catalogPath)
    }

    private var selectedSet: AssetSet? {
        sets.first { $0.folderPath == selectedSetPath } ?? sets.first
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if sets.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(AssetSetKind.allCases, id: \.self) { kind in
                        let group = sets.filter { $0.kind == kind }
                        if !group.isEmpty {
                            Section(kind.displayName) {
                                ForEach(group) { set in
                                    setRow(set)
                                }
                            }
                        }
                    }
                    if let set = selectedSet {
                        Section("详情 · \(set.name)") {
                            detail(for: set)
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
        }
        .background(MXTheme.editorBackground)
        .alert("重命名", isPresented: $showRename) {
            TextField("新名称", text: $renameText)
                .autocorrectionDisabled()
            Button("重命名") {
                if let set = selectedSet {
                    rename(set, to: renameText)
                }
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("集合名就是代码里引用的名字，如 Color(\"AccentColor\")。")
        }
        .onAppear { syncHexFields() }
        .onChange(of: selectedSetPath) { _ in syncHexFields() }
        .onChange(of: catalogPath) { _ in
            // 切到另一个 .xcassets 时视图被复用，旧集合路径与
            // 十六进制字段是上一个目录的，必须重置再同步。
            selectedSetPath = nil
            syncHexFields()
        }
    }

    // MARK: 头部

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "photo.on.rectangle.angled")
                .foregroundStyle(MXTheme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text((catalogPath as NSString).lastPathComponent)
                    .font(.headline)
                Text("构建时 actool 未接入，图标/颜色暂不进 .app（日志会说明）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button {
                    addSet(kind: .colorSet)
                } label: {
                    Label("新建颜色", systemImage: "paintpalette")
                }
                Button {
                    addSet(kind: .imageSet)
                } label: {
                    Label("新建图片集", systemImage: "photo")
                }
                if !sets.contains(where: { $0.kind == .appIcon }) {
                    Button {
                        addSet(kind: .appIcon)
                    } label: {
                        Label("新建 App 图标", systemImage: "app.fill")
                    }
                }
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("新建集合")
        }
        .padding(12)
    }

    private var emptyState: some View {
        MXEmptyState(
            systemImage: "photo.on.rectangle.angled",
            title: "资源目录是空的",
            message: "点右上角 + 新建颜色、图片集或 App 图标。"
        )
    }

    // MARK: 集合行

    private func setRow(_ set: AssetSet) -> some View {
        Button {
            selectedSetPath = set.folderPath
        } label: {
            HStack(spacing: 10) {
                preview(for: set)
                VStack(alignment: .leading, spacing: 1) {
                    Text(set.name)
                        .foregroundStyle(.primary)
                    Text(subtitle(for: set))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if set.folderPath == selectedSet?.folderPath {
                    Image(systemName: "checkmark")
                        .foregroundStyle(MXTheme.accent)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .mxAccessibilitySelected(set.folderPath == selectedSet?.folderPath)
        .contextMenu {
            Button {
                selectedSetPath = set.folderPath
                renameText = set.name
                showRename = true
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            Button(role: .destructive) {
                delete(set)
            } label: {
                Label("删除集合", systemImage: "trash")
            }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                delete(set)
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func preview(for set: AssetSet) -> some View {
        switch set.kind {
        case .colorSet:
            HStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(color(from: set.lightColor) ?? Color.secondary.opacity(0.3))
                    .frame(width: 22, height: 22)
                if let dark = set.darkColor {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(color(from: dark) ?? Color.black)
                        .frame(width: 22, height: 22)
                }
            }
        case .appIcon, .imageSet:
            Image(systemName: set.kind.symbolName)
                .font(.title3)
                .foregroundStyle(MXTheme.accent)
                .frame(width: 44, height: 22)
        }
    }

    private func subtitle(for set: AssetSet) -> String {
        if let parseError = set.parseError {
            return parseError
        }
        switch set.kind {
        case .colorSet:
            let light = set.lightColor?.hexString ?? "未设置"
            if let dark = set.darkColor {
                return "浅色 \(light) · 深色 \(dark.hexString)"
            }
            return "浅色 \(light) · 深色跟随浅色"
        case .appIcon, .imageSet:
            return "\(set.filledSlotCount)/\(set.imageSlots.count) 个槽位已设置图片"
        }
    }

    // MARK: 详情

    @ViewBuilder
    private func detail(for set: AssetSet) -> some View {
        if let parseError = set.parseError {
            Label(parseError, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text("在文件树里打开 \(set.contentsPath) 修正 JSON 后回来。")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            switch set.kind {
            case .colorSet:
                colorDetail(for: set)
            case .appIcon, .imageSet:
                imageDetail(for: set)
            }
            HStack {
                Button {
                    renameText = set.name
                    showRename = true
                } label: {
                    Label("重命名", systemImage: "pencil")
                }
                Spacer()
                Button(role: .destructive) {
                    delete(set)
                } label: {
                    Label("删除集合", systemImage: "trash")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private func colorDetail(for set: AssetSet) -> some View {
        ColorPicker(
            "浅色",
            selection: colorBinding(for: set, dark: false),
            supportsOpacity: true
        )
        HStack {
            Text("浅色十六进制")
            Spacer()
            TextField("#007AFF", text: $lightHex)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.characters)
                .frame(minWidth: 110)
                .onSubmit { applyHex(for: set, dark: false) }
        }
        Toggle(
            "单独设置深色",
            isOn: Binding(
                get: { set.darkColor != nil },
                set: { enabled in
                    writeColor(
                        for: set,
                        light: set.lightColor
                            ?? AssetCatalogService.defaultAccentColor,
                        dark: enabled
                            ? (set.darkColor ?? set.lightColor
                                ?? AssetCatalogService.defaultAccentColor)
                            : nil
                    )
                }
            )
        )
        if set.darkColor != nil {
            ColorPicker(
                "深色",
                selection: colorBinding(for: set, dark: true),
                supportsOpacity: true
            )
            HStack {
                Text("深色十六进制")
                Spacer()
                TextField("#0A84FF", text: $darkHex)
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
                    .frame(minWidth: 110)
                    .onSubmit { applyHex(for: set, dark: true) }
            }
        }
        Text("代码里用 Color(\"\(set.name)\") 引用；改动立即写回 Contents.json。")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func imageDetail(for set: AssetSet) -> some View {
        ForEach(set.imageSlots) { slot in
            HStack(spacing: 8) {
                Image(systemName: (slot.filename ?? "").isEmpty
                    ? "photo" : "photo.fill")
                    .foregroundStyle((slot.filename ?? "").isEmpty
                        ? Color.secondary : MXTheme.accent)
                Text(slot.displayText)
                    .font(.subheadline)
                Spacer()
                Text(slot.filename ?? "未设置图片")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        Text("图片二进制暂不能存进项目（文件模型是文本），槽位表与 "
            + "Contents.json 已真管理；导入 PNG 的入口接二进制存储后补上。")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    // MARK: 操作

    private func addSet(kind: AssetSetKind) {
        let base: String
        let content: String
        switch kind {
        case .appIcon:
            base = "AppIcon"
            content = AssetCatalogService.appIconContentsJSON()
        case .imageSet:
            base = "Image"
            content = AssetCatalogService.imageSetContentsJSON()
        case .colorSet:
            base = "Color"
            content = AssetCatalogService.contentsJSON(
                light: AssetCatalogService.defaultAccentColor, dark: nil
            )
        }
        let name = AssetCatalogService.uniqueSetName(
            base: base, kind: kind, existing: sets
        )
        let path = "\(catalogPath)/\(name).\(kind.folderExtension)/Contents.json"
        if store.writeProjectFile(path: path, content: content) {
            selectedSetPath = "\(catalogPath)/\(name).\(kind.folderExtension)"
            if let node = store.node(atPath: catalogPath) {
                store.select(node)
            }
            store.log(.success, "已新建\(kind.displayName) \(name)。")
        }
    }

    private func delete(_ set: AssetSet) {
        // 集合内文件全部删（Contents.json + 将来的图片文件）。
        let paths = store.currentProject?.files
            .map { $0.relativePath }
            .filter { $0.hasPrefix(set.folderPath + "/") } ?? []
        if selectedSetPath == set.folderPath {
            selectedSetPath = nil
        }
        store.deleteProjectFiles(paths: paths, selectingPath: catalogPath)
        store.log(.info, "已删除\(set.kind.displayName) \(set.name)。")
    }

    private func rename(_ set: AssetSet, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespaces)
        guard AssetCatalogService.isValidSetName(trimmed) else {
            store.lastError = "名称不合法：不能为空、不能含 / 或首尾空格。"
            return
        }
        guard trimmed != set.name else { return }
        guard !sets.contains(where: {
            $0.kind == set.kind && $0.name == trimmed
        }) else {
            store.lastError = "已存在同名\(set.kind.displayName)：\(trimmed)"
            return
        }
        selectedSetPath = "\(set.catalogPath)/\(trimmed).\(set.kind.folderExtension)"
        store.renameAssetSet(set, to: trimmed)
    }

    private func writeColor(
        for set: AssetSet,
        light: AssetColorComponents,
        dark: AssetColorComponents?
    ) {
        let content = AssetCatalogService.contentsJSON(light: light, dark: dark)
        _ = store.writeProjectFile(path: set.contentsPath, content: content)
        syncHexFields()
    }

    private func applyHex(for set: AssetSet, dark: Bool) {
        let text = dark ? darkHex : lightHex
        guard let parsed = AssetColorComponents(hex: text) else {
            store.lastError = "十六进制颜色不合法，应如 #007AFF。"
            syncHexFields()
            return
        }
        let light = dark
            ? (set.lightColor ?? AssetCatalogService.defaultAccentColor)
            : parsed
        writeColor(for: set, light: light, dark: dark ? parsed : set.darkColor)
    }

    private func syncHexFields() {
        guard let set = selectedSet else { return }
        lightHex = set.lightColor?.hexString ?? ""
        darkHex = set.darkColor?.hexString ?? ""
    }

    // MARK: Color 桥接

    private func color(from components: AssetColorComponents?) -> Color? {
        guard let components else { return nil }
        return Color(
            red: components.red, green: components.green,
            blue: components.blue, opacity: components.alpha
        )
    }

    private func colorBinding(for set: AssetSet, dark: Bool) -> Binding<Color> {
        Binding(
            get: {
                let components = dark ? set.darkColor : set.lightColor
                return color(from: components)
                    ?? color(from: AssetCatalogService.defaultAccentColor)
                    ?? Color.blue
            },
            set: { newColor in
                let uiColor = UIColor(newColor)
                var red: CGFloat = 0
                var green: CGFloat = 0
                var blue: CGFloat = 0
                var alpha: CGFloat = 1
                uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
                let components = AssetColorComponents(
                    red: Double(red), green: Double(green),
                    blue: Double(blue), alpha: Double(alpha)
                )
                // 取色器拖动时连续回调：颜色没实质变化就不重复写盘。
                let current = dark ? set.darkColor : set.lightColor
                if let current,
                   current.hexString == components.hexString,
                   abs(current.alpha - components.alpha) < 0.01 {
                    return
                }
                if dark {
                    writeColor(
                        for: set,
                        light: set.lightColor
                            ?? AssetCatalogService.defaultAccentColor,
                        dark: components
                    )
                } else {
                    writeColor(for: set, light: components, dark: set.darkColor)
                }
            }
        )
    }
}
