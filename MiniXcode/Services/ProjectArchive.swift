import Compression
import Foundation

// MARK: - 项目 ZIP 导出 / 导入
//
// 导出：项目全部文本文件打包成标准 ZIP（DEFLATE 压缩，压不动的
// 文件自动 stored），顶层一个以项目名命名的文件夹，另带
// `.minixcode/project.json` 元数据（Bundle ID / 模板 / 最低系统 /
// SPM 依赖 / Scheme），在 MiniXcode 里重新导入可完整还原；
// 用 Finder / GitHub / 其它工具解压就是普通源码文件夹。
// 注意元数据含 Scheme 启动参数与环境变量，分享前请自行检查。
//
// 导入：解析中央目录（支持 stored / DEFLATE、data descriptor、
// ZIP64、带注释的 ZIP，如 GitHub 下载的源码包与 Finder 压缩包），
// 只把文本文件存为本地项目（项目模型是文本的，二进制存不进去）：
// - 路径穿越（`../`、绝对路径、盘符、反斜杠穿越）一律跳过计数；
// - `__MACOSX/`、`.DS_Store`、`._*`、`.git/`、`.build/`、
//   `DerivedData/` 等垃圾/构建产物跳过计数；
// - 二进制（NUL / 非 UTF-8，UTF-16 的 .strings 可转）跳过计数；
// - 单文件 / 总量 / 条目数有上限（防 zip 炸弹），超限跳过计数；
// - CRC 或声明大小对不上 = 压缩包损坏，整体报错不产生半个项目；
// - 加密条目、符号链接、不支持的压缩方式（如 bzip2）跳过计数；
// - 全部文件同在一个顶层文件夹时去掉该层（GitHub 源码包口径）；
// - 项目名优先元数据，其次顶层文件夹、Info.plist 显示名、
//   ZIP 文件名；Bundle ID 优先元数据，其次 Info.plist 真值。
// 空文件夹无法在文本项目模型里表示，导入时不保留（界面明说）。

/// 导入上限。项目模型是内存里的文本，超限文件跳过并计数汇报，
/// 不静默丢、也不让一个 zip 炸弹把 App 撑爆。
public struct ProjectArchiveLimits: Equatable {
    /// 中央目录条目总数上限（超过整体报错）。
    public var maxEntries = 5000
    /// 最终导入的文本文件数上限。
    public var maxFileCount = 2000
    /// 单文件解压后上限。
    public var maxFileBytes = 4 * 1024 * 1024
    /// 导入文本总量上限。
    public var maxTotalBytes = 64 * 1024 * 1024
    /// 实际解压检查过的字节上限（含最终跳过的二进制），
    /// 防「几千个大文件逐个解压」的 CPU 型 zip 炸弹。
    public var maxExaminedBytes = 128 * 1024 * 1024
    /// ZIP 文件本身大小上限（读进内存前先查）。
    public var maxArchiveBytes = 128 * 1024 * 1024

    public init() {}
}

public enum ProjectArchiveError: Error, Equatable, LocalizedError {
    case notAZip
    case corrupt(String)
    case unsupported(String)
    case emptyArchive
    case noTextFiles(skipped: Int)
    case tooLarge(String)
    case exportFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notAZip:
            return "这不是有效的 ZIP 文件（找不到中央目录），导入失败。"
        case .corrupt(let detail):
            return "ZIP 文件已损坏：\(detail)"
        case .unsupported(let detail):
            return "不支持这种 ZIP：\(detail)"
        case .emptyArchive:
            return "ZIP 里没有任何文件，导入失败。"
        case .noTextFiles(let skipped):
            return "ZIP 里没有可导入的文本文件"
                + "（跳过 \(skipped) 个：二进制/超大/垃圾文件等）。"
        case .tooLarge(let detail):
            return "ZIP 太大：\(detail)"
        case .exportFailed(let detail):
            return "导出 ZIP 失败：\(detail)"
        }
    }
}

/// 导出时写进 `.minixcode/project.json` 的项目元数据。
/// 字段都可选解码：老/新版本字段对不上时尽量还原，
/// 实在解析不了就按普通 ZIP 导入并在汇报里说明。
public struct ProjectArchiveManifest: Codable, Equatable {
    public var version: Int
    public var name: String?
    public var bundleIdentifier: String?
    public var template: String?
    public var minimumOSVersion: String?
    public var packageDependencies: [SPMPackageDependency]
    public var schemes: [MiniXcodeScheme]
    public var selectedSchemeID: UUID?
    public var exportedAt: Date?

    public init(
        version: Int = 1,
        name: String? = nil,
        bundleIdentifier: String? = nil,
        template: String? = nil,
        minimumOSVersion: String? = nil,
        packageDependencies: [SPMPackageDependency] = [],
        schemes: [MiniXcodeScheme] = [],
        selectedSchemeID: UUID? = nil,
        exportedAt: Date? = nil
    ) {
        self.version = version
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.template = template
        self.minimumOSVersion = minimumOSVersion
        self.packageDependencies = packageDependencies
        self.schemes = schemes
        self.selectedSchemeID = selectedSchemeID
        self.exportedAt = exportedAt
    }

    private enum CodingKeys: String, CodingKey {
        case version, name, bundleIdentifier, template
        case minimumOSVersion, packageDependencies, schemes
        case selectedSchemeID, exportedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(
            Int.self, forKey: .version
        ) ?? 1
        name = try container.decodeIfPresent(String.self, forKey: .name)
        bundleIdentifier = try container.decodeIfPresent(
            String.self, forKey: .bundleIdentifier
        )
        template = try container.decodeIfPresent(
            String.self, forKey: .template
        )
        minimumOSVersion = try container.decodeIfPresent(
            String.self, forKey: .minimumOSVersion
        )
        packageDependencies = try container.decodeIfPresent(
            [SPMPackageDependency].self, forKey: .packageDependencies
        ) ?? []
        schemes = try container.decodeIfPresent(
            [MiniXcodeScheme].self, forKey: .schemes
        ) ?? []
        selectedSchemeID = try container.decodeIfPresent(
            UUID.self, forKey: .selectedSchemeID
        )
        exportedAt = try container.decodeIfPresent(
            Date.self, forKey: .exportedAt
        )
    }
}

