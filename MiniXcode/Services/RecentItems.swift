import Combine
import Foundation

// MARK: - 最近项目 / 最近文件（纯逻辑 + 持久化，UI 在 QuickOpenView / ProjectsView）
//
// 对应 Xcode 的 File > Open Recent 与 ⌘⇧O Open Quickly。
// 此前项目列表只按 modifiedAt 排：打开一个旧项目看一眼不改
// 任何文件，它就永远沉在下面；重开项目也总是回到第一个
// Swift 文件。这里单独记「打开过什么、什么时候打开的」：
// - 最近项目：按打开顺序（MRU），与修改时间无关；
// - 最近文件：跨项目一份 MRU 列表，键是 (projectID, 相对路径)，
//   重开项目时恢复该项目最近打开的文件；
// - 快速打开：在当前项目全部文件 + 其他项目的最近文件里做
//   模糊匹配排序（文件名精确/前缀/子串优先于子序列，
//   驼峰首字母、路径片段、多词都认），最近打开的加权靠前。
//
// 诚实边界：只记本机打开记录，不同步、不读系统最近文档；
// 项目/文件被删后条目会被清掉（删除时即时清，打开时发现
// 对不上也清并如实报错），不留点开是空的假条目。

/// 一条最近项目记录。只存 id 与打开时间，项目名等展示信息
/// 读 ProjectStore 的真值，不在这里复制一份会过期的。
struct RecentProjectEntry: Codable, Equatable, Identifiable {
    var projectID: UUID
    var lastOpenedAt: Date

    var id: UUID { projectID }
}

/// 一条最近文件记录。相对路径是键的一部分：文件改名时由
/// renameFile 同步更新，Git 切分支等整树替换后由 prune 清理。
struct RecentFileEntry: Codable, Equatable, Identifiable {
    var projectID: UUID
    var relativePath: String
    var lastOpenedAt: Date

    var id: String { "\(projectID.uuidString)/\(relativePath)" }

    var fileName: String {
        (relativePath as NSString).lastPathComponent
    }

    /// 所在文件夹相对路径，根目录文件为空串。
    var directoryPath: String {
        (relativePath as NSString).deletingLastPathComponent
    }
}

/// 最近记录存储：JSON 落盘（与 projects.json 同目录），
/// 重启不丢。记录失败（磁盘问题）不挡打开文件本身：
/// 内存里照常更新、返回 false 并记下错误，下次成功落盘
/// 时整份写回。文件损坏时按空记录启动、不崩，错误留痕。
final class RecentItemsStore: ObservableObject {
    static let maxProjects = 12
    static let maxFiles = 50

    @Published private(set) var projects: [RecentProjectEntry] = []
    @Published private(set) var files: [RecentFileEntry] = []
    /// 最近一次落盘/读取失败的原因；成功后清掉。
    @Published private(set) var lastPersistenceError: String?

    let storageURL: URL

    private struct Persisted: Codable {
        var version: Int
        var projects: [RecentProjectEntry]
        var files: [RecentFileEntry]
    }

    init(
        storageURL: URL = RecentItemsStore.defaultStorageURL(),
        loadImmediately: Bool = true
    ) {
        self.storageURL = storageURL
        if loadImmediately {
            load()
        }
    }

