import Foundation

// MARK: - Archive 归档与导出（Product → Archive）
//
// 与 XcodeArchive.swift 分清：那个是「解析上传的 Xcode 安装包
// .aea/.xip 并提取 SDK」；本文件是「把自己构建出的 .app 做成
// .xcarchive 并导出」，对应官方 Xcode 的 Product → Archive 与
// Organizer 里的 Distribute / Export。
//
// 真做的事情（纯文件操作，不依赖编译器后端）：
// - 按官方 .xcarchive 布局组装：Info.plist（ArchiveVersion /
//   ApplicationProperties / CreationDate / Name / SchemeName）
//   + Products/Applications/<App>.app（真复制构建产物）。
// - ApplicationProperties 的 Bundle ID / 版本从 .app 自己的
//   Info.plist 读，不信调用方传的元数据对不上也照写。
// - 从归档里再导出 IPA（IPAPackager 真打包）、把整个
//   .xcarchive 打成 ZIP 分享/存「文件」、生成 ExportOptions.plist
//   （给 Mac 上 xcodebuild -exportArchive 用）。
// - 扫描/删除已有归档（Organizer 式列表的数据源）。
//
// 诚实边界：
// - 没有 dSYM：编译器后端不产出调试符号，归档里不放假的
//   .app.dSYM，manifest 与界面明说。官方归档通常有 dSYMs/。
// - 不做分发签名：导出 IPA 保持构建时的签名状态（已签名/
//   未签名如实标注），不会因为选了 App Store Connect 方式
//   就假装换了分发证书。ExportOptions.plist 只是给 Mac
//   真导出时用的配置文件，生成它不等于已上传/已分发。
// - 额外放一份 MiniXcodeArchive.json 记录来源（配置/目标/
//   签名状态/后端），官方 Xcode 忽略未知文件，不影响打开。

/// 构建用途：Run（工具栏 ▶）与 Archive（Product → Archive）。
/// Archive 用 Scheme 的 Archive 配置（默认 Release，无 -D DEBUG），
/// 优化等级取该配置的默认值（Release → -O、Debug → -Onone），
/// 与 Scheme 里 Run 的优化等级分开，日志里明说用的哪套。
public enum BuildPurpose: String, Codable, CaseIterable, Equatable, Sendable {
    case run
    case archive

    public func displayName(chinese: Bool) -> String {
        switch self {
        case .run: return chinese ? "构建" : "Build"
        case .archive: return chinese ? "Archive 归档" : "Archive"
        }
    }

    /// 该用途在 Scheme 里对应的构建配置。
    public func configuration(in scheme: MiniXcodeScheme?) -> BuildConfiguration {
        switch self {
        case .run: return scheme?.runConfiguration ?? .debug
        case .archive: return scheme?.archiveConfiguration ?? .release
        }
    }

    /// 该用途的优化等级：Run 用 Scheme 登记值，
    /// Archive 用 Archive 配置的默认值（不借用 Run 的 -Onone）。
    public func optimization(in scheme: MiniXcodeScheme?) -> CompilerOptimization {
        switch self {
        case .run:
            return scheme?.optimization ?? .none
        case .archive:
            return configuration(in: scheme).defaultOptimization
        }
    }
}

/// 导出方式（对应 Organizer Distribute 的选项与
/// ExportOptions.plist 的 method）。只影响生成的
/// ExportOptions.plist 与界面说明，不改变本地 IPA 的签名。
public enum ArchiveExportMethod: String, CaseIterable, Equatable, Sendable {
    case development
    case adHoc = "ad-hoc"
    case appStoreConnect = "app-store-connect"

    public func displayName(chinese: Bool) -> String {
        switch self {
        case .development:
            return chinese ? "Development（开发/侧载）" : "Development"
        case .adHoc:
            return chinese ? "Ad Hoc（指定设备分发）" : "Ad Hoc"
        case .appStoreConnect:
            return chinese ? "App Store Connect（上架）" : "App Store Connect"
        }
    }

    public func detail(chinese: Bool) -> String {
        switch self {
        case .development:
            return chinese
                ? "给自己的设备侧载/调试用；免费 Apple ID 只能走这条。"
                : "For sideloading/debugging on your own devices; "
                    + "the only route for a free Apple ID."
        case .adHoc:
            return chinese
                ? "给描述文件里登记的指定设备分发，需要付费开发者账号。"
                : "Distribution to devices registered in the profile; "
                    + "needs a paid developer account."
        case .appStoreConnect:
            return chinese
                ? "上传 App Store Connect 上架，需要付费开发者账号；"
                    + "MiniXcode 不上传，只生成导出配置。"
                : "Upload to App Store Connect; needs a paid account. "
                    + "MiniXcode does not upload, it only writes the "
                    + "export options."
        }
    }
}