/// 导入时跳过的文件计数（按原因分开，汇报不静默）。
public struct ProjectArchiveSkipped: Equatable {
    /// __MACOSX / .DS_Store / .git / .build 等垃圾与构建产物。
    public var ignored = 0
    /// 二进制（NUL / 非 UTF-8）。
    public var binary = 0
    /// 超单文件/总量/数量上限。
    public var overLimit = 0
    /// 路径穿越或绝对路径。
    public var unsafePath = 0
    /// 同路径（不分大小写）重复。
    public var duplicate = 0
    /// bzip2 等不支持的压缩方式。
    public var unsupportedMethod = 0
    /// 加密条目（无法解密）。
    public var encrypted = 0
    /// 符号链接（不跟随、不落地）。
    public var symlink = 0

    public init() {}

    public var total: Int {
        ignored + binary + overLimit + unsafePath + duplicate
            + unsupportedMethod + encrypted + symlink
    }

    /// 汇报用的一句话拆分，无跳过时为空串。
    public var summaryText: String {
        var parts: [String] = []
        if ignored > 0 { parts.append("忽略文件 \(ignored) 个") }
        if binary > 0 { parts.append("二进制 \(binary) 个") }
        if overLimit > 0 { parts.append("超限 \(overLimit) 个") }
        if unsafePath > 0 { parts.append("路径不安全 \(unsafePath) 个") }
        if duplicate > 0 { parts.append("重名 \(duplicate) 个") }
        if unsupportedMethod > 0 {
            parts.append("不支持的压缩方式 \(unsupportedMethod) 个")
        }
        if encrypted > 0 { parts.append("加密 \(encrypted) 个") }
        if symlink > 0 { parts.append("符号链接 \(symlink) 个") }
        return parts.joined(separator: "、")
    }
}

/// ZIP 导入解析结果（还没落盘，WorkspaceStore 负责建项目）。
public struct ImportedZipProject: Equatable {
    public var name: String
    public var bundleIdentifier: String
    public var minimumOSVersion: String
    public var template: ProjectTemplateKind
    public var files: [ProjectFile]
    public var packageDependencies: [SPMPackageDependency]
    /// 元数据里的 Scheme（已换新 id）；无元数据时为空，
    /// 建项目时补默认 Scheme。
    public var schemes: [MiniXcodeScheme]
    public var selectedSchemeID: UUID?
    public var skipped: ProjectArchiveSkipped
    /// 是否用上了 .minixcode/project.json 元数据。
    public var manifestUsed: Bool
    /// 元数据文件在但解析不了（已按普通 ZIP 导入）。
    public var manifestIgnored: Bool
    /// 去掉的顶层文件夹名（GitHub 源码包口径），没有为 nil。
    public var strippedRootFolder: String?

    public var summary: String {
        var text = "已从 ZIP 导入「\(name)」：\(files.count) 个文件"
        if manifestUsed {
            text += "，含 MiniXcode 元数据（Bundle ID / 依赖 / Scheme 已还原）"
        } else if manifestIgnored {
            text += "；元数据文件解析不了，已按普通 ZIP 导入"
        }
        if let strippedRootFolder {
            text += "；已去掉顶层文件夹「\(strippedRootFolder)」"
        }
        if skipped.total > 0 {
            text += "；跳过 \(skipped.total) 个（\(skipped.summaryText)）"
        }
        return text + "。"
    }
}

/// ZIP 导出结果（数据 + 建议文件名，界面走 fileExporter 落盘）。
public struct ProjectZipExport: Equatable {
    public var data: Data
    public var fileName: String
    public var fileCount: Int
    /// 路径不安全/与元数据重名等被排除的文件数。
    public var skippedCount: Int
    public var projectName: String

    public var summary: String {
        let size = ByteCountFormatter.string(
            fromByteCount: Int64(data.count), countStyle: .file
        )
        var text = "已导出「\(projectName)」为 ZIP：\(fileCount) 个文件，"
            + "\(size)（DEFLATE 压缩，含 .minixcode/project.json 元数据）"
        if skippedCount > 0 {
            text += "；\(skippedCount) 个文件因路径不安全或与元数据重名未导出"
        }
        return text + "。"
    }
}

public enum ProjectArchiver {
    /// 元数据在项目内的相对路径（导出写、导入认）。
    public static let manifestRelativePath = ".minixcode/project.json"
    private static let manifestMaxBytes = 1024 * 1024

    // MARK: 导出

    /// 项目名 → ZIP 文件名（去掉路径分隔符等非法字符）。
    public static func suggestedFileName(forProjectName name: String) -> String {
        "\(sanitizedFolderName(name)).zip"
    }

    /// 项目名 → ZIP 内顶层文件夹名。
    static func sanitizedFolderName(_ name: String) -> String {
        var result = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while result.hasPrefix(".") { result.removeFirst() }
        result = result.trimmingCharacters(in: .whitespaces)
        if result.isEmpty || result == "." || result == ".." {
            result = "MiniXcodeProject"
        }
        return result
    }

