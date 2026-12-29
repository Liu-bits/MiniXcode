import SwiftUI

/// 内置帮助文档：分类列表 + 搜索 + 文章详情，内容全部来自
/// `MXHelpGuide`（打进 App 本体，离线可看，不跳外部网页）。
/// 搜索双语语料都匹配；空查询按分类分组，有查询按相关度平铺。
/// 可带 initialTopicID 深链直达一篇文章（引导/设置入口用）。
struct HelpView: View {
    var initialTopicID: String? = nil

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var path: [String] = []
    /// 深链只应用一次：从文章返回列表时根视图 onAppear
    /// 可能再触发，不能又把用户推回文章。
    @State private var didApplyInitialTopic = false

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    private var results: [MXHelpTopic] {
        MXHelpGuide.search(query)
    }

    var body: some View {
        NavigationStack(path: $path) {
            list
                .navigationTitle(s.t("帮助文档", "Help"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(s.t("完成", "Done")) { dismiss() }
                    }
                }
                .navigationDestination(for: String.self) { topicID in
                    if let topic = MXHelpGuide.topic(id: topicID) {
                        HelpTopicView(topic: topic)
                    } else {
                        MXEmptyState(
                            systemImage: "questionmark.circle",
                            title: s.t("这篇文章不在了",
                                       "This article is gone"),
                            message: s.t("返回列表重新选择。",
                                         "Go back and pick another.")
                        )
                    }
                }
        }
        .presentationDetents([.large])
        .onAppear {
            guard !didApplyInitialTopic else { return }
            didApplyInitialTopic = true
            if let initialTopicID,
               MXHelpGuide.topic(id: initialTopicID) != nil {
                path = [initialTopicID]
            }
        }
    }

    @ViewBuilder
    private var list: some View {
        if results.isEmpty {
            MXEmptyState(
                systemImage: "magnifyingglass",
                title: s.t("没有匹配的帮助文章",
                           "No matching help articles"),
                message: s.t(
                    "换个词试试：中文、英文、拼音都可搜，如「构建」「build」「goujian」。",
                    "Try another word: Chinese, English and pinyin all search, e.g. \"构建\", \"build\", \"goujian\"."
                )
            ) {
                Button(s.t("清除搜索", "Clear search")) { query = "" }
                    .buttonStyle(.bordered)
            }
            .searchable(
                text: $query,
                prompt: s.t("搜索帮助", "Search help")
            )
        } else {
            List {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    ForEach(MXHelpGuide.grouped(results)) { group in
                        Section {
                            ForEach(group.topics) { topic in
                                topicRow(topic)
                            }
                        } header: {
                            Label(
                                group.category.title(chinese: chinese),
                                systemImage: group.category.systemImage
                            )
                        }
                    }
                } else {
                    Section(
                        s.t("搜索结果（\(results.count)）",
                            "Results (\(results.count))")
                    ) {
                        ForEach(results) { topic in
                            topicRow(topic)
                        }
                    }
                }
                Section {
                    Text(s.t(
                        "帮助文档内置于 App，离线可看。内容只写已接通的功能，未接入的（本地编译器、模拟器、Apple 真服务登录、LLDB 真机调试）在对应文章里明说。",
                        "Help is built into the app and works offline. It documents only what is wired up; what isn't (on-device compiler, simulator, Apple service sign-in, LLDB device debugging) is stated in the relevant articles."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .searchable(
                text: $query,
                prompt: s.t("搜索帮助", "Search help")
            )
        }
    }

    private func topicRow(_ topic: MXHelpTopic) -> some View {
        NavigationLink(value: topic.id) {
            HStack(spacing: 12) {
                Image(systemName: topic.systemImage)
                    .font(.body)
                    .foregroundStyle(MXTheme.accent)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(topic.title(chinese: chinese))
                        .font(.body)
                    Text(topic.summary(chinese: chinese))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(.vertical, 2)
        }
        .accessibilityLabel(
            topic.title(chinese: chinese) + "。"
                + topic.summary(chinese: chinese)
        )
    }
}

/// 一篇帮助文章：结构化块渲染（标题/段落/列表/代码/提醒），
/// 文末给同分类其它文章，读完不用退回列表就能接着看。
struct HelpTopicView: View {
    var topic: MXHelpTopic

    @EnvironmentObject private var settings: AppSettings

    private var s: MXStrings { settings.strings }
    private var chinese: Bool { settings.language.isChinese }

    private var related: [MXHelpTopic] {
        MXHelpGuide.topics.filter {
            $0.category == topic.category && $0.id != topic.id
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                ForEach(
                    Array(topic.blocks.enumerated()),
                    id: \.offset
                ) { _, block in
                    blockView(block)
                }
                if !related.isEmpty {
                    Divider().padding(.top, 6)
                    Text(s.t("同分类文章", "More in this section"))
                        .font(.headline)
                    ForEach(related) { other in
                        NavigationLink(value: other.id) {
                            HStack(spacing: 10) {
                                Image(systemName: other.systemImage)
                                    .foregroundStyle(MXTheme.accent)
                                    .frame(width: 24)
                                    .accessibilityHidden(true)
                                Text(other.title(chinese: chinese))
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(topic.title(chinese: chinese))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                topic.category.title(chinese: chinese),
                systemImage: topic.category.systemImage
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(MXTheme.accent)
            Text(topic.title(chinese: chinese))
                .font(.title2.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
            Text(topic.summary(chinese: chinese))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func blockView(_ block: MXHelpBlock) -> some View {
        switch block {
        case .heading:
            Text(block.text(chinese: chinese))
                .font(.headline)
                .padding(.top, 6)
                .fixedSize(horizontal: false, vertical: true)
        case .paragraph:
            Text(block.text(chinese: chinese))
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        case .bullet:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                    .foregroundStyle(MXTheme.accent)
                    .accessibilityHidden(true)
                Text(block.text(chinese: chinese))
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .code(let text):
            Text(text)
                .font(MXTheme.codeFont(size: 13))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(MXTheme.sidebarBackground)
                .clipShape(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
        case .note:
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text(block.text(chinese: chinese))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.10))
            .clipShape(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                s.t("注意：", "Note: ") + block.text(chinese: chinese)
            )
        }
    }
}