/// ExportOptions.plist 的内容模型（xcodebuild -exportArchive 用）。
public struct ArchiveExportOptions: Equatable, Sendable {
    public var method: ArchiveExportMethod
    /// 团队 ID；nil 时不写 teamID 键（xcodebuild 会报错提示补，
    /// 不编造一个假团队 ID 塞进去）。
    public var teamIdentifier: String?
    public var bundleIdentifier: String
    /// 描述文件名称（手动签名时）；nil 表示自动签名。
    public var provisioningProfileName: String?

    public init(
        method: ArchiveExportMethod = .development,
        teamIdentifier: String? = nil,
        bundleIdentifier: String,
        provisioningProfileName: String? = nil
    ) {
        self.method = method
        self.teamIdentifier = teamIdentifier
        self.bundleIdentifier = bundleIdentifier
        self.provisioningProfileName = provisioningProfileName
    }

    public var signingStyle: String {
        provisioningProfileName == nil ? "automatic" : "manual"
    }

    /// 生成 ExportOptions.plist（XML）。只写真知道的键：
    /// method / signingStyle / teamID（有才写）/
    /// provisioningProfiles（手动签名才写）。
    public func plistData() throws -> Data {
        var plist: [String: Any] = [
            "method": method.rawValue,
            "signingStyle": signingStyle,
            "stripSwiftSymbols": true,
            "compileBitcode": false,
        ]
        if let teamIdentifier,
           !teamIdentifier.trimmingCharacters(in: .whitespaces).isEmpty {
            plist["teamID"] = teamIdentifier
        }
        if let provisioningProfileName,
           !provisioningProfileName.isEmpty {
            plist["provisioningProfiles"] = [
                bundleIdentifier: provisioningProfileName,
            ]
        }
        return try PropertyListSerialization.data(
            fromPropertyList: plist, format: .xml, options: 0
        )
    }

    public func plistText() throws -> String {
        String(decoding: try plistData(), as: UTF8.self)
    }
}

/// 归档来源记录（MiniXcodeArchive.json）。
public struct ProductArchiveManifest: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var projectName: String
    public var schemeName: String
    public var bundleIdentifier: String
    public var marketingVersion: String
    public var buildVersion: String
    /// Archive 配置，如 "Release"。
    public var configuration: String
    public var optimizationFlag: String
    /// 真机目标标签，如「我的 iPhone」。
    public var destination: String
    public var isSigned: Bool
    public var backendName: String
    public var createdAt: Date
    /// 诚实注记：无 dSYM、签名状态、未做分发签名等。
    public var notes: [String]

    public init(
        schemaVersion: Int = 1,
        projectName: String,
        schemeName: String,
        bundleIdentifier: String,
        marketingVersion: String,
        buildVersion: String,
        configuration: String,
        optimizationFlag: String,
        destination: String,
        isSigned: Bool,
        backendName: String,
        createdAt: Date,
        notes: [String]
    ) {
        self.schemaVersion = schemaVersion
        self.projectName = projectName
        self.schemeName = schemeName
        self.bundleIdentifier = bundleIdentifier
        self.marketingVersion = marketingVersion
        self.buildVersion = buildVersion
        self.configuration = configuration
        self.optimizationFlag = optimizationFlag
        self.destination = destination
        self.isSigned = isSigned
        self.backendName = backendName
        self.createdAt = createdAt
        self.notes = notes
    }
}

/// 磁盘上真实存在的 .xcarchive（扫描得到，不是登记表）。
public struct ProductArchiveArtifact: Identifiable, Equatable, Sendable {
    /// .xcarchive 目录 URL。
    public var url: URL
    public var createdAt: Date
    /// Products/Applications 下的 .app 名；找不到为 nil（如实）。
    public var appName: String?
    public var bundleIdentifier: String?
    public var marketingVersion: String?
    public var buildVersion: String?
    /// 签名状态：manifest 有记录才给值，外部拷入的归档为 nil。
    public var isSigned: Bool?
    public var byteCount: Int64

    public var id: String { url.path }
    public var fileName: String { url.lastPathComponent }

    /// 归档内 .app 的 URL（存在才返回）。
    public var appBundleURL: URL? {
        guard let appName else { return nil }
        let url = self.url
            .appendingPathComponent("Products/Applications", isDirectory: true)
            .appendingPathComponent(appName, isDirectory: true)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public var versionText: String? {
        guard let marketingVersion else { return nil }
        if let buildVersion, !buildVersion.isEmpty {
            return "\(marketingVersion) (\(buildVersion))"
        }
        return marketingVersion
    }
}

public enum ProductArchiveError: Error, Equatable, LocalizedError {
    case appBundleMissing(String)
    case appInfoPlistUnreadable(String)
    case archiveMissing(String)
    case appMissingInArchive(String)
    case ioFailure(String)