    /// 把项目打包成 ZIP 数据。文件时间用各自 modifiedAt，
    /// 同一项目同一时刻重复导出字节一致（可复现）。
    public static func export(
        project: MiniXcodeProject,
        now: Date = Date()
    ) throws -> ProjectZipExport {
        let folder = sanitizedFolderName(project.name)
        let manifest = ProjectArchiveManifest(
            name: project.name,
            bundleIdentifier: project.bundleIdentifier,
            template: project.template.rawValue,
            minimumOSVersion: project.minimumOSVersion,
            packageDependencies: project.packageDependencies,
            schemes: project.schemes,
            selectedSchemeID: project.selectedSchemeID,
            exportedAt: now
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData: Data
        do {
            manifestData = try encoder.encode(manifest)
        } catch {
            throw ProjectArchiveError.exportFailed(
                "元数据编码失败：\(error.localizedDescription)"
            )
        }

        var skipped = 0
        var fileEntries: [ZipEntryInput] = [
            ZipEntryInput(
                path: "\(folder)/\(manifestRelativePath)",
                data: manifestData,
                modifiedAt: now,
                isDirectory: false
            )
        ]
        var seenPaths: Set<String> = [manifestRelativePath.lowercased()]
        // 同路径重复时后者覆盖前者（模型本不该有重复，兜底不报错）。
        var deduped: [String: ProjectFile] = [:]
        var order: [String] = []
        for file in project.files {
            guard let path = normalizedEntryPath(file.relativePath) else {
                skipped += 1
                continue
            }
            if deduped[path] == nil { order.append(path) }
            deduped[path] = file
        }
        var exportedCount = 0
        for path in order.sorted() {
            guard let file = deduped[path] else { continue }
            guard !seenPaths.contains(path.lowercased()) else {
                skipped += 1
                continue
            }
            seenPaths.insert(path.lowercased())
            fileEntries.append(ZipEntryInput(
                path: "\(folder)/\(path)",
                data: Data(file.content.utf8),
                modifiedAt: file.modifiedAt,
                isDirectory: false
            ))
            exportedCount += 1
        }
        guard exportedCount > 0 else {
            throw ProjectArchiveError.exportFailed(
                "项目里没有可导出的文件（文件为空或路径都不安全）"
            )
        }

        // 补目录条目（Finder 等工具对显式目录更友好）。
        var directories: Set<String> = ["\(folder)/"]
        for entry in fileEntries {
            let components = entry.path.split(separator: "/").map(String.init)
            var prefix = ""
            for component in components.dropLast() {
                prefix = prefix.isEmpty
                    ? component : "\(prefix)/\(component)"
                directories.insert("\(prefix)/")
            }
        }
        let directoryEntries = directories.sorted().map {
            ZipEntryInput(
                path: $0, data: Data(), modifiedAt: now, isDirectory: true
            )
        }
        let entries = (directoryEntries + fileEntries)
            .sorted { $0.path < $1.path }
        let data = try ZipWriter.write(entries: entries)
        return ProjectZipExport(
            data: data,
            fileName: suggestedFileName(forProjectName: project.name),
            fileCount: exportedCount,
            skippedCount: skipped,
            projectName: project.name
        )
    }

    // MARK: 导入

    /// 解析 ZIP 数据为项目（不落盘）。
    /// - fileName: ZIP 文件名，项目名兜底用（可为空）。
    public static func importProject(
        data: Data,
        fileName: String = "",
        now: Date = Date(),
        limits: ProjectArchiveLimits = ProjectArchiveLimits()
    ) throws -> ImportedZipProject {
        guard data.count <= limits.maxArchiveBytes else {
            throw ProjectArchiveError.tooLarge(
                "ZIP 文件 \(data.count / 1024 / 1024) MB 超过上限 "
                    + "\(limits.maxArchiveBytes / 1024 / 1024) MB"
            )
        }
        let central = try ZipReader.readCentralDirectory(
            data: data, maxEntries: limits.maxEntries
        )
        guard !central.isEmpty else {
            throw ProjectArchiveError.emptyArchive
        }

        var skipped = ProjectArchiveSkipped()
        // 第一遍：分类（目录忽略、垃圾/不安全路径跳过计数）。
        struct Candidate {
            var entry: ZipCentralEntry
            var path: String
        }
        var candidates: [Candidate] = []
        for entry in central {
            if entry.isDirectory { continue }
            guard let path = normalizedEntryPath(entry.name) else {
                skipped.unsafePath += 1
                continue
            }
            if isIgnoredPath(path) {
                skipped.ignored += 1
                continue
            }
            candidates.append(Candidate(entry: entry, path: path))
        }
        guard !candidates.isEmpty else {
            throw ProjectArchiveError.noTextFiles(skipped: skipped.total)
        }

        // 全部文件同在一个顶层文件夹 → 去掉该层。
        var strippedRoot: String?
        let firstComponents = candidates.map {
            $0.path.split(separator: "/").first.map(String.init) ?? ""
        }
        if candidates.allSatisfy({ $0.path.contains("/") }),
           let root = firstComponents.first,
           root != ".minixcode",
           firstComponents.allSatisfy({ $0 == root }) {
            strippedRoot = root
            candidates = candidates.map { candidate in
                Candidate(
                    entry: candidate.entry,
                    path: String(candidate.path.dropFirst(root.count + 1))
                )
            }
        }
        candidates.sort { $0.path < $1.path }

        // 第二遍：逐个解压校验、文本判定、限额。
        var manifest: ProjectArchiveManifest?
        var manifestIgnored = false
        var files: [ProjectFile] = []
        var seenPaths: Set<String> = []
        var acceptedBytes = 0
        var examinedBytes = 0
        for candidate in candidates {
            let entry = candidate.entry
            let path = candidate.path
            let isManifest = path == manifestRelativePath
            if seenPaths.contains(path.lowercased()) {
                skipped.duplicate += 1
                continue
            }
            seenPaths.insert(path.lowercased())
            if entry.isEncrypted {
                skipped.encrypted += 1
                continue
            }
            if entry.isSymlink {
                skipped.symlink += 1
                continue
            }
            guard entry.method == 0 || entry.method == 8 else {
                skipped.unsupportedMethod += 1
                continue
            }
            let declared = entry.uncompressedSize
            if isManifest {
                guard declared <= UInt64(manifestMaxBytes) else {
                    manifestIgnored = true
                    continue
                }
            } else {
                guard declared <= UInt64(limits.maxFileBytes),
                      acceptedBytes + Int(declared) <= limits.maxTotalBytes,
                      examinedBytes + Int(declared)
                        <= limits.maxExaminedBytes,
                      files.count < limits.maxFileCount else {
                    skipped.overLimit += 1
                    continue
                }
            }
            examinedBytes += Int(declared)
            // CRC/大小对不上是损坏，整体报错，不产生半个项目。
            let raw = try ZipReader.extract(entry: entry, from: data)
            if isManifest {
                manifest = decodeManifest(raw)
                if manifest == nil { manifestIgnored = true }
                continue
            }
            guard let content = decodeText(raw) else {
                skipped.binary += 1
                continue
            }
            acceptedBytes += Int(declared)
            files.append(ProjectFile(
                relativePath: path,
                content: content,
                modifiedAt: entry.modifiedAt ?? now
            ))
        }
        guard !files.isEmpty else {
            throw ProjectArchiveError.noTextFiles(skipped: skipped.total)
        }
        files.sort { $0.relativePath < $1.relativePath }

        // 元数据还原（依赖/Scheme 过滤不合法条目并换新 id，
        // 同一个 zip 导入两次不串台）。
        var dependencies: [SPMPackageDependency] = []
        var schemes: [MiniXcodeScheme] = []
        var selectedSchemeID: UUID?
        if let manifest {
            var identities: Set<String> = []
            for dependency in manifest.packageDependencies
            where dependency.isValid
                && !identities.contains(dependency.identity) {
                identities.insert(dependency.identity)
                dependencies.append(SPMPackageDependency(
                    url: dependency.url,
                    requirement: dependency.requirement,
                    products: dependency.products
                ))
            }
            var schemeNames: Set<String> = []
            for scheme in manifest.schemes where scheme.isValid {
                let key = scheme.name.lowercased()
                guard !schemeNames.contains(key) else { continue }
                schemeNames.insert(key)
                let copy = scheme.duplicated(name: scheme.name)
                if scheme.id == manifest.selectedSchemeID {
                    selectedSchemeID = copy.id
                }
                schemes.append(copy)
            }
            if selectedSchemeID == nil {
                selectedSchemeID = schemes.first?.id
            }
        }

        let plistInfo = infoPlistInfo(in: files)
        let name = sanitizedProjectName(
            manifest?.name
                ?? strippedRoot
                ?? plistInfo.displayName
                ?? zipBaseName(fileName)
        )
        let bundleIdentifier = validBundleIdentifier(
            manifest?.bundleIdentifier
        ) ?? validBundleIdentifier(plistInfo.bundleIdentifier)
            ?? ProjectTemplateFactory.defaultBundleIdentifier(for: name)
        let minimumOS = validVersion(manifest?.minimumOSVersion)
            ?? validVersion(plistInfo.minimumOSVersion)
            ?? "16.0"
        let template = manifest?.template
            .flatMap(ProjectTemplateKind.init(rawValue:)) ?? .blank

        return ImportedZipProject(
            name: name,
            bundleIdentifier: bundleIdentifier,
            minimumOSVersion: minimumOS,
            template: template,
            files: files,
            packageDependencies: dependencies,
            schemes: schemes,
            selectedSchemeID: selectedSchemeID,
            skipped: skipped,
            manifestUsed: manifest != nil,
            manifestIgnored: manifestIgnored,
            strippedRootFolder: strippedRoot
        )
    }

    // MARK: 路径与文本判定

    /// 条目路径规范化：反斜杠转斜杠、折叠 `//` 与 `.`；
    /// 绝对路径、盘符、任何 `..` 组件、NUL 一律判不安全（nil）。
    static func normalizedEntryPath(_ raw: String) -> String? {
        guard !raw.contains("\0") else { return nil }
        let text = raw.replacingOccurrences(of: "\\", with: "/")
        guard !text.hasPrefix("/") else { return nil }
        let characters = Array(text)
        if characters.count >= 2, characters[1] == ":",
           characters[0].isLetter {
            return nil
        }
        var components: [String] = []
        for component in text.split(
            separator: "/", omittingEmptySubsequences: true
        ) {
            let part = String(component)
            if part == "." { continue }
            if part == ".." { return nil }
            components.append(part)
        }
        guard !components.isEmpty else { return nil }
        return components.joined(separator: "/")
    }

    /// 垃圾/构建产物路径（任一层出现即忽略）。
    static func isIgnoredPath(_ path: String) -> Bool {
        let components = path.split(separator: "/").map(String.init)
        let ignoredComponents: Set<String> = [
            "__MACOSX", ".git", ".build", "DerivedData",
        ]
        if components.contains(where: { ignoredComponents.contains($0) }) {
            return true
        }
        guard let base = components.last else { return true }
        return base == ".DS_Store" || base.hasPrefix("._")
    }

    /// 文本解码：UTF-8 严格解码，UTF-16（带 BOM，常见于
    /// .strings）转码；含 NUL 或解不开判二进制（nil）。
    static func decodeText(_ data: Data) -> String? {
        if data.count >= 2 {
            let bytes = [UInt8](data.prefix(2))
            if (bytes[0] == 0xFF && bytes[1] == 0xFE)
                || (bytes[0] == 0xFE && bytes[1] == 0xFF) {
                guard let text = String(data: data, encoding: .utf16),
                      !text.contains("\0") else { return nil }
                return text
            }
        }
        guard !data.contains(0),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return text
    }

    // MARK: 元数据与命名兜底

    private static func decodeManifest(
        _ data: Data
    ) -> ProjectArchiveManifest? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ProjectArchiveManifest.self, from: data)
    }

    private struct PlistInfo {
        var displayName: String?
        var bundleIdentifier: String?
        var minimumOSVersion: String?
    }

    /// 从最浅的 Info.plist 读显示名/Bundle ID/最低系统。
    /// 值是 `$(...)` 变量的当没有（真 Xcode 工程常见）。
    private static func infoPlistInfo(in files: [ProjectFile]) -> PlistInfo {
        let candidates = files
            .filter { $0.fileName == "Info.plist" }
            .sorted {
                $0.relativePath.split(separator: "/").count
                    < $1.relativePath.split(separator: "/").count
            }
        for file in candidates {
            guard let data = file.content.data(using: .utf8),
                  let object = try? PropertyListSerialization
                    .propertyList(from: data, format: nil),
                  let dict = object as? [String: Any] else { continue }
            func string(_ key: String) -> String? {
                guard let value = dict[key] as? String,
                      !value.contains("$(") else { return nil }
                let trimmed = value.trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
                return trimmed.isEmpty ? nil : trimmed
            }
            return PlistInfo(
                displayName: string("CFBundleDisplayName")
                    ?? string("CFBundleName"),
                bundleIdentifier: string("CFBundleIdentifier"),
                minimumOSVersion: string("MinimumOSVersion")
                    ?? string("LSMinimumSystemVersion")
            )
        }
        return PlistInfo()
    }

    static func sanitizedProjectName(_ raw: String?) -> String {
        var name = (raw ?? "")
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        name = name.trimmingCharacters(in: .whitespaces)
        if name.count > 80 { name = String(name.prefix(80)) }
        return name.isEmpty ? "Imported Project" : name
    }

    private static func zipBaseName(_ fileName: String) -> String? {
        var base = (fileName as NSString).lastPathComponent
        if base.lowercased().hasSuffix(".zip") {
            base = String(base.dropLast(4))
        }
        let trimmed = base.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func validBundleIdentifier(
        _ value: String?
    ) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains("$("),
              trimmed.allSatisfy({
                  $0.isLetter || $0.isNumber || $0 == "." || $0 == "-"
              }) else { return nil }
        return trimmed
    }

    private static func validVersion(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ".")
        guard !parts.isEmpty, parts.count <= 3,
              parts.allSatisfy({
                  !$0.isEmpty && $0.allSatisfy(\.isNumber)
              }) else { return nil }
        return trimmed
    }
}