    static func defaultStorageURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MiniXcode", isDirectory: true)
            .appendingPathComponent("recent-items.json")
    }

    // MARK: 记录（MRU：重复打开移到最前，不产生两条）

    @discardableResult
    func recordProject(id: UUID, now: Date = Date()) -> Bool {
        var updated = projects.filter { $0.projectID != id }
        updated.insert(
            RecentProjectEntry(projectID: id, lastOpenedAt: now), at: 0
        )
        return commit(
            projects: Array(updated.prefix(Self.maxProjects)),
            files: files
        )
    }

    @discardableResult
    func recordFile(
        projectID: UUID, relativePath: String, now: Date = Date()
    ) -> Bool {
        let path = relativePath.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !path.isEmpty else { return false }
        var updated = files.filter {
            !($0.projectID == projectID && $0.relativePath == path)
        }
        updated.insert(
            RecentFileEntry(
                projectID: projectID,
                relativePath: path,
                lastOpenedAt: now
            ),
            at: 0
        )
        return commit(
            projects: projects,
            files: Array(updated.prefix(Self.maxFiles))
        )
    }

    // MARK: 清理（删项目/删文件/改名/整树替换后同步）

    func removeProject(id: UUID) {
        let updatedProjects = projects.filter { $0.projectID != id }
        let updatedFiles = files.filter { $0.projectID != id }
        guard updatedProjects.count != projects.count
            || updatedFiles.count != files.count else { return }
        commit(projects: updatedProjects, files: updatedFiles)
    }

    func removeFile(projectID: UUID, relativePath: String) {
        removeFiles(projectID: projectID, relativePaths: [relativePath])
    }

    func removeFiles(projectID: UUID, relativePaths: [String]) {
        let paths = Set(relativePaths)
        guard !paths.isEmpty else { return }
        let updated = files.filter {
            !($0.projectID == projectID && paths.contains($0.relativePath))
        }
        guard updated.count != files.count else { return }
        commit(projects: projects, files: updated)
    }

    /// 文件改名/移动：最近记录跟到新路径，打开时间与名次不变；
    /// 新路径已有条目时只留靠前的一条，不重复。
    func renameFile(projectID: UUID, from oldPath: String, to newPath: String) {
        guard oldPath != newPath,
              files.contains(where: {
                  $0.projectID == projectID && $0.relativePath == oldPath
              }) else { return }
        var seen = Set<String>()
        var updated: [RecentFileEntry] = []
        for entry in files {
            var entry = entry
            if entry.projectID == projectID,
               entry.relativePath == oldPath {
                entry.relativePath = newPath
            }
            let key = entry.id
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            updated.append(entry)
        }
        commit(projects: projects, files: updated)
    }

    func clearProjects() {
        guard !projects.isEmpty else { return }
        commit(projects: [], files: files)
    }

    func clearFiles() {
        guard !files.isEmpty else { return }
        commit(projects: projects, files: [])
    }

    func clearAll() {
        guard !projects.isEmpty || !files.isEmpty else { return }
        commit(projects: [], files: [])
    }

    /// 按现存项目/文件清理失效条目（项目已删、文件已不在），
    /// 返回清掉的条数。validFilePathsByProject 里要包含
    /// .xcassets 这类文件夹型条目的路径，调用方负责补齐。
    @discardableResult
    func prune(
        validProjectIDs: Set<UUID>,
        validFilePathsByProject: [UUID: Set<String>]
    ) -> Int {
        let updatedProjects = projects.filter {
            validProjectIDs.contains($0.projectID)
        }
        let updatedFiles = files.filter { entry in
            validFilePathsByProject[entry.projectID]?
                .contains(entry.relativePath) == true
        }
        let removed = (projects.count - updatedProjects.count)
            + (files.count - updatedFiles.count)
        guard removed > 0 else { return 0 }
        commit(projects: updatedProjects, files: updatedFiles)
        return removed
    }

    // MARK: 查询

    func recentFiles(forProjectID projectID: UUID) -> [RecentFileEntry] {
        files.filter { $0.projectID == projectID }
    }

    /// 某项目最近打开的文件路径（重开项目恢复它）。
    func mostRecentFilePath(forProjectID projectID: UUID) -> String? {
        files.first { $0.projectID == projectID }?.relativePath
    }

    /// 全局最近文件里的名次（0 起），快速打开加权用。
    func recentRank(projectID: UUID, relativePath: String) -> Int? {
        files.firstIndex {
            $0.projectID == projectID && $0.relativePath == relativePath
        }
    }

    // MARK: 持久化

    func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            projects = []
            files = []
            return
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let persisted = try decoder.decode(Persisted.self, from: data)
            projects = Array(persisted.projects.prefix(Self.maxProjects))
            files = Array(persisted.files.prefix(Self.maxFiles))
            lastPersistenceError = nil
        } catch {
            // 损坏不崩、不假装有记录：按空启动，原因留痕；
            // 下一次记录会整份覆写，损坏文件不无限卡住功能。
            projects = []
            files = []
            lastPersistenceError = error.localizedDescription
        }
    }

    /// 内存先更新（打开文件不被磁盘问题挡住），落盘结果
    /// 用返回值 + lastPersistenceError 如实汇报。
    @discardableResult
    private func commit(
        projects newProjects: [RecentProjectEntry],
        files newFiles: [RecentFileEntry]
    ) -> Bool {
        projects = newProjects
        files = newFiles
        do {
            let directory = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(Persisted(
                version: 1, projects: newProjects, files: newFiles
            ))
            try data.write(to: storageURL, options: [.atomic])
            lastPersistenceError = nil
            return true
        } catch {
            lastPersistenceError = error.localizedDescription
            return false
        }
    }
}

