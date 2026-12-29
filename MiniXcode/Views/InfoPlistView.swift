import SwiftUI

/// Info.plist 表单编辑器（选中 Info.plist 时显示）：
/// 通用 / 版本 / 方向与设备 / 权限文案 / 其他键，保存时校验并
/// 同步 Bundle ID、最低系统回项目记录。切到「源码」可直接改 XML，
/// 切回表单重新解析；解析失败如实报错并停在源码。
struct InfoPlistView: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var node: FileNode

    @State private var tab = 0  // 0 表单，1 源码
    @State private var document: InfoPlistDocument
    @State private var loadedContent: String
    @State private var parseError: String?
    @State private var showAllPermissions = false

    init(store: WorkspaceStore, node: FileNode) {
        _store = ObservedObject(wrappedValue: store)
        _node = ObservedObject(wrappedValue: node)
        _loadedContent = State(initialValue: node.content)
        if let parsed = try? InfoPlistDocument.parse(node.content) {
            _document = State(initialValue: parsed)
            _parseError = State(initialValue: nil)
        } else {
            _document = State(initialValue: InfoPlistDocument())
            _parseError = State(
                initialValue: "Info.plist 解析失败，去源码修正。"
            )
        }
    }

    private var isDirty: Bool {
        tab == 0
            ? document.serialized() != loadedContent
            : node.isDirty
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if tab == 1 {
                sourceEditor
            } else if let parseError {
                parseErrorView(parseError)
            } else {
                form
            }
        }
        .background(MXTheme.editorBackground)
        .onAppear { reloadFromNode() }
        .onChange(of: node.id) { _ in
            tab = 0
            reloadFromNode()
        }
        .onChange(of: tab) { newTab in
            if newTab == 0 {
                // 从源码切回表单：以源码为准重新解析。
                reloadFromNode()
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "list.bullet.rectangle")
                .foregroundStyle(MXTheme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Info.plist")
                    .font(.headline)
                Text(isDirty ? "未保存" : "已保存 · 构建时覆盖生成默认值")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Picker("编辑方式", selection: $tab) {
                Text("表单").tag(0)
                Text("源码").tag(1)
            }
            .pickerStyle(.segmented)
            .frame(minWidth: 150)
            Button {
                save()
            } label: {
                Label("保存", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(!isDirty)
        }
        .padding(12)
    }

    // MARK: 表单

    private var form: some View {
        Form {
            Section("通用") {
                field("显示名", text: binding(\.displayName),
                      placeholder: "主屏幕上显示的名字")
                field("Bundle 名称", text: binding(\.bundleName),
                      placeholder: "CFBundleName")
                field("Bundle ID", text: binding(\.bundleIdentifier),
                      placeholder: "com.example.myapp")
            }
            Section("版本") {
                field("版本号", text: binding(\.shortVersion),
                      placeholder: "1.0")
                field("构建号", text: binding(\.buildVersion),
                      placeholder: "1")
                field("最低系统 iOS", text: binding(\.minimumOSVersion),
                      placeholder: "16.0")
            }
            Section("方向与设备") {
                ForEach(InfoPlistCatalog.orientations, id: \.value) { item in
                    Toggle(item.label, isOn: orientationBinding(item.value))
                }
                Toggle("iPhone", isOn: deviceBinding(1))
                Toggle("iPad", isOn: deviceBinding(2))
                Toggle("要求全屏", isOn: binding(\.requiresFullScreen))
                Toggle("隐藏状态栏", isOn: binding(\.statusBarHidden))
                Toggle("文件共享（「文件」App 可见）",
                       isOn: binding(\.fileSharingEnabled))
            }
            Section {
                Toggle("支持 Live Activity / 灵动岛",
                       isOn: binding(\.supportsLiveActivities))
                Toggle("允许频繁更新",
                       isOn: binding(
                           \.supportsLiveActivitiesFrequentUpdates
                       ))
                    .disabled(!document.supportsLiveActivities)
            } header: {
                Text("Live Activity")
            } footer: {
                Text("iOS 16.1+；宿主不开启，实时活动起不来。"
                    + "灵动岛只在带灵动岛的 iPhone 上出现，"
                    + "其余设备走锁屏/横幅。频繁更新仍受系统"
                    + "限流与用户设置约束。")
            }
            Section {
                ForEach(visiblePermissions) { permission in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(permission.label)
                            .font(.subheadline)
                        TextField(
                            "用途说明（申请\(permission.label)权限时弹给用户看）",
                            text: permissionBinding(permission.key),
                            axis: .vertical
                        )
                        .font(.subheadline)
                    }
                }
                Button(showAllPermissions ? "收起未填写的权限" : "显示全部权限") {
                    showAllPermissions.toggle()
                }
                .font(.subheadline)
            } header: {
                Text("权限用途说明")
            } footer: {
                Text("空着的权限不写进 plist；填了才会出现在系统授权弹窗里。")
            }
            if !document.otherKeys.isEmpty {
                Section {
                    ForEach(document.otherKeys, id: \.self) { key in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(key)
                                    .font(.subheadline)
                                Text(document.summary(forKey: key))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                document.values.removeValue(forKey: key)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("删除 \(key)")
                        }
                    }
                } header: {
                    Text("其他键")
                } footer: {
                    Text("表单不管的键原样保留；要改值切到「源码」。")
                }
            }
            let issues = document.validationIssues()
            if !issues.isEmpty {
                Section("校验") {
                    ForEach(issues, id: \.self) { issue in
                        Label(issue, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var visiblePermissions: [InfoPlistPermissionKey] {
        if showAllPermissions { return InfoPlistCatalog.permissionKeys }
        let filled = InfoPlistCatalog.permissionKeys.filter {
            !document.usageDescription(forKey: $0.key).isEmpty
        }
        // 默认展示常用四项 + 已填写的，避免一上来十六行。
        let common = ["NSCameraUsageDescription",
                      "NSPhotoLibraryUsageDescription",
                      "NSMicrophoneUsageDescription",
                      "NSLocationWhenInUseUsageDescription"]
        var result = InfoPlistCatalog.permissionKeys.filter {
            common.contains($0.key)
        }
        for permission in filled where !result.contains(permission) {
            result.append(permission)
        }
        return result
    }

    private func field(
        _ label: String, text: Binding<String>, placeholder: String
    ) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField(placeholder, text: text)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        }
    }

    // MARK: 源码

    private var sourceEditor: some View {
        VStack(spacing: 0) {
            TextEditor(text: $node.content)
                .font(MXTheme.codeFont())
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Divider()
            Text("直接改 XML；切回「表单」会重新解析，解析失败会报错。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
    }

    private func parseErrorView(_ message: String) -> some View {
        MXEmptyState(
            systemImage: "exclamationmark.triangle.fill",
            title: "Info.plist 解析失败",
            message: message,
            tint: .orange
        ) {
            Button("去源码修正") { tab = 1 }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: 绑定与保存

    private func binding<Value>(
        _ keyPath: WritableKeyPath<InfoPlistDocument, Value>
    ) -> Binding<Value> {
        Binding(
            get: { document[keyPath: keyPath] },
            set: { document[keyPath: keyPath] = $0 }
        )
    }

    private func orientationBinding(_ value: String) -> Binding<Bool> {
        Binding(
            get: { document.orientations.contains(value) },
            set: { enabled in
                var current = document.orientations
                if enabled {
                    if !current.contains(value) { current.append(value) }
                } else {
                    current.removeAll { $0 == value }
                }
                document.orientations = current
            }
        )
    }

    private func deviceBinding(_ family: Int) -> Binding<Bool> {
        Binding(
            get: { document.deviceFamilies.contains(family) },
            set: { enabled in
                var current = document.deviceFamilies
                if enabled {
                    if !current.contains(family) { current.append(family) }
                } else {
                    current.removeAll { $0 == family }
                }
                document.deviceFamilies = current
            }
        )
    }

    private func permissionBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { document.usageDescription(forKey: key) },
            set: { document.setUsageDescription($0, forKey: key) }
        )
    }

    private func reloadFromNode() {
        // 表单有未保存编辑且源码没变时不要重载：onAppear / 从源码
        // 切回表单都会走到这里，无条件重载会把表单编辑冲掉。
        // 源码真改过（node.content 与上次加载不同）才以源码为准。
        guard node.content != loadedContent else { return }
        loadedContent = node.content
        do {
            document = try InfoPlistDocument.parse(node.content)
            parseError = nil
        } catch {
            parseError = error.localizedDescription
        }
    }

    private func save() {
        if tab == 1 {
            // 源码保存前先解析校验，避免存进一份坏 plist 构建才发现。
            do {
                _ = try InfoPlistDocument.parse(node.content)
            } catch {
                store.lastError = error.localizedDescription
                return
            }
            store.save(node)
            loadedContent = node.content
            store.log(.success, "Info.plist 已保存。")
            return
        }
        if store.saveInfoPlist(document) {
            loadedContent = document.serialized()
        }
    }
}