// MARK: - ZIP 写入（stored / DEFLATE）

struct ZipEntryInput {
    var path: String
    var data: Data
    var modifiedAt: Date
    var isDirectory: Bool
}

/// 内存版 ZIP 写入器：local header + central directory + EOCD。
/// 文件先试 DEFLATE（Compression 框架 raw deflate），
/// 压不小就 stored。无 ZIP64：超 4 GB / 65535 条明确报错。
enum ZipWriter {
    static func write(entries: [ZipEntryInput]) throws -> Data {
        guard entries.count <= 65_535 else {
            throw ProjectArchiveError.exportFailed(
                "文件数 \(entries.count) 超过 ZIP 上限 65535"
            )
        }
        var output = Data()
        var central = Data()
        for entry in entries {
            let nameBytes = Data(entry.path.utf8)
            guard nameBytes.count <= 65_535 else {
                throw ProjectArchiveError.exportFailed(
                    "路径太长，无法写入 ZIP：\(entry.path)"
                )
            }
            guard entry.data.count <= Int(UInt32.max),
                  output.count <= Int(UInt32.max) else {
                throw ProjectArchiveError.exportFailed(
                    "项目超过 4 GB，无 ZIP64 无法打包"
                )
            }
            let crc = CRC32.checksum(of: entry.data)
            var method: UInt16 = 0
            var payload = entry.data
            if !entry.isDirectory, entry.data.count >= 64,
               let compressed = ZipDeflate.compress(entry.data),
               compressed.count < entry.data.count {
                method = 8
                payload = compressed
            }
            let (dosTime, dosDate) = ZipDOSDate.encode(entry.modifiedAt)
            let localOffset = UInt32(output.count)

            var header = Data()
            header.appendUInt32(0x0403_4B50)
            header.appendUInt16(20)          // version needed
            header.appendUInt16(0x0800)      // UTF-8 文件名
            header.appendUInt16(method)
            header.appendUInt16(dosTime)
            header.appendUInt16(dosDate)
            header.appendUInt32(crc)
            header.appendUInt32(UInt32(payload.count))
            header.appendUInt32(UInt32(entry.data.count))
            header.appendUInt16(UInt16(nameBytes.count))
            header.appendUInt16(0)           // extra
            header.append(nameBytes)
            output.append(header)
            output.append(payload)

            var record = Data()
            record.appendUInt32(0x0201_4B50)
            record.appendUInt16(20)          // version made by
            record.appendUInt16(20)          // version needed
            record.appendUInt16(0x0800)
            record.appendUInt16(method)
            record.appendUInt16(dosTime)
            record.appendUInt16(dosDate)
            record.appendUInt32(crc)
            record.appendUInt32(UInt32(payload.count))
            record.appendUInt32(UInt32(entry.data.count))
            record.appendUInt16(UInt16(nameBytes.count))
            record.appendUInt16(0)           // extra
            record.appendUInt16(0)           // comment
            record.appendUInt16(0)           // disk
            record.appendUInt16(0)           // internal attributes
            let unixMode: UInt32 = entry.isDirectory
                ? 0o40755 : 0o100644
            record.appendUInt32(unixMode << 16)
            record.appendUInt32(localOffset)
            record.append(nameBytes)
            central.append(record)
        }
        guard output.count <= Int(UInt32.max),
              central.count <= Int(UInt32.max) else {
            throw ProjectArchiveError.exportFailed(
                "项目超过 4 GB，无 ZIP64 无法打包"
            )
        }
        let centralOffset = UInt32(output.count)
        output.append(central)
        var end = Data()
        end.appendUInt32(0x0605_4B50)
        end.appendUInt16(0)
        end.appendUInt16(0)
        end.appendUInt16(UInt16(entries.count))
        end.appendUInt16(UInt16(entries.count))
        end.appendUInt32(UInt32(central.count))
        end.appendUInt32(centralOffset)
        end.appendUInt16(0)                  // comment
        output.append(end)
        return output
    }
}

