import Foundation

// MARK: - GitHub 仓库导入（与 PocketCommit 打通）
//
// PocketCommit 负责登录 GitHub、看 Actions、下 IPA；MiniXcode 这边填
// owner/repo 把仓库文件树拉下来存为本地项目编辑。两个 App 沙盒隔离，
// 登录态/token 不能共享，所以这里走 GitHub 公开 API 免登录拉取：
// 只支持公开仓库（未登录限额 60 次/小时），私有仓库如实报错不假装。
// 拉取链路：GET /repos/{o}/{r} 拿默认分支 →
// GET /repos/{o}/{r}/git/trees/{branch}?recursive=1 拿文件树 →
// raw.githubusercontent.com 逐个拉文本文件内容。
// 二进制/超大文件跳过并计数汇报，不静默丢。

public struct GitHubRepoRef: Equatable {
    public var owner: String
    public var repo: String

    public init(owner: String, repo: String) {
        self.owner = owner
        self.repo = repo
    }

    public var slug: String { "\(owner)/\(repo)" }

    /// 接受 "owner/repo"、"https://github.com/owner/repo(.git)"、
    /// "git@github.com:owner/repo.git"；其余返回 nil。
    public static func parse(_ input: String) -> GitHubRepoRef? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("git@github.com:") {
            text = String(text.dropFirst("git@github.com:".count))
        } else if let range = text.range(of: "github.com/") {
            text = String(text[range.upperBound...])
        }
        if text.hasSuffix(".git") {
            text = String(text.dropLast(4))
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let owner = String(parts[0])
        let repo = String(parts[1])
        guard isValidOwner(owner), isValidRepo(repo) else { return nil }
        return GitHubRepoRef(owner: owner, repo: repo)
    }

    private static func isValidOwner(_ value: String) -> Bool {
        // GitHub 用户名：字母数字与单连字符，不以连字符开头/结尾。
        guard !value.isEmpty, value.count <= 39,
              !value.hasPrefix("-"), !value.hasSuffix("-"),
              !value.contains("--") else { return false }
        return value.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
    }

    private static func isValidRepo(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 100,
              value != ".", value != ".." else { return false }
        return value.allSatisfy {
            $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "."
        }
    }
}

public enum GitHubImportError: Error, Equatable, LocalizedError {
    case invalidRef(String)
    case repoNotFound(String)
    case rateLimited
    case httpStatus(Int)
    case network(String)
    case noTextFiles(String)
    case malformedResponse(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRef(let input):
            return "「\(input)」不是有效的仓库，填 owner/repo 形式（如 Liu-bits/PocketCommit）。"
        case .repoNotFound(let slug):
            return "找不到仓库 \(slug)：不存在，或是私有仓库（免登录只能导入公开仓库）。"
        case .rateLimited:
            return "GitHub 未登录限额已用完（60 次/小时），等一会儿再试。"
        case .httpStatus(let code):
            return "GitHub 返回 HTTP \(code)，导入失败。"
        case .network(let message):
            return "网络请求失败：\(message)"
        case .noTextFiles(let slug):
            return "仓库 \(slug) 里没有可导入的文本文件（二进制/超大文件已跳过）。"
        case .malformedResponse(let detail):
            return "GitHub 返回的数据解析失败：\(detail)"
        }
    }
}

/// 可注入的传输层，测试用假实现，不真连网。
public protocol GitHubTransport {
    func get(_ url: URL) async throws -> (data: Data, statusCode: Int)
}

public struct URLSessionGitHubTransport: GitHubTransport {
    public init() {}

    public func get(_ url: URL) async throws -> (data: Data, statusCode: Int) {
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MiniXcode", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (data, code)
        } catch {
            throw GitHubImportError.network(error.localizedDescription)
        }
    }
}

public struct ImportedGitHubProject: Equatable {
    public var ref: GitHubRepoRef
    public var branch: String
    public var files: [ProjectFile]
    /// 跳过的文件数（二进制/超大/超数量上限）。
    public var skippedCount: Int
    /// GitHub 文件树被截断（超大仓库），导入的只是部分。
    public var treeTruncated: Bool

    public var summary: String {
        var text = "已导入 \(ref.slug)（分支 \(branch)）：\(files.count) 个文件"
        if skippedCount > 0 {
            text += "，跳过 \(skippedCount) 个（二进制/超大）"
        }
        if treeTruncated {
            text += "；仓库过大，文件树被 GitHub 截断，只导入了部分"
        }
        return text + "。"
    }
}

public struct GitHubImporter {
    public var transport: any GitHubTransport
    /// 单文件上限：编辑器只装文本，超大文件跳过。
    public var maxFileBytes = 512 * 1024
    public var maxFileCount = 300
    public var maxTotalBytes = 20 * 1024 * 1024

    public init(transport: any GitHubTransport = URLSessionGitHubTransport()) {
        self.transport = transport
    }

    /// 文本类扩展名白名单；无扩展名的常见文本文件按文件名认。
    static let textExtensions: Set<String> = [
        "swift", "m", "mm", "h", "c", "cpp", "cc", "cxx", "hpp", "hh",
        "hxx", "kt", "java",
        "js", "ts", "tsx", "jsx", "json", "plist", "xml", "yml", "yaml",
        "toml", "md", "txt", "html", "css", "sh", "py", "rb", "go", "rs",
        "storyboard", "xib", "entitlements", "xcconfig", "gitignore",
        "gitattributes", "lock", "gradle", "properties", "strings",
        "xcsettings", "pbxproj", "xcscheme", "resolved", "metal",
    ]
    static let textFileNames: Set<String> = [
        "podfile", "gemfile", "makefile", "dockerfile", "license",
        "readme", "changelog", "authors", "notice", "cartfile",
        "package.swift", "project.yml", "project.yaml",
    ]