// MARK: - 相对时间文案

enum RecentTimeText {
    /// 「刚刚 / 5 分钟前 / 3 小时前 / 2 天前 / 2026-12-20」。
    /// 自己算而不是 RelativeDateTimeFormatter：文案可测、
    /// 不随系统语言包漂移；超过 30 天给日期，不写「47 天前」。
    static func text(
        for date: Date, now: Date = Date(), chinese: Bool = true
    ) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 {
            return chinese ? "刚刚" : "just now"
        }
        let minutes = Int(seconds / 60)
        if minutes < 60 {
            return chinese ? "\(minutes) 分钟前" : "\(minutes)m ago"
        }
        let hours = minutes / 60
        if hours < 24 {
            return chinese ? "\(hours) 小时前" : "\(hours)h ago"
        }
        let days = hours / 24
        if days < 30 {
            return chinese ? "\(days) 天前" : "\(days)d ago"
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: date)
    }
}

// MARK: - 快速打开（模糊匹配排序，纯逻辑）

/// 一个可快速打开的候选：当前项目的全部文件，或其他项目
/// 的最近文件（打开时切项目）。recentRank 是全局最近名次。
struct QuickOpenCandidate: Equatable, Identifiable {
    var projectID: UUID
    var projectName: String
    var relativePath: String
    var isCurrentProject: Bool
    /// 已在标签栏打开（当前项目才有意义）。
    var isOpen: Bool = false
    var recentRank: Int?

    var id: String { "\(projectID.uuidString)/\(relativePath)" }
    var fileName: String {
        (relativePath as NSString).lastPathComponent
    }
    var directoryPath: String {
        (relativePath as NSString).deletingLastPathComponent
    }
}

struct QuickOpenResult: Equatable, Identifiable {
    var candidate: QuickOpenCandidate
    var score: Int
    /// 命中的字符在 relativePath 里的 UTF-16 区间（已合并
    /// 相邻段），UI 高亮直接用；空查询时为空。
    var matchedRanges: [NSRange]

    var id: String { candidate.id }
    var isRecent: Bool { candidate.recentRank != nil }
}

struct QuickOpenOutcome: Equatable {
    var results: [QuickOpenResult] = []
    /// 截断前的命中总数，UI 明示「共 N 个，只显示前 M 个」。
    var totalMatched: Int = 0
    var isTruncated: Bool { totalMatched > results.count }
}

enum QuickOpen {
    static let defaultLimit = 100

    /// 模糊搜索。query 按空白拆词、每词都要命中（路径词
    /// 如 "views/home" 整词匹配）；不区分大小写。
    /// 排序：文件名精确 > 前缀 > 子串 > 路径子串 > 子序列，
    /// 同档里连续命中、词边界/驼峰首字母、短路径靠前；
    /// 最近打开与已打开标签小幅加权（只重排接近的候选，
    /// 不把子序列命中顶到精确命中前面）。空查询按最近
    /// 名次排（没打开过的按路径），给「最近文件」列表用。
    static func search(
        candidates: [QuickOpenCandidate],
        query: String,
        limit: Int = defaultLimit
    ) -> QuickOpenOutcome {
        let tokens = query
            .split(whereSeparator: { $0.isWhitespace })
            .map { $0.lowercased() }
        var scored: [QuickOpenResult] = []
        scored.reserveCapacity(candidates.count)
        for candidate in candidates {
            if tokens.isEmpty {
                scored.append(QuickOpenResult(
                    candidate: candidate,
                    score: boost(for: candidate),
                    matchedRanges: []
                ))
                continue
            }
            var total = 0
            var ranges: [NSRange] = []
            var matchedAll = true
            for token in tokens {
                guard let hit = scoreToken(
                    token, path: candidate.relativePath
                ) else {
                    matchedAll = false
                    break
                }
                total += hit.score
                ranges.append(contentsOf: hit.ranges)
            }
            guard matchedAll else { continue }
            scored.append(QuickOpenResult(
                candidate: candidate,
                score: total + boost(for: candidate),
                matchedRanges: mergeRanges(ranges)
            ))
        }
        scored.sort(by: isOrderedBefore)
        let totalMatched = scored.count
        return QuickOpenOutcome(
            results: Array(scored.prefix(max(0, limit))),
            totalMatched: totalMatched
        )
    }