// MARK: - ZIP 读取（中央目录为准）

struct ZipCentralEntry {
    var name: String
    var flags: UInt16
    var method: UInt16
    var crc32: UInt32
    var compressedSize: UInt64
    var uncompressedSize: UInt64
    var localHeaderOffset: UInt64
    var externalAttributes: UInt32
    var modifiedAt: Date?

    var isDirectory: Bool {
        if name.hasSuffix("/") || name.hasSuffix("\\") { return true }
        let mode = externalAttributes >> 16
        return mode != 0 && (mode & 0o170000) == 0o040000
    }

    var isEncrypted: Bool { flags & 0x0001 != 0 }

    var isSymlink: Bool {
        let mode = externalAttributes >> 16
        return mode != 0 && (mode & 0o170000) == 0o120000
    }
}

/// 中央目录解析 + 条目提取。支持 data descriptor（本地头
/// 大小为 0、以中央目录为准）、ZIP64（EOCD64 + extra 字段）、
/// 尾部注释；分卷 ZIP 明说不支持。
enum ZipReader {
    static func readCentralDirectory(
        data: Data,
        maxEntries: Int
    ) throws -> [ZipCentralEntry] {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else {
            throw ProjectArchiveError.notAZip
        }
        // 从尾部找 EOCD（注释最长 65535 字节）。
        var eocdOffset: Int?
        let searchFloor = max(0, bytes.count - 22 - 65_535)
        var index = bytes.count - 22
        while index >= searchFloor {
            if readUInt32(bytes, index) == 0x0605_4B50,
               index + 22 + Int(readUInt16(bytes, index + 20))
                   == bytes.count {
                eocdOffset = index
                break
            }
            index -= 1
        }
        guard let eocd = eocdOffset else {
            throw ProjectArchiveError.notAZip
        }
        let diskNumber = readUInt16(bytes, eocd + 4)
        let centralDisk = readUInt16(bytes, eocd + 6)
        var entryCount = UInt64(readUInt16(bytes, eocd + 10))
        var centralSize = UInt64(readUInt32(bytes, eocd + 12))
        var centralOffset = UInt64(readUInt32(bytes, eocd + 16))
        let entriesThisDisk = readUInt16(bytes, eocd + 8)
        guard diskNumber == 0, centralDisk == 0 else {
            throw ProjectArchiveError.unsupported("分卷（多磁盘）ZIP")
        }
        if entryCount == 0xFFFF || centralSize == 0xFFFF_FFFF
            || centralOffset == 0xFFFF_FFFF {
            let zip64 = try readZip64End(bytes: bytes, eocdOffset: eocd)
            entryCount = zip64.entryCount
            centralSize = zip64.centralSize
            centralOffset = zip64.centralOffset
        } else if entriesThisDisk != UInt16(entryCount) {
            throw ProjectArchiveError.unsupported("分卷（多磁盘）ZIP")
        }
        guard entryCount <= UInt64(maxEntries) else {
            throw ProjectArchiveError.tooLarge(
                "ZIP 有 \(entryCount) 个条目，超过上限 \(maxEntries)"
            )
        }
        guard centralOffset <= UInt64(bytes.count),
              centralSize <= UInt64(bytes.count) - centralOffset else {
            throw ProjectArchiveError.corrupt("中央目录超出文件范围")
        }

        var entries: [ZipCentralEntry] = []
        entries.reserveCapacity(Int(entryCount))
        var cursor = Int(centralOffset)
        let centralEnd = cursor + Int(centralSize)
        for _ in 0..<entryCount {
            guard cursor + 46 <= centralEnd,
                  readUInt32(bytes, cursor) == 0x0201_4B50 else {
                throw ProjectArchiveError.corrupt("中央目录条目不完整")
            }
            let flags = readUInt16(bytes, cursor + 8)
            let method = readUInt16(bytes, cursor + 10)
            let dosTime = readUInt16(bytes, cursor + 12)
            let dosDate = readUInt16(bytes, cursor + 14)
            let crc = readUInt32(bytes, cursor + 16)
            var compressedSize = UInt64(readUInt32(bytes, cursor + 20))
            var uncompressedSize = UInt64(readUInt32(bytes, cursor + 24))
            let nameLength = Int(readUInt16(bytes, cursor + 28))
            let extraLength = Int(readUInt16(bytes, cursor + 30))
            let commentLength = Int(readUInt16(bytes, cursor + 32))
            let diskStart = readUInt16(bytes, cursor + 34)
            let externalAttributes = readUInt32(bytes, cursor + 38)
            var localOffset = UInt64(readUInt32(bytes, cursor + 42))
            let nameStart = cursor + 46
            let extraStart = nameStart + nameLength
            let recordEnd = extraStart + extraLength + commentLength
            guard recordEnd <= centralEnd else {
                throw ProjectArchiveError.corrupt("中央目录条目超出范围")
            }
            guard diskStart == 0 || diskStart == 0xFFFF else {
                throw ProjectArchiveError.unsupported("分卷（多磁盘）ZIP")
            }
            // ZIP64 extra：饱和字段按 未压缩/压缩/本地偏移/磁盘
            // 的顺序依次出现 8/8/8/4 字节真值。
            if uncompressedSize == 0xFFFF_FFFF
                || compressedSize == 0xFFFF_FFFF
                || localOffset == 0xFFFF_FFFF || diskStart == 0xFFFF {
                var extraCursor = extraStart
                let extraEnd = extraStart + extraLength
                var zip64Values: [UInt8] = []
                while extraCursor + 4 <= extraEnd {
                    let fieldID = readUInt16(bytes, extraCursor)
                    let fieldSize = Int(
                        readUInt16(bytes, extraCursor + 2)
                    )
                    let valueStart = extraCursor + 4
                    guard valueStart + fieldSize <= extraEnd else {
                        throw ProjectArchiveError.corrupt(
                            "ZIP64 扩展字段不完整"
                        )
                    }
                    if fieldID == 0x0001 {
                        zip64Values = Array(
                            bytes[valueStart..<(valueStart + fieldSize)]
                        )
                    }
                    extraCursor = valueStart + fieldSize
                }
                var valueCursor = 0
                func nextUInt64() throws -> UInt64 {
                    guard valueCursor + 8 <= zip64Values.count else {
                        throw ProjectArchiveError.corrupt(
                            "ZIP64 扩展字段缺少真值"
                        )
                    }
                    let value = readUInt64(zip64Values, valueCursor)
                    valueCursor += 8
                    return value
                }
                if uncompressedSize == 0xFFFF_FFFF {
                    uncompressedSize = try nextUInt64()
                }
                if compressedSize == 0xFFFF_FFFF {
                    compressedSize = try nextUInt64()
                }
                if localOffset == 0xFFFF_FFFF {
                    localOffset = try nextUInt64()
                }
                if diskStart == 0xFFFF {
                    guard valueCursor + 4 <= zip64Values.count,
                          readUInt32(zip64Values, valueCursor) == 0 else {
                        throw ProjectArchiveError.unsupported(
                            "分卷（多磁盘）ZIP"
                        )
                    }
                }
            }
            let nameData = Data(bytes[nameStart..<extraStart])
            entries.append(ZipCentralEntry(
                name: decodeEntryName(nameData, flags: flags),
                flags: flags,
                method: method,
                crc32: crc,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localOffset,
                externalAttributes: externalAttributes,
                modifiedAt: ZipDOSDate.decode(time: dosTime, date: dosDate)
            ))
            cursor = recordEnd
        }
        return entries
    }

