import SwiftUI

/// 快速帮助弹层：签名 + 文档注释（摘要/讨论/参数/Returns/Throws/
/// callout）+ 可用性 + 跳转定义。多个同名候选先列列表点开详情。
/// 内容来自项目本地索引与源码文档注释，非 SDK 文档，页脚如实说明。
struct QuickHelpView: View {
    var result: QuickHelpResult
    var onJump: (ProjectSymbol) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var selectedEntryID: String?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("快速帮助")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var content: some View {
        switch result {
        case .entries(let entries):
            if let entry = selectedEntry(in: entries) {
                detail(entry, candidateCount: entries.count)
            } else {
                candidateList(entries)
            }
        case .builtin(let name, let category):
            explanation(
                systemImage: "cube.transparent",
                title: name,
                message: "「\(name)」是\(category)，不在项目符号索引内。"
                    + "本地没有 SDK 文档可展示，不编造说明；"
                    + "项目内同名声明会优先显示其文档注释。"
            )
        case .notFound(let name):
            explanation(
                systemImage: "questionmark.circle",
                title: name,
                message: "项目内未找到「\(name)」的定义，静态表里也没有。"
                    + "本地索引只含项目符号，系统框架符号不在内，"
                    + "且无类型推断。"
            )
        case .noSymbol:
            explanation(
                systemImage: "questionmark.circle",
                title: "快速帮助",
                message: "先把光标放到一个符号上，再查看快速帮助。"
            )
        }
    }

    private func selectedEntry(
        in entries: [QuickHelpEntry]
    ) -> QuickHelpEntry? {
        if let selectedEntryID,
           let entry = entries.first(where: { $0.id == selectedEntryID }) {
            return entry
        }
        return entries.count == 1 ? entries.first : nil
    }

    // MARK: - 多候选列表

    private func candidateList(_ entries: [QuickHelpEntry]) -> some View {
        List {
            Section {
                ForEach(entries) { entry in
                    Button {
                        selectedEntryID = entry.id
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: entry.kind.systemImage)
                                .foregroundStyle(MXTheme.accent)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(entry.signature)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                if let summary = entry.doc?.summary,
                                   !summary.isEmpty {
                                    Text(summary)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Text("\(entry.kind.label) · "
                                    + entry.locationText)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            } header: {
                Text("同名符号 \(entries.count) 个候选（无类型推断，"
                    + "按签名/位置选）")
            }
        }
    }

    // MARK: - 详情

    private func detail(
        _ entry: QuickHelpEntry, candidateCount: Int
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if candidateCount > 1 {
                    Button {
                        selectedEntryID = nil
                    } label: {
                        Label(
                            "全部 \(candidateCount) 个候选",
                            systemImage: "chevron.left"
                        )
                        .font(.subheadline)
                    }
                }
                header(entry)
                signatureBox(entry)
                if !entry.availability.isEmpty {
                    section("可用性") {
                        ForEach(entry.availability, id: \.self) { item in
                            Text(item)
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                }
                if let doc = entry.doc {
                    docSections(doc)
                } else {
                    section("文档注释") {
                        Text("尚无文档注释。把光标放到声明行，"
                            + "用编辑器右上角文档菜单的「添加文档注释」"
                            + "（⌥⌘/）可生成模板。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                Button {
                    dismiss()
                    onJump(entry.symbol)
                } label: {
                    Label(
                        "跳转到定义（\(entry.locationText)）",
                        systemImage: "arrow.right.circle"
                    )
                }
                .buttonStyle(.bordered)
                Text("来自项目本地索引与源码文档注释，非 SourceKit / "
                    + "SDK 文档；无类型推断。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func header(_ entry: QuickHelpEntry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: entry.kind.systemImage)
                .font(.title3)
                .foregroundStyle(MXTheme.accent)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.title3.weight(.semibold))
                Text("\(entry.kind.label) · \(entry.locationText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private func signatureBox(_ entry: QuickHelpEntry) -> some View {
        Text(entry.signature)
            .font(.callout.monospaced())
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(MXTheme.selection.opacity(0.6))
            )
    }

    @ViewBuilder
    private func docSections(_ doc: DocCommentContent) -> some View {
        if !doc.summary.isEmpty {
            markdownText(doc.summary)
                .font(.body)
        }
        ForEach(Array(doc.discussion.enumerated()), id: \.offset) { pair in
            markdownText(pair.element)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        if !doc.parameters.isEmpty {
            section("参数") {
                ForEach(Array(doc.parameters.enumerated()),
                        id: \.offset) { pair in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pair.element.name)
                            .font(.callout.monospaced().weight(.semibold))
                        descriptionText(pair.element.description)
                    }
                }
            }
        }
        if let throwsDescription = doc.throwsDescription {
            section("抛出") {
                descriptionText(throwsDescription)
            }
        }
        if let returns = doc.returns {
            section("返回") {
                descriptionText(returns)
            }
        }
        ForEach(Array(doc.callouts.enumerated()), id: \.offset) { pair in
            section(pair.element.title) {
                descriptionText(pair.element.body)
            }
        }
    }

    @ViewBuilder
    private func descriptionText(_ text: String) -> some View {
        if text.isEmpty {
            Text("（未填写）")
                .font(.callout)
                .foregroundStyle(.tertiary)
        } else if text.contains("<#") {
            Text(text)
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
        } else {
            markdownText(text)
                .font(.callout)
        }
    }

    private func section<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    /// 文档注释按 Markdown 内联语法渲染（`code`、**粗体**、链接），
    /// 解析失败退回纯文本。
    private func markdownText(_ text: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            return Text(attributed)
        }
        return Text(text)
    }

    private func explanation(
        systemImage: String, title: String, message: String
    ) -> some View {
        MXEmptyState(
            systemImage: systemImage, title: title, message: message
        )
    }
}