    public var errorDescription: String? {
        switch self {
        case .appBundleMissing(let name):
            return "Archive 失败：构建产物 .app 不存在（\(name)），"
                + "不生成空归档"
        case .appInfoPlistUnreadable(let detail):
            return "Archive 失败：.app 的 Info.plist 读不了（\(detail)）"
        case .archiveMissing(let name):
            return "归档不存在：\(name)"
        case .appMissingInArchive(let name):
            return "归档 \(name) 里没有 Products/Applications 下的 .app，"
                + "无法导出 IPA"
        case .ioFailure(let detail):
            return "Archive 文件读写失败：\(detail)"
        }
    }
}

public enum ProductArchiveExporter {

    public static let manifestFileName = "MiniXcodeArchive.json"

    /// 归档目录名：`<项目> <yyyy-MM-dd HH.mm>.xcarchive`，
    /// 与官方 Organizer 命名口径一致；同名由调用方加后缀避让。
    public static func archiveDirectoryName(
        projectName: String,
        date: Date
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        let base = projectName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(base.isEmpty ? "App" : base) "
            + "\(formatter.string(from: date)).xcarchive"
    }

    /// 把构建出的 .app 组装成 .xcarchive。
    ///
    /// - appBundleURL: 流水线组装好的 .app（必须真实存在）。
    /// - archivesRoot: 归档根目录（BuildCoordinator 的
    ///   <buildsRoot>/Archives），不存在会创建。
    /// 同分钟重复 Archive 自动加 -2、-3，不覆盖旧归档。
    @discardableResult
    public static func createArchive(
        appBundleURL: URL,
        projectName: String,
        schemeName: String,
        configuration: BuildConfiguration,
        optimization: CompilerOptimization,
        destination: String,
        isSigned: Bool,
        teamIdentifier: String?,
        backendName: String,
        into archivesRoot: URL,
        date: Date = Date()
    ) throws -> ProductArchiveArtifact {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: appBundleURL.path) else {
            throw ProductArchiveError.appBundleMissing(
                appBundleURL.lastPathComponent
            )
        }
        let appInfo = try readAppInfoPlist(appBundleURL: appBundleURL)
        let bundleIdentifier = appInfo["CFBundleIdentifier"] as? String ?? ""
        let marketingVersion =
            appInfo["CFBundleShortVersionString"] as? String ?? "1.0"
        let buildVersion = appInfo["CFBundleVersion"] as? String ?? "1"
        let appName = appBundleURL.lastPathComponent

        do {
            try fileManager.createDirectory(
                at: archivesRoot, withIntermediateDirectories: true
            )
            let archiveURL = uniqueURL(
                in: archivesRoot,
                fileName: archiveDirectoryName(
                    projectName: projectName, date: date
                )
            )
            let applicationsURL = archiveURL
                .appendingPathComponent(
                    "Products/Applications", isDirectory: true
                )
            try fileManager.createDirectory(
                at: applicationsURL, withIntermediateDirectories: true
            )
            try fileManager.copyItem(
                at: appBundleURL,
                to: applicationsURL.appendingPathComponent(
                    appName, isDirectory: true
                )
            )

            // 官方 .xcarchive 的 Info.plist。
            var applicationProperties: [String: Any] = [
                "ApplicationPath": "Products/Applications/\(appName)",
                "CFBundleIdentifier": bundleIdentifier,
                "CFBundleShortVersionString": marketingVersion,
                "CFBundleVersion": buildVersion,
            ]
            if isSigned, let teamIdentifier, !teamIdentifier.isEmpty {
                applicationProperties["Team"] = teamIdentifier
            }
            let archiveInfo: [String: Any] = [
                "ArchiveVersion": 2,
                "ApplicationProperties": applicationProperties,
                "CreationDate": date,
                "Name": projectName,
                "SchemeName": schemeName,
            ]
            let infoData = try PropertyListSerialization.data(
                fromPropertyList: archiveInfo, format: .xml, options: 0
            )
            try infoData.write(
                to: archiveURL.appendingPathComponent("Info.plist")
            )

            // 来源记录：无 dSYM、签名状态如实写，不冒充官方全套。
            let notes = [
                "无 dSYM：编译器后端未产出调试符号，归档未放假的 .app.dSYM",
                isSigned
                    ? "已签名（构建时签名状态，导出不换分发证书）"
                    : "未签名：导出 IPA 需用侧载工具再签名后才能安装",
                "MiniXcode 本地归档，未上传 App Store Connect",
            ]
            let manifest = ProductArchiveManifest(
                projectName: projectName,
                schemeName: schemeName,
                bundleIdentifier: bundleIdentifier,
                marketingVersion: marketingVersion,
                buildVersion: buildVersion,
                configuration: configuration.displayName,
                optimizationFlag: optimization.swiftcFlag,
                destination: destination,
                isSigned: isSigned,
                backendName: backendName,
                createdAt: date,
                notes: notes
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(manifest).write(
                to: archiveURL.appendingPathComponent(manifestFileName)
            )

            return artifact(at: archiveURL)
        } catch let error as ProductArchiveError {
            throw error
        } catch {
            throw ProductArchiveError.ioFailure(error.localizedDescription)
        }
    }