    /// 提取一个条目并严格核对大小与 CRC。
    static func extract(
        entry: ZipCentralEntry,
        from data: Data
    ) throws -> Data {
        let bytes = [UInt8](data)
        guard entry.localHeaderOffset <= UInt64(bytes.count),
              Int(entry.localHeaderOffset) + 30 <= bytes.count else {
            throw ProjectArchiveError.corrupt(
                "条目 \(entry.name) 的本地头超出文件范围"
            )
        }
        let local = Int(entry.localHeaderOffset)
        guard readUInt32(bytes, local) == 0x0403_4B50 else {
            throw ProjectArchiveError.corrupt(
                "条目 \(entry.name) 的本地头签名不对"
            )
        }
        let nameLength = Int(readUInt16(bytes, local + 26))
        let extraLength = Int(readUInt16(bytes, local + 28))
        let dataStart = local + 30 + nameLength + extraLength
        guard dataStart <= bytes.count,
              entry.compressedSize <= UInt64(bytes.count - dataStart)
        else {
            throw ProjectArchiveError.corrupt(
                "条目 \(entry.name) 的数据超出文件范围"
            )
        }
        let payload = Data(
            bytes[dataStart..<(dataStart + Int(entry.compressedSize))]
        )
        let raw: Data
        switch entry.method {
        case 0:
            raw = payload
        case 8:
            raw = try ZipDeflate.decompress(
                payload,
                expectedSize: entry.uncompressedSize,
                entryName: entry.name
            )
        default:
            throw ProjectArchiveError.unsupported(
                "条目 \(entry.name) 的压缩方式 \(entry.method)"
            )
        }
        guard UInt64(raw.count) == entry.uncompressedSize else {
            throw ProjectArchiveError.corrupt(
                "条目 \(entry.name) 解压大小与声明不符"
            )
        }
        guard CRC32.checksum(of: raw) == entry.crc32 else {
            throw ProjectArchiveError.corrupt(
                "条目 \(entry.name) 的 CRC 校验不通过"
            )
        }
        return raw
    }

