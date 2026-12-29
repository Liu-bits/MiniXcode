import SwiftUI
import UIKit

/// 调试区（Xcode 底部）：左侧变量（DebuggerEngine 快照）、
/// 右侧控制台输出 + LLDB 输入框（命令真走 DebuggerEngine）。
struct ConsoleView: View {
    @ObservedObject var store: WorkspaceStore
    @Binding var isVisible: Bool
    @State private var showVariables = true
    @State private var errorsOnly = false
    @State private var command = ""
    /// 变量区宽度随动态字体缩放，避免大字号下变量名被挤没。
    @ScaledMetric(relativeTo: .caption) private var variablesWidth: CGFloat = 220

    private var visibleEntries: [ConsoleEntry] {
        errorsOnly
            ? store.consoleEntries.filter { $0.level == .error || $0.level == .warning }
            : store.consoleEntries
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                if showVariables {
                    variablesPane
                        .frame(width: variablesWidth)
                    Divider()
                }
                consolePane
            }
        }
        .background(Color(UIColor.secondarySystemBackground).opacity(0.6))
    }

    // MARK: - 头栏

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "terminal")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("控制台")
                .font(.subheadline.weight(.semibold))
            Text(store.buildState.label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()

            Toggle(isOn: $showVariables) {
                Image(systemName: "list.bullet.rectangle")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .accessibilityLabel("显示变量")

            Toggle(isOn: $errorsOnly) {
                Image(systemName: "exclamationmark.triangle")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .accessibilityLabel("只看警告和错误")

            Button {
                store.consoleEntries = []
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("清空控制台")

            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isVisible = false }
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起控制台")
        }
        .font(.subheadline)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .mxGlassBar()
    }

    // MARK: - 变量区

    private var variablesPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("变量")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            Divider()
            if store.debugger.variables.isEmpty {
                MXEmptyState(
                    systemImage: "ant",
                    message: "在断点暂停后，这里显示变量。",
                    compact: true
                )
            } else {
                List(store.debugger.variables) { variable in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(variable.name)
                            .font(MXTheme.codeFont())
                            .foregroundStyle(MXTheme.accent)
                        Text(variable.typeName)
                            .font(MXTheme.codeFont(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(variable.valueDescription)
                            .font(MXTheme.codeFont())
                            .lineLimit(1)
                        if variable.isExpandable {
                            Text("\(variable.children.count) 个子项")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    // MARK: - 控制台输出

    private var consolePane: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(visibleEntries) { entry in
                            entryRow(entry)
                                .id(entry.id)
                        }
                        if visibleEntries.isEmpty {
                            MXEmptyState(
                                systemImage: errorsOnly
                                    ? "checkmark.circle" : "terminal",
                                message: errorsOnly
                                    ? "没有警告或错误。"
                                    : "暂无输出。点顶部 ▶ 运行后，构建与程序输出会出现在这里。",
                                tint: errorsOnly ? .green : MXTheme.accent,
                                compact: true,
                                fillsSpace: false
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                .onChange(of: store.consoleEntries.count) { _ in
                    if let last = visibleEntries.last {
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
            Divider()
            commandBar
        }
    }

    private func entryRow(_ entry: ConsoleEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: entry.level.symbolName)
                .font(.caption2)
                .foregroundStyle(color(for: entry.level))
                .accessibilityLabel(levelLabel(entry.level))
            Text(Self.timeFormatter.string(from: entry.date))
                .font(MXTheme.codeFont(size: 11))
                .foregroundStyle(.secondary)
            Text(entry.message)
                .font(MXTheme.codeFont())
                .foregroundStyle(entry.level == .error ? Color.red : Color.primary)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    private func levelLabel(_ level: ConsoleLevel) -> String {
        switch level {
        case .info: return "信息"
        case .success: return "成功"
        case .warning: return "警告"
        case .error: return "错误"
        case .debug: return "调试"
        case .command: return "命令"
        }
    }

    private func color(for level: ConsoleLevel) -> Color {
        switch level {
        case .info: return .secondary
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        case .debug: return .purple
        case .command: return MXTheme.accent
        }
    }

    private var commandBar: some View {
        HStack(spacing: 6) {
            Text("(lldb)")
                .font(MXTheme.codeFont())
                .foregroundStyle(.secondary)
            TextField("输入调试命令，如 po count", text: $command)
                .font(MXTheme.codeFont())
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.send)
                .onSubmit(submitCommand)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func submitCommand() {
        let trimmed = command.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        command = ""
        store.executeDebugCommand(trimmed)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
