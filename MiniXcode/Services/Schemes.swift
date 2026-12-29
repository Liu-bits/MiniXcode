import Foundation

// MARK: - Scheme 配置模型

/// 构建配置，对应 Xcode Scheme 里 Run / Archive 各自选的
/// Debug / Release。Debug 时编译参数带 `-D DEBUG`
/// （见 CompileRequest.swiftcArguments），与官方行为一致。
public enum BuildConfiguration: String, Codable, CaseIterable, Equatable, Sendable {
    case debug
    case release

    public var displayName: String {
        switch self {
        case .debug: return "Debug"
        case .release: return "Release"
        }
    }

    /// 新建 Scheme 时该配置的默认优化等级（可在 Scheme 里改）。
    public var defaultOptimization: CompilerOptimization {
        switch self {
        case .debug: return .none
        case .release: return .speed
        }
    }
}

/// Scheme 的一条启动参数（Xcode Edit Scheme → Run → Arguments）。
public struct SchemeLaunchArgument: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var value: String
    public var isEnabled: Bool

    public init(id: UUID = UUID(), value: String, isEnabled: Bool = true) {
        self.id = id
        self.value = value
        self.isEnabled = isEnabled
    }
}

/// Scheme 的一条环境变量（Xcode Edit Scheme → Run → Environment Variables）。
public struct SchemeEnvironmentVariable: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var value: String
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        value: String,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.value = value
        self.isEnabled = isEnabled
    }

    /// 环境变量名规则：字母/下划线开头，后接字母、数字、下划线。
    public static func isValidName(_ name: String) -> Bool {
        guard let first = name.first,
              first.isLetter || first == "_" else { return false }
        return name.allSatisfy {
            $0.isLetter || $0.isNumber || $0 == "_"
        }
    }
}