    private static func boost(for candidate: QuickOpenCandidate) -> Int {
        var value = 0
        if let rank = candidate.recentRank {
            value += max(0, 120 - rank * 12)
        }
        if candidate.isOpen { value += 60 }
        if candidate.isCurrentProject { value += 40 }
        return value
    }

    private static func isOrderedBefore(
        _ lhs: QuickOpenResult, _ rhs: QuickOpenResult
    ) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        let lhsRank = lhs.candidate.recentRank ?? Int.max
        let rhsRank = rhs.candidate.recentRank ?? Int.max
        if lhsRank != rhsRank { return lhsRank < rhsRank }
        if lhs.candidate.relativePath.count
            != rhs.candidate.relativePath.count {
            return lhs.candidate.relativePath.count
                < rhs.candidate.relativePath.count
        }
        let byPath = lhs.candidate.relativePath
            .localizedCaseInsensitiveCompare(rhs.candidate.relativePath)
        if byPath != .orderedSame { return byPath == .orderedAscending }
        return lhs.candidate.projectName
            .localizedCaseInsensitiveCompare(rhs.candidate.projectName)
            == .orderedAscending
    }

    // MARK: 单词打分

    private struct TokenHit {
        var score: Int
        var ranges: [NSRange]
    }

    /// 一词对一条路径的得分与命中区间；子序列都对不上返回 nil。
    /// 分档（档差远大于最近加权上限 220，保证档位不被加权翻盘）：
    /// 文件名精确 10000 / 去扩展名精确 9500 / 文件名前缀 8000 /
    /// 文件名子串 6000 / 路径子串 5000 / 文件名子序列 3000+ /
    /// 路径子序列 1000+，档内按位置与路径长度微调。
    private static func scoreToken(
        _ token: String, path: String
    ) -> TokenHit? {
        let fileName = (path as NSString).lastPathComponent
        let fileNameStart = path.count - fileName.count
        let lowerPath = path.lowercased()
        let lowerName = fileName.lowercased()
        let stem = (fileName as NSString).deletingPathExtension
            .lowercased()
        let lengthPenalty = min(path.count, 80)

        if lowerName == token {
            return TokenHit(
                score: 10000 - lengthPenalty,
                ranges: [utf16Range(
                    in: path, charRange: fileNameStart..<path.count
                )]
            )
        }
        if stem == token {
            return TokenHit(
                score: 9500 - lengthPenalty,
                ranges: [utf16Range(
                    in: path,
                    charRange: fileNameStart
                        ..< (fileNameStart + stem.count)
                )]
            )
        }
        if lowerName.hasPrefix(token) {
            return TokenHit(
                score: 8000 - lengthPenalty,
                ranges: [utf16Range(
                    in: path,
                    charRange: fileNameStart
                        ..< (fileNameStart + token.count)
                )]
            )
        }
        if let range = lowerName.range(of: token) {
            let offset = lowerName.distance(
                from: lowerName.startIndex, to: range.lowerBound
            )
            return TokenHit(
                score: 6000 - offset * 10 - lengthPenalty,
                ranges: [utf16Range(
                    in: path,
                    charRange: (fileNameStart + offset)
                        ..< (fileNameStart + offset + token.count)
                )]
            )
        }
        if let range = lowerPath.range(of: token) {
            let offset = lowerPath.distance(
                from: lowerPath.startIndex, to: range.lowerBound
            )
            return TokenHit(
                score: 5000 - offset * 5 - lengthPenalty,
                ranges: [utf16Range(
                    in: path,
                    charRange: offset..<(offset + token.count)
                )]
            )
        }
        // 子序列：DP 找得分最高的对齐（连续/边界/驼峰加分，
        // 跳字扣分），文件名内的对齐另加一档。
        guard let alignment = bestSubsequenceAlignment(
            token: Array(token), path: path
        ) else { return nil }
        let withinFileName = alignment.charIndices.allSatisfy {
            $0 >= fileNameStart
        }
        let base = withinFileName ? 3000 : 1000
        return TokenHit(
            score: base + alignment.score - lengthPenalty,
            ranges: alignment.charIndices.map {
                utf16Range(in: path, charRange: $0..<($0 + 1))
            }
        )
    }

    private struct Alignment {
        var score: Int
        var charIndices: [Int]
    }

    /// 子序列最优对齐（动态规划）：token 每字必须按序命中
    /// path 一字；命中得分 = 基础 10 + 连续 15 + 词边界
    /// （/ . _ - 空格之后或驼峰小写→大写处）20，命中之间
    /// 每跳一字扣 1（单段最多扣 20）。路径与词都很短，
    /// O(词长 × 路径长) 对上千文件也够快。
    private static func bestSubsequenceAlignment(
        token: [Character], path: String
    ) -> Alignment? {
        let chars = Array(path)
        let lowerChars = Array(path.lowercased())
        guard !token.isEmpty, token.count <= chars.count else {
            return nil
        }
        // 先贪心验存在性，不存在直接走人，省掉 DP。
        var probe = 0
        for char in lowerChars where probe < token.count {
            if char == token[probe] { probe += 1 }
        }
        guard probe == token.count else { return nil }

        func isBoundary(_ index: Int) -> Bool {
            if index == 0 { return true }
            let previous = chars[index - 1]
            if "/._- ".contains(previous) { return true }
            return previous.isLowercase && chars[index].isUppercase
        }
        func charScore(_ index: Int) -> Int {
            10 + (isBoundary(index) ? 20 : 0)
        }

        // dp[t][i]：token 前 t 字对齐、且第 t 字命中 path[i]
        // 时的最高分；parent 记前一命中位置用于回溯区间。
        let unreachable = Int.min / 4
        var dp = [[Int]](
            repeating: [Int](repeating: unreachable, count: chars.count),
            count: token.count
        )
        var parent = [[Int]](
            repeating: [Int](repeating: -1, count: chars.count),
            count: token.count
        )
        for i in chars.indices where lowerChars[i] == token[0] {
            dp[0][i] = charScore(i) - min(i, 20)
        }
        if token.count > 1 {
            for t in 1..<token.count {
                // bestPrev：dp[t-1][j] + j（跳字扣分可化成
                // 与 j 无关的常数项，单段扣分上限另行钳制
                // 时用逐个比较保正确，路径短不怕 O(n²)）。
                for i in chars.indices where lowerChars[i] == token[t] {
                    var best = unreachable
                    var bestJ = -1
                    for j in 0..<i where dp[t - 1][j] != unreachable {
                        let gap = i - j - 1
                        var value = dp[t - 1][j] - min(gap, 20)
                        if gap == 0 { value += 15 }
                        if value > best {
                            best = value
                            bestJ = j
                        }
                    }
                    if bestJ >= 0 {
                        dp[t][i] = best + charScore(i)
                        parent[t][i] = bestJ
                    }
                }
            }
        }
        let lastRow = dp[token.count - 1]
        guard let bestIndex = lastRow.indices.max(by: {
            lastRow[$0] < lastRow[$1]
        }), lastRow[bestIndex] != unreachable else { return nil }
        var indices: [Int] = []
        var cursor = bestIndex
        for t in stride(from: token.count - 1, through: 0, by: -1) {
            indices.append(cursor)
            cursor = parent[t][cursor]
        }
        return Alignment(
            score: lastRow[bestIndex],
            charIndices: indices.reversed()
        )
    }

    // MARK: 区间工具（字符下标 ↔ UTF-16）

    private static func utf16Range(
        in path: String, charRange: Range<Int>
    ) -> NSRange {
        let chars = Array(path)
        let clampedLower = max(0, min(charRange.lowerBound, chars.count))
        let clampedUpper = max(
            clampedLower, min(charRange.upperBound, chars.count)
        )
        let location = chars[..<clampedLower]
            .reduce(0) { $0 + String($1).utf16.count }
        let length = chars[clampedLower..<clampedUpper]
            .reduce(0) { $0 + String($1).utf16.count }
        return NSRange(location: location, length: length)
    }

    /// 排序后合并相邻/重叠区间，高亮段不碎。
    private static func mergeRanges(_ ranges: [NSRange]) -> [NSRange] {
        let sorted = ranges
            .filter { $0.length > 0 }
            .sorted { $0.location < $1.location }
        var merged: [NSRange] = []
        for range in sorted {
            if let last = merged.last,
               range.location <= last.location + last.length {
                let end = max(
                    last.location + last.length,
                    range.location + range.length
                )
                merged[merged.count - 1] = NSRange(
                    location: last.location,
                    length: end - last.location
                )
            } else {
                merged.append(range)
            }
        }
        return merged
    }
}