    private static func readZip64End(
        bytes: [UInt8],
        eocdOffset: Int
    ) throws -> (entryCount: UInt64, centralSize: UInt64,
                  centralOffset: UInt64) {
        // EOCD 前 20 字节是 ZIP64 locator。
        let locator = eocdOffset - 20
        guard locator >= 0,
              readUInt32(bytes, locator) == 0x0706_4B50 else {
            throw ProjectArchiveError.corrupt("找不到 ZIP64 定位记录")
        }
        let recordOffset = readUInt64(bytes, locator + 8)
        let totalDisks = readUInt32(bytes, locator + 16)
        guard totalDisks <= 1 else {
            throw ProjectArchiveError.unsupported("分卷（多磁盘）ZIP")
        }
        guard recordOffset <= UInt64(bytes.count),
              Int(recordOffset) + 56 <= bytes.count else {
            throw ProjectArchiveError.corrupt("ZIP64 结束记录超出范围")
        }
        let record = Int(recordOffset)
        guard readUInt32(bytes, record) == 0x0606_4B50 else {
            throw ProjectArchiveError.corrupt("ZIP64 结束记录签名不对")
        }
        let diskNumber = readUInt32(bytes, record + 16)
        let centralDisk = readUInt32(bytes, record + 20)
        let entriesThisDisk = readUInt64(bytes, record + 24)
        let entryCount = readUInt64(bytes, record + 32)
        guard diskNumber == 0, centralDisk == 0,
              entriesThisDisk == entryCount else {
            throw ProjectArchiveError.unsupported("分卷（多磁盘）ZIP")
        }
        return (
            entryCount: entryCount,
            centralSize: readUInt64(bytes, record + 40),
            centralOffset: readUInt64(bytes, record + 48)
        )
    }

    /// 条目名解码：UTF-8 标记或本身是合法 UTF-8 就按 UTF-8，
    /// 否则有损解码（老式 GBK 文件名可能乱码，内容不受影响）。
    private static func decodeEntryName(
        _ data: Data,
        flags: UInt16
    ) -> String {
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        return String(decoding: data, as: UTF8.self)
    }

    // 小端读取（调用方已保证范围）。
    private static func readUInt16(_ bytes: [UInt8], _ offset: Int)
        -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32(_ bytes: [UInt8], _ offset: Int)
        -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func readUInt64(_ bytes: [UInt8], _ offset: Int)
        -> UInt64 {
        var value: UInt64 = 0
        for shift in 0..<8 {
            value |= UInt64(bytes[offset + shift]) << (shift * 8)
        }
        return value
    }
}

// MARK: - DEFLATE（Compression 框架 raw deflate）

enum ZipDeflate {
    /// 压缩；失败返回 nil（调用方回退 stored）。
    static func compress(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        let streamPointer = UnsafeMutablePointer<compression_stream>
            .allocate(capacity: 1)
        defer { streamPointer.deallocate() }
        guard compression_stream_init(
            streamPointer, COMPRESSION_STREAM_ENCODE, COMPRESSION_ZLIB
        ) == COMPRESSION_STATUS_OK else { return nil }
        defer { _ = compression_stream_destroy(streamPointer) }

        var output = Data()
        var outputBuffer = [UInt8](repeating: 0, count: 64 * 1024)
        var succeeded = false
        data.withUnsafeBytes { rawBuffer in
            guard let sourceBase = rawBuffer
                .bindMemory(to: UInt8.self).baseAddress else { return }
            streamPointer.pointee.src_ptr = sourceBase
            streamPointer.pointee.src_size = data.count
            var finished = false
            while !finished {
                let produced: Int? = outputBuffer
                    .withUnsafeMutableBufferPointer { destination in
                        guard let destinationBase = destination
                            .baseAddress else { return nil }
                        streamPointer.pointee.dst_ptr = destinationBase
                        streamPointer.pointee.dst_size = destination.count
                        let flags = Int32(
                            COMPRESSION_STREAM_FINALIZE.rawValue
                        )
                        let status = compression_stream_process(
                            streamPointer, flags
                        )
                        let written = destination.count
                            - streamPointer.pointee.dst_size
                        switch status {
                        case COMPRESSION_STATUS_END:
                            finished = true
                        case COMPRESSION_STATUS_OK:
                            if written == 0 { return nil }
                        default:
                            return nil
                        }
                        return written
                    }
                guard let produced else { return }
                if produced > 0 {
                    output.append(
                        contentsOf: outputBuffer.prefix(produced)
                    )
                }
            }
            succeeded = streamPointer.pointee.src_size == 0
        }
        return succeeded ? output : nil
    }