/// 一个 Scheme：顶部工具栏选中的就是它，决定运行/归档配置、
/// 优化等级、目标设备、启动参数与环境变量。
///
/// 真生效的部分：运行/Archive 配置（Debug 带 `-D DEBUG`）、
/// Run 优化等级进构建流水线；目标设备是真机标签（见
/// RunDestination），进 Scheme 记录与构建日志，模拟器不能选。启动参数/环境变量在真机
/// 启动后端（LLDB）接入前只登记并在运行日志里列出，不假装
/// 已经注入到目标 App 进程。
public struct MiniXcodeScheme: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var runConfiguration: BuildConfiguration
    public var archiveConfiguration: BuildConfiguration
    /// Run 用的优化等级（构建页的优化选择器改的也是这里，单一数据源）。
    public var optimization: CompilerOptimization
    /// 目标设备，如「我的 iPhone」「我的 iPad」。
    public var destination: String
    public var launchArguments: [SchemeLaunchArgument]
    public var environmentVariables: [SchemeEnvironmentVariable]

    public init(
        id: UUID = UUID(),
        name: String,
        runConfiguration: BuildConfiguration = .debug,
        archiveConfiguration: BuildConfiguration = .release,
        optimization: CompilerOptimization = .none,
        destination: String = "我的 iPhone",
        launchArguments: [SchemeLaunchArgument] = [],
        environmentVariables: [SchemeEnvironmentVariable] = []
    ) {
        self.id = id
        self.name = name
        self.runConfiguration = runConfiguration
        self.archiveConfiguration = archiveConfiguration
        self.optimization = optimization
        self.destination = destination
        self.launchArguments = launchArguments
        self.environmentVariables = environmentVariables
    }

    /// 新项目/老项目迁移时的默认 Scheme：与项目同名、Debug 运行、
    /// Release 归档，与 Xcode 新建工程的默认一致。
    public static func defaultScheme(projectName: String) -> MiniXcodeScheme {
        MiniXcodeScheme(name: projectName)
    }

    /// 复制一份（新 id，参数/变量也换新 id，避免两处编辑串台）。
    public func duplicated(name: String) -> MiniXcodeScheme {
        MiniXcodeScheme(
            name: name,
            runConfiguration: runConfiguration,
            archiveConfiguration: archiveConfiguration,
            optimization: optimization,
            destination: destination,
            launchArguments: launchArguments.map {
                SchemeLaunchArgument(value: $0.value, isEnabled: $0.isEnabled)
            },
            environmentVariables: environmentVariables.map {
                SchemeEnvironmentVariable(
                    name: $0.name, value: $0.value, isEnabled: $0.isEnabled
                )
            }
        )
    }

    public var enabledLaunchArguments: [String] {
        launchArguments
            .filter { $0.isEnabled }
            .map { $0.value.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    public var enabledEnvironmentVariables: [SchemeEnvironmentVariable] {
        environmentVariables.filter {
            $0.isEnabled
                && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    /// 工具栏/列表里的一行摘要，如「Debug · -Onone · 我的 iPhone」。
    public var summaryText: String {
        "\(runConfiguration.displayName) · \(optimization.swiftcFlag)"
            + " · \(destination)"
    }

    public func validationIssues() -> [String] {
        var issues: [String] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append("Scheme 名不能为空")
        }
        if destination.trimmingCharacters(in: .whitespaces).isEmpty {
            issues.append("目标设备不能为空")
        } else if let blocker = RunDestination(
            storageValue: destination
        ).buildBlocker() {
            // 模拟器/未知目标不能保存为构建目标，原因与
            // 构建时拦截、占位页说明同一份文案。
            issues.append(blocker)
        }
        var seenNames: Set<String> = []
        for variable in environmentVariables {
            let trimmed = variable.name
                .trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                issues.append("环境变量名不能为空")
            } else if !SchemeEnvironmentVariable.isValidName(trimmed) {
                issues.append("环境变量名不合法：\(trimmed)"
                    + "（字母/下划线开头，只能含字母、数字、下划线）")
            } else if seenNames.contains(trimmed) {
                issues.append("环境变量重名：\(trimmed)")
            }
            seenNames.insert(trimmed)
        }
        return issues
    }

    public var isValid: Bool { validationIssues().isEmpty }
}

public enum SchemeError: Error, Equatable, LocalizedError {
    case invalid([String])
    case duplicateName(String)
    case notFound
    case cannotDeleteLast

    public var errorDescription: String? {
        switch self {
        case .invalid(let issues):
            return issues.joined(separator: "\n")
        case .duplicateName(let name):
            return "已经有同名 Scheme：\(name)"
        case .notFound:
            return "找不到这个 Scheme"
        case .cannotDeleteLast:
            return "至少保留一个 Scheme，不能删掉最后一个"
        }
    }
}

// MARK: - .xcscheme 导出

/// 把 Scheme 生成官方 .xcscheme XML，可复制到真 Xcode 工程的
/// xcshareddata/xcschemes/ 里用。只写 MiniXcode 真登记了的字段
/// （配置、启动参数、环境变量），不编造 Blueprint 细节之外的东西；
/// BlueprintIdentifier 用 Scheme 的 id，导入 Xcode 后如对不上
/// target 需在 Xcode 里重新选一次 target（界面里明说）。
public enum SchemeExporter {
    public static func xcschemeXML(
        scheme: MiniXcodeScheme,
        projectName: String
    ) -> String {
        let blueprintID = scheme.id.uuidString
        let buildableReference = """
                <BuildableReference
                   BuildableIdentifier = "primary"
                   BlueprintIdentifier = "\(blueprintID)"
                   BuildableName = "\(xmlEscaped(projectName)).app"
                   BlueprintName = "\(xmlEscaped(projectName))"
                   ReferencedContainer = "container:\(xmlEscaped(projectName)).xcodeproj">
                </BuildableReference>
        """
        var lines: [String] = []
        lines.append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
        lines.append("<Scheme LastUpgradeVersion = \"1500\" version = \"1.7\">")
        lines.append("   <BuildAction parallelizeBuildables = \"YES\" buildImplicitDependencies = \"YES\">")
        lines.append("      <BuildActionEntries>")
        lines.append("         <BuildActionEntry buildForTesting = \"YES\" buildForRunning = \"YES\" buildForProfiling = \"YES\" buildForArchiving = \"YES\" buildForAnalyzing = \"YES\">")
        lines.append(buildableReference)
        lines.append("         </BuildActionEntry>")
        lines.append("      </BuildActionEntries>")
        lines.append("   </BuildAction>")
        lines.append("   <LaunchAction")
        lines.append("      buildConfiguration = \"\(scheme.runConfiguration.displayName)\"")
        lines.append("      selectedDebuggerIdentifier = \"Xcode.DebuggerFoundation.Debugger.LLDB\"")
        lines.append("      selectedLauncherIdentifier = \"Xcode.DebuggerFoundation.Launcher.LLDB\"")
        lines.append("      launchStyle = \"0\"")
        lines.append("      useCustomWorkingDirectory = \"NO\"")
        lines.append("      ignoresPersistentStateOnLaunch = \"NO\"")
        lines.append("      debugDocumentVersioning = \"YES\"")
        lines.append("      debugServiceExtension = \"internal\"")
        lines.append("      allowLocationSimulation = \"YES\">")
        lines.append("      <BuildableProductRunnable runnableDebuggingMode = \"0\">")
        lines.append(buildableReference)
        lines.append("      </BuildableProductRunnable>")
        if !scheme.launchArguments.isEmpty {
            lines.append("      <CommandLineArguments>")
            for argument in scheme.launchArguments {
                lines.append("         <CommandLineArgument")
                lines.append("            argument = \"\(xmlEscaped(argument.value))\"")
                lines.append("            isEnabled = \"\(argument.isEnabled ? "YES" : "NO")\">")
                lines.append("         </CommandLineArgument>")
            }
            lines.append("      </CommandLineArguments>")
        }
        if !scheme.environmentVariables.isEmpty {
            lines.append("      <EnvironmentVariables>")
            for variable in scheme.environmentVariables {
                lines.append("         <EnvironmentVariable")
                lines.append("            key = \"\(xmlEscaped(variable.name))\"")
                lines.append("            value = \"\(xmlEscaped(variable.value))\"")
                lines.append("            isEnabled = \"\(variable.isEnabled ? "YES" : "NO")\">")
                lines.append("         </EnvironmentVariable>")
            }
            lines.append("      </EnvironmentVariables>")
        }
        lines.append("   </LaunchAction>")
        lines.append("   <ArchiveAction")
        lines.append("      buildConfiguration = \"\(scheme.archiveConfiguration.displayName)\"")
        lines.append("      revealArchiveInOrganizer = \"YES\">")
        lines.append("   </ArchiveAction>")
        lines.append("</Scheme>")
        return lines.joined(separator: "\n")
    }

    static func xmlEscaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