    /// 扫描归档根目录下的 .xcarchive（新在前）。
    public static func scanArchives(
        in archivesRoot: URL
    ) -> [ProductArchiveArtifact] {
        let fileManager = FileManager.default
        guard let contents = try? fileManager.contentsOfDirectory(
            at: archivesRoot,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return contents
            .filter { $0.pathExtension.lowercased() == "xcarchive" }
            .map { artifact(at: $0) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// 从单个 .xcarchive 目录读出展示信息。
    /// Info.plist / manifest 读不了的字段给 nil，不编造。
    public static func artifact(at archiveURL: URL) -> ProductArchiveArtifact {
        let fileManager = FileManager.default
        var createdAt = (try? archiveURL.resourceValues(
            forKeys: [.contentModificationDateKey]
        ))?.contentModificationDate ?? .distantPast
        var bundleIdentifier: String?
        var marketingVersion: String?
        var buildVersion: String?

        if let data = try? Data(
            contentsOf: archiveURL.appendingPathComponent("Info.plist")
        ),
           let plist = try? PropertyListSerialization.propertyList(
               from: data, format: nil
           ) as? [String: Any] {
            if let date = plist["CreationDate"] as? Date {
                createdAt = date
            }
            if let properties = plist["ApplicationProperties"]
                as? [String: Any] {
                bundleIdentifier =
                    properties["CFBundleIdentifier"] as? String
                marketingVersion =
                    properties["CFBundleShortVersionString"] as? String
                buildVersion = properties["CFBundleVersion"] as? String
            }
        }

        var isSigned: Bool?
        if let data = try? Data(
            contentsOf: archiveURL.appendingPathComponent(manifestFileName)
        ) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let manifest = try? decoder.decode(
                ProductArchiveManifest.self, from: data
            ) {
                isSigned = manifest.isSigned
                if bundleIdentifier == nil {
                    bundleIdentifier = manifest.bundleIdentifier
                }
            }
        }

        let applicationsURL = archiveURL.appendingPathComponent(
            "Products/Applications", isDirectory: true
        )
        let appName = (try? fileManager.contentsOfDirectory(
            atPath: applicationsURL.path
        ))?.first { $0.lowercased().hasSuffix(".app") }

        return ProductArchiveArtifact(
            url: archiveURL,
            createdAt: createdAt,
            appName: appName,
            bundleIdentifier: bundleIdentifier,
            marketingVersion: marketingVersion,
            buildVersion: buildVersion,
            isSigned: isSigned,
            byteCount: directoryByteCount(at: archiveURL)
        )
    }

    /// 从归档导出 IPA 到目标目录（真打包归档内的 .app），
    /// 同名自动加 -2、-3。签名状态不变，不做分发重签。
    @discardableResult
    public static func exportIPA(
        from archive: ProductArchiveArtifact,
        to directory: URL
    ) throws -> URL {
        guard FileManager.default.fileExists(atPath: archive.url.path) else {
            throw ProductArchiveError.archiveMissing(archive.fileName)
        }
        guard let appBundleURL = archive.appBundleURL else {
            throw ProductArchiveError.appMissingInArchive(archive.fileName)
        }
        let appBaseName = (archive.appName ?? "App.app")
            .replacingOccurrences(of: ".app", with: "")
        let destination = try prepareUniqueDestination(
            in: directory, fileName: "\(appBaseName).ipa"
        )
        try IPAPackager.package(appBundleURL: appBundleURL, to: destination)
        return destination
    }

    /// 把整个 .xcarchive 打成 ZIP（stored）导出，
    /// 方便存「文件」/分享给 Mac 上的 Xcode 打开。
    @discardableResult
    public static func exportArchiveZip(
        _ archive: ProductArchiveArtifact,
        to directory: URL
    ) throws -> URL {
        guard FileManager.default.fileExists(atPath: archive.url.path) else {
            throw ProductArchiveError.archiveMissing(archive.fileName)
        }
        let destination = try prepareUniqueDestination(
            in: directory, fileName: "\(archive.fileName).zip"
        )
        try zipDirectory(archive.url, to: destination)
        return destination
    }

    /// 把 ExportOptions.plist 写到目标目录（同名避让）。
    @discardableResult
    public static func exportOptionsPlist(
        _ options: ArchiveExportOptions,
        to directory: URL
    ) throws -> URL {
        let destination = try prepareUniqueDestination(
            in: directory, fileName: "ExportOptions.plist"
        )
        do {
            try options.plistData().write(to: destination)
        } catch {
            throw ProductArchiveError.ioFailure(error.localizedDescription)
        }
        return destination
    }

    public static func deleteArchive(
        _ archive: ProductArchiveArtifact
    ) throws {
        do {
            try FileManager.default.removeItem(at: archive.url)
        } catch {
            throw ProductArchiveError.ioFailure(error.localizedDescription)
        }
    }

    // MARK: - 内部

    private static func readAppInfoPlist(
        appBundleURL: URL
    ) throws -> [String: Any] {
        let infoURL = appBundleURL.appendingPathComponent("Info.plist")
        do {
            let data = try Data(contentsOf: infoURL)
            guard let plist = try PropertyListSerialization.propertyList(
                from: data, format: nil
            ) as? [String: Any] else {
                throw ProductArchiveError.appInfoPlistUnreadable(
                    "顶层不是字典"
                )
            }
            return plist
        } catch let error as ProductArchiveError {
            throw error
        } catch {
            throw ProductArchiveError.appInfoPlistUnreadable(
                error.localizedDescription
            )
        }
    }

    /// 目标目录里找一个不重名的 URL（不创建文件）。
    static func uniqueURL(in directory: URL, fileName: String) -> URL {
        let fileManager = FileManager.default
        var candidate = directory.appendingPathComponent(fileName)
        guard fileManager.fileExists(atPath: candidate.path) else {
            return candidate
        }
        let nsName = fileName as NSString
        let ext = nsName.pathExtension
        let base = ext.isEmpty ? fileName : nsName.deletingPathExtension
        var suffix = 2
        repeat {
            let name = ext.isEmpty
                ? "\(base)-\(suffix)"
                : "\(base)-\(suffix).\(ext)"
            candidate = directory.appendingPathComponent(name)
            suffix += 1
        } while fileManager.fileExists(atPath: candidate.path)
        return candidate
    }

    private static func prepareUniqueDestination(
        in directory: URL,
        fileName: String
    ) throws -> URL {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true
            )
        } catch {
            throw ProductArchiveError.ioFailure(error.localizedDescription)
        }
        return uniqueURL(in: directory, fileName: fileName)
    }

