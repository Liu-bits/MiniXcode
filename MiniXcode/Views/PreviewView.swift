import SwiftUI
import UIKit

/// SwiftUI 预览画布：把 SwiftUIPreview 解释出的节点树用真
/// SwiftUI 控件画出来。顶部横幅如实标注这是本地解释渲染子集、
/// 非编译运行；子集外/无法求值处在诊断列表里逐条说明，
/// 占位框也直接画在画布上，不假装渲染成功。
struct PreviewView: View {
    var filePath: String
    var content: String
    var projectFiles: [ProjectFileSnapshot]

    @State private var selectedRoot: String?
    @State private var showDiagnostics = false
    @State private var document = PreviewDocument()
    @State private var refreshTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            canvas
            if showDiagnostics, !document.diagnostics.isEmpty {
                Divider()
                diagnosticsList
            }
        }
        .background(MXTheme.sidebarBackground.opacity(0.5))
        .onAppear { refresh(immediate: true) }
        .onChange(of: content) { _ in refresh() }
        .onChange(of: filePath) { _ in
            selectedRoot = nil
            refresh(immediate: true)
        }
        .onChange(of: selectedRoot) { _ in refresh(immediate: true) }
        .onChange(of: projectFiles) { _ in refresh() }
    }

    /// 打字时防抖 250ms 再解释，避免每键全项目解析卡输入；
    /// 切文件/切根/首次出现立即刷新。
    private func refresh(immediate: Bool = false) {
        refreshTask?.cancel()
        if immediate {
            document = SwiftUIPreview.document(
                filePath: filePath,
                content: content,
                projectFiles: projectFiles,
                selectedRoot: selectedRoot
            )
            return
        }
        let snapshotPath = filePath
        let snapshotContent = content
        let snapshotFiles = projectFiles
        let snapshotRoot = selectedRoot
        refreshTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            document = SwiftUIPreview.document(
                filePath: snapshotPath,
                content: snapshotContent,
                projectFiles: snapshotFiles,
                selectedRoot: snapshotRoot
            )
        }
    }

    // MARK: - 头部（诚实标注 + 根切换 + 诊断入口）

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "eye")
                    .foregroundStyle(MXTheme.accent)
                Text("SwiftUI 预览")
                    .font(.subheadline.weight(.semibold))
                if document.availableRoots.count > 1 {
                    Menu {
                        ForEach(document.availableRoots, id: \.self) { root in
                            Button {
                                selectedRoot = root
                            } label: {
                                if root == document.rootName {
                                    Label(root, systemImage: "checkmark")
                                } else {
                                    Text(root)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 2) {
                            Text(document.rootName ?? "选择")
                                .font(.caption)
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                        }
                    }
                    .accessibilityLabel("切换预览根视图")
                } else if let rootName = document.rootName {
                    Text(rootName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !document.diagnostics.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showDiagnostics.toggle()
                        }
                    } label: {
                        Label(
                            "\(document.diagnostics.count) 处未模拟",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }
                    .accessibilityLabel(
                        "未模拟说明，\(document.diagnostics.count) 处"
                    )
                    .mxAccessibilityToggleValue(showDiagnostics)
                }
            }
            Text("本地解释渲染（子集）· 非编译运行，交互不执行，随编辑实时更新")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var diagnosticsList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(document.diagnostics, id: \.self) { item in
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .padding(.top, 1)
                        Text(item)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(10)
        }
        .frame(maxHeight: 140)
    }

    // MARK: - 画布

    @ViewBuilder
    private var canvas: some View {
        if let root = document.root {
            ScrollView {
                PreviewNodeView(node: root)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .padding(16)
                    .background(MXTheme.editorBackground)
                    .clipShape(
                        RoundedRectangle(
                            cornerRadius: 18, style: .continuous
                        )
                    )
                    .overlay(
                        RoundedRectangle(
                            cornerRadius: 18, style: .continuous
                        )
                        .strokeBorder(MXTheme.separator, lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
                    .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            MXEmptyState(
                systemImage: "eye.slash",
                title: "这个文件没有可预览的 View",
                message: "写一个 struct X: View、#Preview { X() } "
                    + "或 PreviewProvider，这里就会解释渲染它的子集。"
            )
        }
    }
}

// MARK: - 节点渲染

struct PreviewNodeView: View {
    var node: PreviewNode

    var body: some View {
        styled(content)
    }

    @ViewBuilder
    private var content: some View {
        switch node {
        case .text(let text, _):
            Text(text)
        case .image(let systemName, let style):
            imageView(systemName: systemName, style: style)
        case .label(let title, let systemName, _):
            if let systemName {
                Label(title, systemImage: systemName)
            } else {
                Text(title)
            }
        case .button(let title, let children, let style):
            buttonView(title: title, children: children, style: style)
        case .stack(let axis, let spacing, let alignment, let children, _):
            stackView(
                axis: axis, spacing: spacing,
                alignment: alignment, children: children
            )
        case .zstack(let children, _):
            ZStack {
                ForEach(Array(children.enumerated()), id: \.offset) { pair in
                    PreviewNodeView(node: pair.element)
                }
            }
        case .group(let children, _):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(children.enumerated()), id: \.offset) { pair in
                    PreviewNodeView(node: pair.element)
                }
            }
        case .scrollView(let axis, let children, _):
            ScrollView(axis == "horizontal" ? .horizontal : .vertical) {
                stackView(
                    axis: axis == "horizontal" ? "horizontal" : "vertical",
                    spacing: nil, alignment: nil, children: children
                )
            }
        case .list(let children, _):
            listView(children: children, grouped: false)
        case .form(let children, _):
            listView(children: children, grouped: true)
        case .section(let header, let children, _):
            VStack(alignment: .leading, spacing: 6) {
                if let header {
                    Text(header)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                }
                ForEach(Array(children.enumerated()), id: \.offset) { pair in
                    PreviewNodeView(node: pair.element)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .navigationStack(let children, _):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(children.enumerated()), id: \.offset) { pair in
                    PreviewNodeView(node: pair.element)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .spacer:
            Spacer(minLength: 8)
        case .divider:
            Divider()
        case .toggle(let title, let isOn, _):
            Toggle(isOn: .constant(isOn)) { Text(title) }
        case .textField(let placeholder, let isSecure, _):
            Group {
                if isSecure {
                    SecureField(text: .constant("")) {
                        Text(placeholder)
                    }
                } else {
                    TextField(text: .constant("")) {
                        Text(placeholder)
                    }
                }
            }
            .textFieldStyle(.roundedBorder)
        case .progressView(let label, let value, _):
            if let value {
                ProgressView(value: value) {
                    if let label { Text(label) }
                }
            } else if let label {
                ProgressView { Text(label) }
            } else {
                ProgressView()
            }
        case .slider(let value, _):
            Slider(value: .constant(min(max(value, 0), 1)))
        case .stepper(let title, _):
            Stepper(value: .constant(0)) { Text(title) }
        case .picker(let title, let options, _):
            HStack {
                Text(title)
                Spacer()
                Text(options.first ?? "—")
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .color(let color, let style):
            colorView(color)
                .frame(
                    height: style.frameHeight == nil
                        && !style.maxHeightInfinity ? 44 : nil
                )
        case .shape(let kind, let cornerRadius, let style):
            shapeView(kind: kind, cornerRadius: cornerRadius, style: style)
        case .link(let title, _):
            Text(title)
                .foregroundStyle(MXTheme.accent)
                .underline()
        case .unsupported(let name, let reason, let children, _):
            unsupportedView(name: name, reason: reason, children: children)
        case .empty:
            EmptyView()
        }
    }

    // MARK: 具体控件

    @ViewBuilder
    private func imageView(systemName: String, style: PreviewStyle)
        -> some View
    {
        let image = Image(systemName: systemName)
        if style.resizable {
            image
                .resizable()
                .aspectRatio(
                    contentMode: style.contentMode == "fill"
                        ? .fill : .fit
                )
        } else {
            image
        }
    }

    @ViewBuilder
    private func buttonView(
        title: String?, children: [PreviewNode], style: PreviewStyle
    ) -> some View {
        let label = Group {
            if let title {
                Text(title)
            } else if children.isEmpty {
                Text("Button")
            } else {
                VStack(spacing: 4) {
                    ForEach(
                        Array(children.enumerated()), id: \.offset
                    ) { pair in
                        PreviewNodeView(node: pair.element)
                    }
                }
            }
        }
        // 预览不执行动作：不接受点击（保留真实外观，也不做死按钮）。
        Group {
            switch style.buttonStyle {
            case "borderedProminent":
                Button { } label: { label }
                    .buttonStyle(.borderedProminent)
            case "bordered":
                Button { } label: { label }
                    .buttonStyle(.bordered)
            case "plain":
                Button { } label: { label }
                    .buttonStyle(.plain)
            default:
                Button { } label: { label }
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func stackView(
        axis: String, spacing: Double?,
        alignment: String?, children: [PreviewNode]
    ) -> some View {
        if axis == "horizontal" {
            HStack(
                alignment: verticalAlignment(alignment),
                spacing: spacing.map { CGFloat($0) }
            ) {
                ForEach(Array(children.enumerated()), id: \.offset) { pair in
                    PreviewNodeView(node: pair.element)
                }
            }
        } else {
            VStack(
                alignment: horizontalAlignment(alignment),
                spacing: spacing.map { CGFloat($0) }
            ) {
                ForEach(Array(children.enumerated()), id: \.offset) { pair in
                    PreviewNodeView(node: pair.element)
                }
            }
        }
    }

    private func listView(children: [PreviewNode], grouped: Bool)
        -> some View
    {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(children.enumerated()), id: \.offset) { pair in
                PreviewNodeView(node: pair.element)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                    .padding(.horizontal, grouped ? 12 : 4)
                if pair.offset < children.count - 1 {
                    Divider()
                }
            }
        }
        .background(
            grouped
                ? Color(UIColor.secondarySystemBackground)
                : Color.clear
        )
        .clipShape(RoundedRectangle(cornerRadius: grouped ? 10 : 0))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func shapeView(
        kind: String, cornerRadius: Double, style: PreviewStyle
    ) -> some View {
        let fill = style.fill.map(colorView) ?? Color.accentColor
        Group {
            switch kind {
            case "Circle":
                Circle().fill(fill)
            case "Capsule":
                Capsule().fill(fill)
            case "Ellipse":
                Ellipse().fill(fill)
            case "Rectangle":
                Rectangle().fill(fill)
            default:
                RoundedRectangle(
                    cornerRadius: CGFloat(cornerRadius),
                    style: .continuous
                )
                .fill(fill)
            }
        }
        .frame(
            width: style.frameWidth.map { CGFloat($0) }
                ?? (style.maxWidthInfinity ? nil : 64),
            height: style.frameHeight.map { CGFloat($0) }
                ?? (style.maxHeightInfinity ? nil : 64)
        )
        .overlay {
            if let stroke = style.stroke {
                RoundedRectangle(
                    cornerRadius: CGFloat(cornerRadius),
                    style: .continuous
                )
                .stroke(
                    colorView(stroke),
                    lineWidth: CGFloat(style.strokeWidth)
                )
            }
        }
    }

    private func unsupportedView(
        name: String, reason: String, children: [PreviewNode]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "questionmark.square.dashed")
                    .foregroundStyle(.orange)
                Text(name)
                    .font(.caption.weight(.semibold))
                Text(reason)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(children.enumerated()), id: \.offset) { pair in
                PreviewNodeView(node: pair.element)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    Color.orange.opacity(0.6),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
        )
    }

    // MARK: 样式应用

    @ViewBuilder
    private func styled(_ view: some View) -> some View {
        let style = node.style
        if style.hidden {
            EmptyView()
        } else {
            view
                .modifier(PreviewStyleModifier(style: style))
                .overlay(alignment: .top) {
                    // navigationTitle 近似成顶部标题栏
                    if let title = style.navigationTitle {
                        Text(title)
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(.bar)
                            .offset(y: -34)
                    }
                }
                .padding(
                    .top,
                    style.navigationTitle == nil ? 0 : 34
                )
        }
    }

    private func horizontalAlignment(_ name: String?)
        -> HorizontalAlignment
    {
        switch name {
        case "leading": return .leading
        case "trailing": return .trailing
        default: return .center
        }
    }

    private func verticalAlignment(_ name: String?)
        -> VerticalAlignment
    {
        switch name {
        case "top": return .top
        case "bottom": return .bottom
        case "firstTextBaseline": return .firstTextBaseline
        case "lastTextBaseline": return .lastTextBaseline
        default: return .center
        }
    }

    func colorView(_ color: PreviewColor) -> Color {
        Self.resolveColor(color)
    }

    static func resolveColor(_ color: PreviewColor) -> Color {
        switch color {
        case .rgb(let red, let green, let blue, let opacity):
            return Color(
                red: red, green: green, blue: blue, opacity: opacity
            )
        case .named(let name):
            switch name {
            case "red": return .red
            case "orange": return .orange
            case "yellow": return .yellow
            case "green": return .green
            case "mint": return .mint
            case "teal": return .teal
            case "cyan": return .cyan
            case "blue": return .blue
            case "indigo": return .indigo
            case "purple": return .purple
            case "pink": return .pink
            case "brown": return .brown
            case "gray": return .gray
            case "black": return .black
            case "white": return .white
            case "clear": return .clear
            case "primary": return .primary
            case "secondary": return .secondary
            case "accentColor": return MXTheme.accent
            case "systemBackground":
                return Color(UIColor.systemBackground)
            case "secondarySystemBackground":
                return Color(UIColor.secondarySystemBackground)
            case "systemGroupedBackground":
                return Color(UIColor.systemGroupedBackground)
            case "label": return Color(UIColor.label)
            case "secondaryLabel": return Color(UIColor.secondaryLabel)
            case "separator": return Color(UIColor.separator)
            default: return .gray
            }
        }
    }
}

/// 把 PreviewStyle 映射到真 SwiftUI 修饰符（条件修饰符逐项套）。
struct PreviewStyleModifier: ViewModifier {
    var style: PreviewStyle

    func body(content: Content) -> some View {
        styledContent(content)
    }

    private func styledContent(_ content: Content) -> some View {
        // 前景/背景只在样式里真有值时才套，否则会盖掉父级继承色；
        // 圆角裁剪在背景之后，.background().cornerRadius() 才成立。
        Group {
            if let foreground = style.foreground,
               let background = style.background {
                base(content)
                    .foregroundStyle(
                        PreviewNodeView.resolveColor(foreground)
                    )
                    .background(
                        PreviewNodeView.resolveColor(background)
                    )
            } else if let foreground = style.foreground {
                base(content)
                    .foregroundStyle(
                        PreviewNodeView.resolveColor(foreground)
                    )
            } else if let background = style.background {
                base(content)
                    .background(
                        PreviewNodeView.resolveColor(background)
                    )
            } else {
                base(content)
            }
        }
        .clipShape(clipShape)
        .overlay {
            if let border = style.borderColor {
                RoundedRectangle(
                    cornerRadius: CGFloat(style.cornerRadius ?? 0),
                    style: .continuous
                )
                .strokeBorder(
                    PreviewNodeView.resolveColor(border),
                    lineWidth: CGFloat(style.borderWidth)
                )
            }
        }
    }

    private func base(_ content: Content) -> some View {
        content
            .font(resolvedFont)
            .padding(paddingEdges, paddingAmount)
            .tint(
                style.tint.map {
                    PreviewNodeView.resolveColor($0)
                }
            )
            .multilineTextAlignment(textAlignment)
            .lineLimit(style.lineLimit)
            .frame(
                minWidth: style.frameMinWidth.map { CGFloat($0) },
                idealWidth: style.frameWidth.map { CGFloat($0) },
                maxWidth: style.maxWidthInfinity
                    ? .infinity
                    : style.frameWidth.map { CGFloat($0) },
                minHeight: style.frameMinHeight.map { CGFloat($0) },
                idealHeight: style.frameHeight.map { CGFloat($0) },
                maxHeight: style.maxHeightInfinity
                    ? .infinity
                    : style.frameHeight.map { CGFloat($0) }
            )
            .opacity(style.opacity ?? (style.disabled ? 0.5 : 1))
            .shadow(
                color: style.shadowRadius == nil
                    ? .clear : .black.opacity(0.2),
                radius: CGFloat(style.shadowRadius ?? 0)
            )
            .scaleEffect(CGFloat(style.scale ?? 1))
            .offset(
                x: CGFloat(style.offsetX), y: CGFloat(style.offsetY)
            )
    }

    private var paddingAmount: CGFloat {
        CGFloat(style.padding ?? 0)
    }

    private var paddingEdges: Edge.Set {
        guard style.padding != nil else { return [] }
        if style.paddingEdges.isEmpty { return .all }
        var edges: Edge.Set = []
        for edge in style.paddingEdges {
            switch edge {
            case "horizontal": edges.formUnion(.horizontal)
            case "vertical": edges.formUnion(.vertical)
            case "top": edges.formUnion(.top)
            case "bottom": edges.formUnion(.bottom)
            case "leading", "left": edges.formUnion(.leading)
            case "trailing", "right": edges.formUnion(.trailing)
            case "all": edges.formUnion(.all)
            default: break
            }
        }
        return edges.isEmpty ? .all : edges
    }

    private var clipShape: AnyShape {
        if style.clipCapsule {
            return AnyShape(Capsule())
        }
        return AnyShape(RoundedRectangle(
            cornerRadius: CGFloat(style.cornerRadius ?? 0),
            style: .continuous
        ))
    }

    private var textAlignment: TextAlignment {
        switch style.textAlignment {
        case "leading": return .leading
        case "trailing": return .trailing
        default: return .center
        }
    }

    private var resolvedFont: Font? {
        var font: Font?
        if let size = style.fontSize {
            font = .system(size: CGFloat(size))
        } else if let name = style.fontName {
            switch name {
            case "largeTitle": font = .largeTitle
            case "title": font = .title
            case "title2": font = .title2
            case "title3": font = .title3
            case "headline": font = .headline
            case "subheadline": font = .subheadline
            case "body": font = .body
            case "callout": font = .callout
            case "footnote": font = .footnote
            case "caption": font = .caption
            case "caption2": font = .caption2
            default: font = nil
            }
        }
        if style.bold || style.fontWeight == "bold"
            || style.fontWeight == "semibold"
            || style.fontWeight == "heavy"
            || style.fontWeight == "black" {
            font = (font ?? .body).bold()
        }
        if style.italic {
            font = (font ?? .body).italic()
        }
        return font
    }
}