    public static func isImportableTextFile(path: String, size: Int?) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        if textFileNames.contains(name) { return true }
        let ext = (path as NSString).pathExtension.lowercased()
        if ext.isEmpty {
            // 无扩展名且不在已知文本名单：多半是二进制可执行文件，跳过。
            return name.hasPrefix(".") && textExtensions.contains(
                String(name.dropFirst())
            )
        }
        return textExtensions.contains(ext)
    }

    public func fetchProject(
        ref: GitHubRepoRef,
        branch requestedBranch: String? = nil,
        now: Date = Date(),
        progress: ((String) -> Void)? = nil
    ) async throws -> ImportedGitHubProject {
        let branch: String
        if let requestedBranch,
           !requestedBranch.trimmingCharacters(in: .whitespaces).isEmpty {
            branch = requestedBranch.trimmingCharacters(in: .whitespaces)
        } else {
            progress?("正在查询 \(ref.slug) 的默认分支…")
            let repoData = try await getJSON(
                url: apiURL("repos/\(ref.owner)/\(ref.repo)"),
                ref: ref
            )
            guard let dict = repoData as? [String: Any],
                  let defaultBranch = dict["default_branch"] as? String else {
                throw GitHubImportError.malformedResponse("缺少 default_branch")
            }
            branch = defaultBranch
        }

        progress?("正在拉取 \(ref.slug)@\(branch) 的文件树…")
        let encodedBranch = branch.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed
        ) ?? branch
        let treeData = try await getJSON(
            url: apiURL(
                "repos/\(ref.owner)/\(ref.repo)/git/trees/\(encodedBranch)?recursive=1"
            ),
            ref: ref
        )
        guard let treeDict = treeData as? [String: Any],
              let entries = treeDict["tree"] as? [[String: Any]] else {
            throw GitHubImportError.malformedResponse("缺少 tree 数组")
        }
        let truncated = treeDict["truncated"] as? Bool ?? false

        var candidates: [(path: String, size: Int)] = []
        var skipped = 0
        for entry in entries {
            guard entry["type"] as? String == "blob",
                  let path = entry["path"] as? String else { continue }
            let size = entry["size"] as? Int ?? 0
            guard Self.isImportableTextFile(path: path, size: size),
                  size <= maxFileBytes else {
                skipped += 1
                continue
            }
            candidates.append((path, size))
        }
        candidates.sort { $0.path < $1.path }
        if candidates.count > maxFileCount {
            skipped += candidates.count - maxFileCount
            candidates = Array(candidates.prefix(maxFileCount))
        }
        guard !candidates.isEmpty else {
            throw GitHubImportError.noTextFiles(ref.slug)
        }

        var files: [ProjectFile] = []
        var totalBytes = 0
        for (index, candidate) in candidates.enumerated() {
            if totalBytes + candidate.size > maxTotalBytes {
                skipped += candidates.count - index
                break
            }
            progress?("正在下载文件 \(index + 1)/\(candidates.count)：\(candidate.path)")
            let url = rawURL(ref: ref, branch: branch, path: candidate.path)
            let (data, status) = try await transport.get(url)
            if status == 403 || status == 429 {
                throw GitHubImportError.rateLimited
            }
            guard status == 200 else {
                skipped += 1
                continue
            }
            guard let content = String(data: data, encoding: .utf8) else {
                skipped += 1
                continue
            }
            totalBytes += data.count
            files.append(ProjectFile(
                relativePath: candidate.path,
                content: content,
                modifiedAt: now
            ))
        }
        guard !files.isEmpty else {
            throw GitHubImportError.noTextFiles(ref.slug)
        }
        return ImportedGitHubProject(
            ref: ref,
            branch: branch,
            files: files,
            skippedCount: skipped,
            treeTruncated: truncated
        )
    }

    // MARK: 内部

    private func apiURL(_ path: String) -> URL {
        // path 已由调用方校验/编码；这里只拼固定主机名。
        URL(string: "https://api.github.com/\(path)")!
    }

    private func rawURL(ref: GitHubRepoRef, branch: String, path: String) -> URL {
        let encodedPath = path
            .split(separator: "/")
            .map {
                String($0).addingPercentEncoding(
                    withAllowedCharacters: .urlPathAllowed
                ) ?? String($0)
            }
            .joined(separator: "/")
        let encodedBranch = branch.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed
        ) ?? branch
        return URL(
            string: "https://raw.githubusercontent.com/"
                + "\(ref.owner)/\(ref.repo)/\(encodedBranch)/\(encodedPath)"
        )!
    }

    private func getJSON(url: URL, ref: GitHubRepoRef) async throws -> Any {
        let (data, status) = try await transport.get(url)
        switch status {
        case 200:
            do {
                return try JSONSerialization.jsonObject(with: data)
            } catch {
                throw GitHubImportError.malformedResponse(error.localizedDescription)
            }
        case 404:
            throw GitHubImportError.repoNotFound(ref.slug)
        case 403, 429:
            throw GitHubImportError.rateLimited
        default:
            throw GitHubImportError.httpStatus(status)
        }
    }
}