    /// 目录递归打包为 stored ZIP，条目以目录名为根
    /// （解压后还原 .xcarchive 目录结构）。
    private static func zipDirectory(
        _ directoryURL: URL,
        to destinationURL: URL
    ) throws {
        let fileManager = FileManager.default
        let rootName = directoryURL.lastPathComponent
        var entries: [(archivePath: String, fileURL: URL?, isDirectory: Bool)] = [
            ("\(rootName)/", nil, true),
        ]
        guard let enumerator = fileManager.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) else {
            throw ProductArchiveError.ioFailure(
                "无法枚举归档内容：\(rootName)"
            )
        }
        let basePath = directoryURL.standardizedFileURL.path
        for case let fileURL as URL in enumerator {
            let isDirectory = (try? fileURL.resourceValues(
                forKeys: [.isDirectoryKey]
            ))?.isDirectory ?? false
            let relative = String(
                fileURL.standardizedFileURL.path
                    .dropFirst(basePath.count + 1)
            )
            guard !relative.isEmpty else { continue }
            entries.append((
                archivePath: "\(rootName)/\(relative)"
                    + (isDirectory ? "/" : ""),
                fileURL: isDirectory ? nil : fileURL,
                isDirectory: isDirectory
            ))
        }
        entries.sort { $0.archivePath < $1.archivePath }
        do {
            try StoredZipWriter.write(entries: entries, to: destinationURL)
        } catch let error as CompilerBridgeError {
            throw ProductArchiveError.ioFailure(
                error.errorDescription ?? error.localizedDescription
            )
        }
    }

    private static func directoryByteCount(at url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: []
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            total += Int64(
                (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?
                    .fileSize ?? 0
            )
        }
        return total
    }
}