    /// 解压并严格核对声明大小（超了立刻报错，防 zip 炸弹）。
    static func decompress(
        _ data: Data,
        expectedSize: UInt64,
        entryName: String
    ) throws -> Data {
        if expectedSize == 0, data.isEmpty {
            return Data()
        }
        guard !data.isEmpty else {
            throw ProjectArchiveError.corrupt(
                "条目 \(entryName) 的压缩数据为空"
            )
        }
        let streamPointer = UnsafeMutablePointer<compression_stream>
            .allocate(capacity: 1)
        defer { streamPointer.deallocate() }
        guard compression_stream_init(
            streamPointer, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB
        ) == COMPRESSION_STATUS_OK else {
            throw ProjectArchiveError.corrupt("解压流初始化失败")
        }
        defer { _ = compression_stream_destroy(streamPointer) }

        var output = Data()
        if expectedSize <= 64 * 1024 * 1024 {
            output.reserveCapacity(Int(expectedSize))
        }
        var outputBuffer = [UInt8](repeating: 0, count: 64 * 1024)
        var producedTotal: UInt64 = 0
        try data.withUnsafeBytes { rawBuffer in
            guard let sourceBase = rawBuffer
                .bindMemory(to: UInt8.self).baseAddress else {
                throw ProjectArchiveError.corrupt(
                    "条目 \(entryName) 的压缩数据为空"
                )
            }
            streamPointer.pointee.src_ptr = sourceBase
            streamPointer.pointee.src_size = data.count
            var finished = false
            while !finished {
                let produced: Int = try outputBuffer
                    .withUnsafeMutableBufferPointer { destination in
                        guard let destinationBase = destination
                            .baseAddress else {
                            throw ProjectArchiveError.corrupt(
                                "解压输出缓冲为空"
                            )
                        }
                        streamPointer.pointee.dst_ptr = destinationBase
                        streamPointer.pointee.dst_size = destination.count
                        let srcSizeBefore = streamPointer.pointee.src_size
                        let flags = Int32(
                            COMPRESSION_STREAM_FINALIZE.rawValue
                        )
                        let status = compression_stream_process(
                            streamPointer, flags
                        )
                        let written = destination.count
                            - streamPointer.pointee.dst_size
                        switch status {
                        case COMPRESSION_STATUS_END:
                            finished = true
                        case COMPRESSION_STATUS_OK:
                            if written == 0,
                               streamPointer.pointee.src_size
                                   == srcSizeBefore {
                                throw ProjectArchiveError.corrupt(
                                    "条目 \(entryName) 的压缩流无进展"
                                )
                            }
                            if streamPointer.pointee.src_size == 0,
                               written < destination.count {
                                throw ProjectArchiveError.corrupt(
                                    "条目 \(entryName) 的压缩流提前结束"
                                )
                            }
                        default:
                            throw ProjectArchiveError.corrupt(
                                "条目 \(entryName) 解压失败"
                            )
                        }
                        return written
                    }
                if produced > 0 {
                    producedTotal += UInt64(produced)
                    guard producedTotal <= expectedSize else {
                        throw ProjectArchiveError.corrupt(
                            "条目 \(entryName) 解压结果超过声明大小"
                        )
                    }
                    output.append(
                        contentsOf: outputBuffer.prefix(produced)
                    )
                }
            }
        }
        guard producedTotal == expectedSize else {
            throw ProjectArchiveError.corrupt(
                "条目 \(entryName) 解压得到 \(producedTotal) 字节，"
                    + "声明为 \(expectedSize)"
            )
        }
        return output
    }
}

// MARK: - DOS 时间（ZIP 时间戳，UTC 读写保证往返一致）

enum ZipDOSDate {
    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    static func encode(_ date: Date) -> (time: UInt16, date: UInt16) {
        let components = utcCalendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date
        )
        let year = min(max(components.year ?? 1980, 1980), 2107)
        let month = min(max(components.month ?? 1, 1), 12)
        let day = min(max(components.day ?? 1, 1), 31)
        let hour = min(max(components.hour ?? 0, 0), 23)
        let minute = min(max(components.minute ?? 0, 0), 59)
        let second = min(max(components.second ?? 0, 0), 59)
        let dosTime = UInt16(
            (hour << 11) | (minute << 5) | (second / 2)
        )
        let dosDate = UInt16(
            ((year - 1980) << 9) | (month << 5) | day
        )
        return (dosTime, dosDate)
    }

    static func decode(time: UInt16, date: UInt16) -> Date? {
        let year = Int(date >> 9) + 1980
        let month = Int((date >> 5) & 0x0F)
        let day = Int(date & 0x1F)
        guard (1...12).contains(month), (1...31).contains(day) else {
            return nil
        }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = Int(time >> 11)
        components.minute = Int((time >> 5) & 0x3F)
        components.second = Int(time & 0x1F) * 2
        return utcCalendar.date(from: components)
    }
}

// MARK: - Data 小端追加

private extension Data {
    mutating func appendUInt16(_ value: UInt16) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
    }

    mutating func appendUInt32(_ value: UInt32) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value >> 16))
        append(UInt8(truncatingIfNeeded: value >> 24))
    }
}
