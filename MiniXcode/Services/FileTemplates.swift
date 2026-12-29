import Combine
import Foundation

// MARK: - 文件模板库（纯逻辑 + 持久化，UI 在 FileTemplateLibraryView）
//
// 对应 Xcode 的 File > New > File 模板选择器，以及用户自建
// 文件模板（Mac 上放在 ~/Library/Developer/Xcode/Templates/
// File Templates/*.xctemplate）：内置模板按分类浏览/搜索，
// 选一个填文件名（可带文件夹路径）就按模板生成新文件；
// 用户可新建/编辑/删除自己的模板，也可把项目里现成文件
// 「存为文件模板」（文件名与同名类型自动换成变量）。
//
// 变量沿用 Xcode 的 ___NAME___ 写法，生成时替换：
// ___FILEBASENAME___（不带扩展名的文件名）、___FILENAME___、
// ___FILEBASENAMEASIDENTIFIER___（清洗成合法 Swift 类型名）、
// ___PROJECTNAME___ / ___PRODUCTNAME___、___FULLUSERNAME___
// （别名 ___AUTHOR___）、___ORGANIZATIONNAME___、
// ___DATE___（yyyy-MM-dd）、___YEAR___、___COPYRIGHT___，
// 以及自定义变量 ___VARIABLE_名字___（生成时在表单里填）。
// 认不出的 ___XXX___ 与没填的自定义变量原样保留并在渲染
// 结果里报 unresolved，不悄悄吞掉、也不假装替换了。
//
// 诚实边界：
// - 导入/导出是 MiniXcode 自己的 .mxfiletemplate（JSON），
//   不是 Xcode 的 .xctemplate 文件夹包——iOS 上选文件夹包
//   导入不可靠，不假装互通；变量写法与 Xcode 一致，
//   正文粘到 Mac 的 .xctemplate 里可直接用。
// - 模板只生成一个文件（Xcode 有的模板生成多文件，
//   如 Core Data / SwiftData 模型组；整套走新建项目
//   模板或文件树 + 菜单的数据模板，这里只给单文件
//   模型骨架）。
// - 作者/组织由用户在生成表单里填（记住上次填写），
//   本机没有系统全名可读，不拿设备名冒充作者。

// MARK: - 分类

public enum MXFileTemplateCategory: String, Codable, CaseIterable,
    Equatable
{
    case swiftUI
    case types
    case services
    case testing
    case documents
    /// 用户自建/导入模板的默认分类（也可改到上面任一类）。
    case custom

    public func title(chinese: Bool) -> String {
        switch self {
        case .swiftUI: return chinese ? "SwiftUI 界面" : "SwiftUI"
        case .types:
            return chinese ? "声明与类型" : "Declarations & Types"
        case .services:
            return chinese ? "服务与并发" : "Services & Concurrency"
        case .testing: return chinese ? "测试" : "Testing"
        case .documents:
            return chinese ? "资源与文档" : "Resources & Documents"
        case .custom: return chinese ? "我的模板" : "My Templates"
        }
    }

    public var systemImage: String {
        switch self {
        case .swiftUI: return "rectangle.3.group"
        case .types: return "cube"
        case .services: return "bolt"
        case .testing: return "checkmark.seal"
        case .documents: return "doc.text"
        case .custom: return "person.crop.circle"
        }
    }

    /// 库里分组顺序：我的模板置顶，其余按声明顺序。
    public var groupOrder: Int {
        switch self {
        case .custom: return 0
        case .swiftUI: return 1
        case .types: return 2
        case .services: return 3
        case .testing: return 4
        case .documents: return 5
        }
    }
}

// MARK: - 模板模型

public struct MXFileTemplate: Codable, Equatable, Identifiable {
    /// 内置模板是稳定 slug（如 "builtin.swiftui-view"），
    /// 用户模板是 UUID 串。
    public var id: String
    public var titleZH: String
    public var titleEN: String
    public var summaryZH: String
    public var summaryEN: String
    public var category: MXFileTemplateCategory
    /// 生成文件的扩展名（不带点，如 "swift" / "md"）。
    public var fileExtension: String
    /// 生成表单里预填的文件名（不带扩展名，可含文件夹
    /// 路径前缀由用户自己加）。
    public var defaultBaseName: String
    /// 模板正文，变量写 ___NAME___（见文件头说明）。
    /// 允许为空（空白文件模板）。
    public var body: String
    public var keywords: [String]
    public var isUserDefined: Bool

    public init(
        id: String,
        titleZH: String, titleEN: String,
        summaryZH: String = "", summaryEN: String = "",
        category: MXFileTemplateCategory,
        fileExtension: String,
        defaultBaseName: String,
        body: String,
        keywords: [String] = [],
        isUserDefined: Bool = false
    ) {
        self.id = id
        self.titleZH = titleZH
        self.titleEN = titleEN
        self.summaryZH = summaryZH
        self.summaryEN = summaryEN
        self.category = category
        self.fileExtension = fileExtension
        self.defaultBaseName = defaultBaseName
        self.body = body
        self.keywords = keywords
        self.isUserDefined = isUserDefined
    }

    public func title(chinese: Bool) -> String {
        chinese ? titleZH : titleEN
    }

    public func summary(chinese: Bool) -> String {
        chinese ? summaryZH : summaryEN
    }

    /// 正文行数（列表副标题用；空正文为 0）。
    public var lineCount: Int {
        body.isEmpty ? 0 : body.components(separatedBy: "\n").count
    }

    /// 正文里用到的变量名（去重、保序），如
    /// ["FILENAME", "PROJECTNAME", "VARIABLE_typeName"]。
    public var variableNames: [String] {
        MXFileTemplateRenderer.variableNames(in: body)
    }

    /// 正文里的自定义变量名（___VARIABLE_名字___ 的名字
    /// 部分，去重、保序），生成表单按它出填写框。
    public var customVariableNames: [String] {
        variableNames.compactMap { name in
            guard name.hasPrefix("VARIABLE_") else { return nil }
            let custom = String(name.dropFirst("VARIABLE_".count))
            return custom.isEmpty ? nil : custom
        }
    }
}

/// 新建/编辑表单的草稿（「存为文件模板」也走它预填）。
public struct MXFileTemplateDraft: Equatable {
    public var title: String
    public var summary: String
    public var category: MXFileTemplateCategory
    public var fileExtension: String
    public var defaultBaseName: String
    public var body: String

    public init(
        title: String = "",
        summary: String = "",
        category: MXFileTemplateCategory = .custom,
        fileExtension: String = "swift",
        defaultBaseName: String = "NewFile",
        body: String = ""
    ) {
        self.title = title
        self.summary = summary
        self.category = category
        self.fileExtension = fileExtension
        self.defaultBaseName = defaultBaseName
        self.body = body
    }
}

// MARK: - 内置目录

public enum MXFileTemplateCatalog {

    /// Xcode 风格文件头（内置 Swift 模板共用）。
    private static let header = """
    //
    //  ___FILENAME___
    //  ___PROJECTNAME___
    //
    //  Created by ___FULLUSERNAME___ on ___DATE___.
    //  ___COPYRIGHT___
    //


    """

    private static func b(
        _ slug: String,
        _ titleZH: String, _ titleEN: String,
        _ summaryZH: String, _ summaryEN: String,
        category: MXFileTemplateCategory,
        fileExtension: String = "swift",
        defaultBaseName: String,
        keywords: [String] = [],
        body: String
    ) -> MXFileTemplate {
        MXFileTemplate(
            id: "builtin.\(slug)",
            titleZH: titleZH, titleEN: titleEN,
            summaryZH: summaryZH, summaryEN: summaryEN,
            category: category,
            fileExtension: fileExtension,
            defaultBaseName: defaultBaseName,
            body: body, keywords: keywords
        )
    }

    /// 内置模板（16 个）。类型名一律用
    /// ___FILEBASENAMEASIDENTIFIER___，改文件名类型名跟着变。
    public static let builtIns: [MXFileTemplate] = [
        // MARK: SwiftUI
        b("swiftui-view", "SwiftUI 视图", "SwiftUI View",
          "struct + body + #Preview 的视图骨架",
          "View struct with body and #Preview",
          category: .swiftUI, defaultBaseName: "NewView",
          keywords: ["视图", "view", "shitu", "页面"],
          body: header + """
          import SwiftUI

          struct ___FILEBASENAMEASIDENTIFIER___: View {
              var body: some View {
                  Text("Hello, world!")
              }
          }

          #Preview {
              ___FILEBASENAMEASIDENTIFIER___()
          }
          """ + "\n"),
        b("swiftui-viewmodel", "视图模型（ObservableObject）",
          "View Model (ObservableObject)",
          "@MainActor + @Published 的视图模型，iOS 16 可用",
          "@MainActor view model with @Published, iOS 16 ready",
          category: .swiftUI, defaultBaseName: "NewViewModel",
          keywords: ["视图模型", "viewmodel", "状态", "observableobject"],
          body: header + """
          import Combine
          import Foundation

          @MainActor
          final class ___FILEBASENAMEASIDENTIFIER___: ObservableObject {
              @Published var isLoading = false

              func load() async {
                  // TODO: 拉取数据并更新 @Published 状态
              }
          }
          """ + "\n"),
        b("observable-model", "Observable 模型（@Observable）",
          "Observable Model (@Observable)",
          "iOS 17+ 的 @Observable 模型类",
          "@Observable model class (iOS 17+)",
          category: .swiftUI, defaultBaseName: "NewModel",
          keywords: ["observable", "模型", "状态", "ios17"],
          body: header + """
          import Foundation
          import Observation

          @Observable
          final class ___FILEBASENAMEASIDENTIFIER___ {
              var count = 0
          }
          """ + "\n"),

        // MARK: 声明与类型
        b("swift-file", "Swift 文件", "Swift File",
          "带文件头的空白 Swift 文件",
          "Blank Swift file with the standard header",
          category: .types, defaultBaseName: "NewFile",
          keywords: ["空白", "swift", "kongbai"],
          body: header + """
          import Foundation
          """ + "\n"),
        b("codable-model", "Codable 数据模型", "Codable Model",
          "Codable + Identifiable 的数据模型",
          "Codable, Identifiable data model",
          category: .types, defaultBaseName: "NewModel",
          keywords: ["模型", "codable", "json", "moxing"],
          body: header + """
          import Foundation

          struct ___FILEBASENAMEASIDENTIFIER___: Codable, Identifiable, Equatable {
              var id: UUID
              var name: String
          }
          """ + "\n"),
        b("swiftdata-model", "SwiftData 模型（@Model）",
          "SwiftData Model (@Model)",
          "iOS 17+ 的 @Model 持久化实体（整套存储走数据模板）",
          "@Model persistent entity, iOS 17+ (full stack via data templates)",
          category: .types, defaultBaseName: "NewItem",
          keywords: ["swiftdata", "模型", "持久化", "数据库",
                     "moxing", "shujuku"],
          body: header + """
          import Foundation
          import SwiftData

          // SwiftData 须 iOS 17+；@main 入口还要接
          // .modelContainer(for: ___FILEBASENAMEASIDENTIFIER___.self)，
          // 整套模板见文件树 + 菜单「添加 SwiftData 存储」。
          @Model
          final class ___FILEBASENAMEASIDENTIFIER___ {
              var title: String
              var timestamp: Date

              init(title: String = "", timestamp: Date = Date()) {
                  self.title = title
                  self.timestamp = timestamp
              }
          }
          """ + "\n"),
        b("coredata-model", "Core Data 实体子类",
          "Core Data Entity Subclass",
          "NSManagedObject 手写子类（模型/控制器走数据模板）",
          "Hand-written NSManagedObject subclass (model/stack via data templates)",
          category: .types, defaultBaseName: "NewItem",
          keywords: ["coredata", "core data", "模型", "持久化",
                     "数据库", "moxing", "shujuku"],
          body: header + """
          import CoreData
          import Foundation

          // 实体名与类型名一致，模型里 codeGenerationType
          // 须为 manual；@NSManaged 属性要与
          // .xcdatamodeld 里的属性逐项对齐。整套模板见
          // 文件树 + 菜单「添加 Core Data 存储」。
          @objc(___FILEBASENAMEASIDENTIFIER___)
          final class ___FILEBASENAMEASIDENTIFIER___: NSManagedObject {}

          extension ___FILEBASENAMEASIDENTIFIER___ {
              @nonobjc
              class func fetchRequest()
                  -> NSFetchRequest<___FILEBASENAMEASIDENTIFIER___>
              {
                  NSFetchRequest<___FILEBASENAMEASIDENTIFIER___>(
                      entityName: "___FILEBASENAMEASIDENTIFIER___"
                  )
              }

              @NSManaged var title: String?
              @NSManaged var timestamp: Date?
          }

          extension ___FILEBASENAMEASIDENTIFIER___: Identifiable {}
          """ + "\n"),
        b("protocol", "协议", "Protocol",
          "协议声明 + 默认实现扩展",
          "Protocol declaration with a default-implementation extension",
          category: .types, defaultBaseName: "NewProtocol",
          keywords: ["协议", "接口", "protocol", "xieyi"],
          body: header + """
          import Foundation

          protocol ___FILEBASENAMEASIDENTIFIER___ {
              // TODO: 协议要求
          }

          extension ___FILEBASENAMEASIDENTIFIER___ {
              // TODO: 默认实现
          }
          """ + "\n"),
        b("extension", "类型扩展", "Type Extension",
          "给已有类型加成员（生成时填要扩展的类型名）",
          "Extend an existing type (fill in the type name on create)",
          category: .types, defaultBaseName: "Type+Helpers",
          keywords: ["扩展", "extension", "kuozhan"],
          body: header + """
          import Foundation

          extension ___VARIABLE_typeName___ {
              // TODO: 新增成员
          }
          """ + "\n"),
        b("enum", "枚举", "Enum",
          "String 原始值 + CaseIterable 的枚举",
          "String-backed, CaseIterable enum",
          category: .types, defaultBaseName: "NewEnum",
          keywords: ["枚举", "enum", "meiju"],
          body: header + """
          import Foundation

          enum ___FILEBASENAMEASIDENTIFIER___: String, CaseIterable {
              case first
          }
          """ + "\n"),

        // MARK: 服务与并发
        b("actor-service", "Actor 服务", "Actor Service",
          "并发安全的 actor 服务骨架",
          "Concurrency-safe actor service skeleton",
          category: .services, defaultBaseName: "NewService",
          keywords: ["actor", "服务", "并发", "fuwu"],
          body: header + """
          import Foundation

          actor ___FILEBASENAMEASIDENTIFIER___ {
              func perform() async throws {
                  // TODO: 服务逻辑（actor 隔离，天然并发安全）
              }
          }
          """ + "\n"),
        b("network-service", "网络服务（URLSession）",
          "Network Service (URLSession)",
          "async 拉取并解码 JSON 的服务骨架",
          "Fetch and decode JSON with async/await",
          category: .services, defaultBaseName: "NetworkService",
          keywords: ["网络", "请求", "urlsession", "wangluo", "api"],
          body: header + """
          import Foundation

          struct ___FILEBASENAMEASIDENTIFIER___ {
              func fetch<T: Decodable>(from url: URL) async throws -> T {
                  let (data, _) = try await URLSession.shared.data(from: url)
                  return try JSONDecoder().decode(T.self, from: data)
              }
          }
          """ + "\n"),

        // MARK: 测试
        b("xctest", "XCTest 测试", "XCTest Case",
          "XCTestCase 测试套件骨架",
          "XCTestCase suite skeleton",
          category: .testing, defaultBaseName: "NewTests",
          keywords: ["测试", "xctest", "单元测试", "ceshi"],
          body: header + """
          import XCTest

          final class ___FILEBASENAMEASIDENTIFIER___: XCTestCase {
              func testExample() throws {
                  // TODO: 断言
              }
          }
          """ + "\n"),
        b("swift-testing", "Swift Testing 测试", "Swift Testing",
          "@Test 用例骨架（需 Swift Testing，Xcode 16+）",
          "@Test case skeleton (needs Swift Testing, Xcode 16+)",
          category: .testing, defaultBaseName: "NewTests",
          keywords: ["测试", "swift testing", "ceshi"],
          body: header + """
          import Testing

          struct ___FILEBASENAMEASIDENTIFIER___ {
              @Test func example() {
                  #expect(true)
              }
          }
          """ + "\n"),

        // MARK: 资源与文档
        b("markdown", "Markdown 文档", "Markdown Document",
          "带标题与概述小节的 Markdown",
          "Markdown with a title and overview section",
          category: .documents, fileExtension: "md",
          defaultBaseName: "Notes",
          keywords: ["文档", "markdown", "readme", "wendang"],
          body: """
          # ___FILEBASENAME___

          ___PROJECTNAME___ · ___DATE___

          ## 概述

          """ + "\n"),
        b("json", "JSON 数据", "JSON Data",
          "一个 name 字段的 JSON 骨架",
          "JSON skeleton with a name field",
          category: .documents, fileExtension: "json",
          defaultBaseName: "Data",
          keywords: ["json", "数据", "配置", "shuju"],
          body: """
          {
            "name": "___FILEBASENAME___"
          }
          """ + "\n"),
    ]

    public static func builtIn(id: String) -> MXFileTemplate? {
        builtIns.first { $0.id == id }
    }
}

// MARK: - 变量渲染

/// 生成文件时的变量取值。date/calendar/timeZone 可注入，
/// 测试里固定日期断言 ___DATE___ / ___YEAR___。
public struct MXFileTemplateContext: Equatable {
    /// 不带扩展名的文件名（如 "HomeView"）。
    public var fileBaseName: String
    public var projectName: String
    public var author: String
    public var organization: String
    public var date: Date
    /// ___VARIABLE_名字___ 的填写值（按名字精确匹配）。
    public var customValues: [String: String]
    public var timeZone: TimeZone

    public init(
        fileBaseName: String,
        projectName: String = "",
        author: String = "",
        organization: String = "",
        date: Date = Date(),
        customValues: [String: String] = [:],
        timeZone: TimeZone = .current
    ) {
        self.fileBaseName = fileBaseName
        self.projectName = projectName
        self.author = author
        self.organization = organization
        self.date = date
        self.customValues = customValues
        self.timeZone = timeZone
    }
}

public struct MXFileTemplateRenderResult: Equatable {
    public var text: String
    /// 没替换掉的变量名（认不出的 ___XXX___、没填的
    /// 自定义变量），去重保序；正文里原样保留。
    public var unresolvedVariables: [String]
}

public enum MXFileTemplateRenderer {

    /// ___NAME___ 形态：NAME 是字母/数字/下划线。
    private static let tokenRegex = try? NSRegularExpression(
        pattern: "___([A-Za-z0-9_]+)___"
    )

    /// 正文里全部变量名（去重、保序）。
    public static func variableNames(in body: String) -> [String] {
        var seen: Set<String> = []
        var names: [String] = []
        for match in matches(in: body) {
            if seen.insert(match.name).inserted {
                names.append(match.name)
            }
        }
        return names
    }

    /// 变量写法检查：___ 必须成对、___VARIABLE_名字___
    /// 的名字非空且以字母开头。认不出的 ___XXX___ 不算
    /// 写错（渲染时原样保留并报 unresolved）。
    /// 没问题返回 nil。
    public static func variableProblem(in body: String) -> String? {
        let occurrences = body.components(separatedBy: "___").count - 1
        let found = matches(in: body)
        if occurrences != found.count * 2 {
            return "___ 没有成对出现"
        }
        for match in found where match.name.hasPrefix("VARIABLE_") {
            let custom = String(
                match.name.dropFirst("VARIABLE_".count)
            )
            if custom.isEmpty {
                return "___VARIABLE____ 的变量名是空的"
            }
            guard let first = custom.first, first.isLetter else {
                return "自定义变量名「\(custom)」要以字母开头"
            }
        }
        return nil
    }

    /// 按上下文渲染正文。已知变量与填了值的自定义变量
    /// 替换掉；其余原样保留并记进 unresolvedVariables。
    public static func render(
        body: String,
        context: MXFileTemplateContext,
        fileExtension: String
    ) -> MXFileTemplateRenderResult {
        let values = knownValues(
            context: context, fileExtension: fileExtension
        )
        var replacedNames: Set<String> = []
        var result = body
        // 从后往前替换，前面的偏移不受影响。
        for match in matches(in: body).reversed() {
            let replacement: String?
            if let known = values[match.name] {
                replacement = known
            } else if match.name.hasPrefix("VARIABLE_") {
                let custom = String(
                    match.name.dropFirst("VARIABLE_".count)
                )
                replacement = context.customValues[custom]
            } else {
                replacement = nil
            }
            if let replacement {
                replacedNames.insert(match.name)
                result = (result as NSString).replacingCharacters(
                    in: match.range, with: replacement
                )
            }
        }
        return MXFileTemplateRenderResult(
            text: result,
            unresolvedVariables: variableNames(in: body).filter {
                !replacedNames.contains($0)
            }
        )
    }

    private static func knownValues(
        context: MXFileTemplateContext,
        fileExtension: String
    ) -> [String: String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = context.timeZone
        let parts = calendar.dateComponents(
            [.year, .month, .day], from: context.date
        )
        let year = parts.year ?? 1970
        let month = parts.month ?? 1
        let day = parts.day ?? 1
        let dateText = String(
            format: "%04d-%02d-%02d", year, month, day
        )
        let fileName = fileExtension.isEmpty
            ? context.fileBaseName
            : "\(context.fileBaseName).\(fileExtension)"
        let copyrightOwner = context.organization.isEmpty
            ? context.author : context.organization
        let copyright = copyrightOwner.isEmpty
            ? "Copyright © \(year). All rights reserved."
            : "Copyright © \(year) \(copyrightOwner). "
                + "All rights reserved."
        return [
            "FILEBASENAME": context.fileBaseName,
            "FILENAME": fileName,
            "FILEBASENAMEASIDENTIFIER":
                ProjectTemplateFactory.sanitizedTypeName(
                    from: context.fileBaseName
                ),
            "PROJECTNAME": context.projectName,
            "PRODUCTNAME": context.projectName,
            "FULLUSERNAME": context.author,
            "AUTHOR": context.author,
            "ORGANIZATIONNAME": context.organization,
            "DATE": dateText,
            "YEAR": "\(year)",
            "COPYRIGHT": copyright,
        ]
    }

    private struct TokenMatch {
        var name: String
        var range: NSRange
    }

    private static func matches(in body: String) -> [TokenMatch] {
        guard let tokenRegex else { return [] }
        let ns = body as NSString
        return tokenRegex.matches(
            in: body,
            range: NSRange(location: 0, length: ns.length)
        ).compactMap { match in
            guard match.numberOfRanges > 1 else { return nil }
            return TokenMatch(
                name: ns.substring(with: match.range(at: 1)),
                range: match.range
            )
        }
    }
}

// MARK: - 文件名 / 路径建议

public enum MXFileTemplateNaming {

    /// 生成表单的初始相对路径：默认文件名 + 扩展名，
    /// 与已有文件撞名时自动加数字（NewView2.swift…），
    /// 不让用户一打开就面对重名错误。
    public static func suggestedPath(
        for template: MXFileTemplate,
        existingPaths: Set<String>
    ) -> String {
        let base = template.defaultBaseName
            .trimmingCharacters(in: .whitespaces)
        let name = base.isEmpty ? "NewFile" : base
        let desired = name + "." + template.fileExtension
        return availablePath(
            desired: desired, existingPaths: existingPaths
        )
    }

    /// 把用户填的路径补全：去首尾空白与开头斜杠；
    /// 末段没扩展名时补模板扩展名（填了别的扩展名
    /// 尊重用户原样）；空输入返回空串（表单禁用创建）。
    public static func completedPath(
        _ input: String,
        fileExtension: String
    ) -> String {
        var path = input.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        while path.hasPrefix("/") {
            path.removeFirst()
        }
        guard !path.isEmpty else { return "" }
        let last = (path as NSString).lastPathComponent
        if (last as NSString).pathExtension.isEmpty,
           !fileExtension.isEmpty {
            path += "." + fileExtension
        }
        return path
    }

    /// 路径末段去掉扩展名（渲染 ___FILEBASENAME___ 用）。
    public static func fileBaseName(fromPath path: String) -> String {
        let last = (path as NSString).lastPathComponent
        return (last as NSString).deletingPathExtension
    }

    /// desired 已被占用时在扩展名前加 2、3…找空位；
    /// 找不到（极端）返回原 desired，创建时如实报错。
    public static func availablePath(
        desired: String,
        existingPaths: Set<String>
    ) -> String {
        if !existingPaths.contains(desired) {
            return desired
        }
        let ns = desired as NSString
        let ext = ns.pathExtension
        let stem = ns.deletingPathExtension
        for number in 2...999 {
            let candidate = ext.isEmpty
                ? "\(stem)\(number)"
                : "\(stem)\(number).\(ext)"
            if !existingPaths.contains(candidate) {
                return candidate
            }
        }
        return desired
    }
}

// MARK: - 存为模板（现成文件 → 草稿）

public enum MXFileTemplateFactory {

    /// 把项目文件整理成模板草稿：文件名出现处换
    /// ___FILENAME___、同名类型（整词）换
    /// ___FILEBASENAMEASIDENTIFIER___，其余原文保留——
    /// 项目专属的名字不会自动消失，表单里要用户自己检查，
    /// UI 会明说。文件名太短（<2 字）或不是标识符形态
    /// 时不做替换，避免把正文搅乱。
    public static func draft(
        fromFileName fileName: String,
        content: String
    ) -> MXFileTemplateDraft {
        let ns = fileName as NSString
        let base = ns.deletingPathExtension
        let ext = ns.pathExtension.lowercased()
        var body = content
        if isIdentifierLike(base), base.count >= 2 {
            body = body.replacingOccurrences(
                of: fileName, with: "___FILENAME___"
            )
            if let regex = try? NSRegularExpression(
                pattern: "\\b"
                    + NSRegularExpression.escapedPattern(for: base)
                    + "\\b"
            ) {
                body = regex.stringByReplacingMatches(
                    in: body,
                    range: NSRange(
                        location: 0,
                        length: (body as NSString).length
                    ),
                    withTemplate: "___FILEBASENAMEASIDENTIFIER___"
                )
            }
        }
        return MXFileTemplateDraft(
            title: base.isEmpty ? "我的模板" : "\(base) 模板",
            summary: "",
            category: .custom,
            fileExtension: ext.isEmpty ? "swift" : ext,
            defaultBaseName: base.isEmpty ? "NewFile" : base,
            body: body
        )
    }

    private static func isIdentifierLike(_ text: String) -> Bool {
        guard let first = text.first,
              first.isLetter || first == "_" else { return false }
        return text.allSatisfy {
            $0.isLetter || $0.isNumber || $0 == "_"
        }
    }
}

// MARK: - 校验

public enum MXFileTemplateValidationError: Error, Equatable {
    case emptyTitle
    case titleTooLong(limit: Int)
    case invalidExtension(String)
    case invalidDefaultBaseName(String)
    case bodyTooLong(limit: Int)
    case malformedVariable(String)

    public func message(chinese: Bool) -> String {
        switch self {
        case .emptyTitle:
            return chinese
                ? "模板标题不能为空。"
                : "Template title must not be empty."
        case .titleTooLong(let limit):
            return chinese
                ? "模板标题太长（上限 \(limit) 字）。"
                : "Template title is too long (limit \(limit) characters)."
        case .invalidExtension(let ext):
            return chinese
                ? "扩展名「\(ext)」不合法：只用字母、数字、-、_，不要带点（如 swift、md）。"
                : "Extension \"\(ext)\" is invalid: letters, digits, - and _ only, no dot (e.g. swift, md)."
        case .invalidDefaultBaseName(let name):
            return chinese
                ? "默认文件名「\(name)」不合法：不能为空、不能含 / 或扩展名。"
                : "Default file name \"\(name)\" is invalid: non-empty, no / and no extension."
        case .bodyTooLong(let limit):
            return chinese
                ? "模板正文太长（上限 \(limit) 字）。"
                : "Template body is too long (limit \(limit) characters)."
        case .malformedVariable(let detail):
            return chinese
                ? "变量写法有误：\(detail)。变量形如 ___FILEBASENAME___，自定义变量写 ___VARIABLE_名字___。"
                : "Malformed variable: \(detail). Variables look like ___FILEBASENAME___; custom ones are ___VARIABLE_name___."
        }
    }
}

public enum MXFileTemplateValidator {
    public static let maxTitleLength = 80
    public static let maxBodyLength = 100_000
    public static let maxExtensionLength = 16

    /// 扩展名是否合法：[A-Za-z0-9][A-Za-z0-9_-]*。
    public static func isValidExtension(_ ext: String) -> Bool {
        guard !ext.isEmpty, ext.count <= maxExtensionLength,
              let first = ext.first,
              first.isLetter || first.isNumber else { return false }
        return ext.allSatisfy {
            ($0.isLetter && $0.isASCII)
                || ($0.isNumber && $0.isASCII)
                || $0 == "-" || $0 == "_"
        }
    }

    /// 校验一个待保存的用户模板。正文允许为空
    /// （空白文件模板是正当用途）。
    public static func validate(_ template: MXFileTemplate) throws {
        let title = template.titleZH
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty {
            throw MXFileTemplateValidationError.emptyTitle
        }
        if title.count > maxTitleLength {
            throw MXFileTemplateValidationError.titleTooLong(
                limit: maxTitleLength
            )
        }
        let ext = template.fileExtension
            .trimmingCharacters(in: .whitespaces)
        if !isValidExtension(ext) {
            throw MXFileTemplateValidationError.invalidExtension(ext)
        }
        let base = template.defaultBaseName
            .trimmingCharacters(in: .whitespaces)
        if base.isEmpty || base.contains("/")
            || !(base as NSString).pathExtension.isEmpty {
            throw MXFileTemplateValidationError
                .invalidDefaultBaseName(base)
        }
        if template.body.count > maxBodyLength {
            throw MXFileTemplateValidationError.bodyTooLong(
                limit: maxBodyLength
            )
        }
        if let problem = MXFileTemplateRenderer
            .variableProblem(in: template.body) {
            throw MXFileTemplateValidationError
                .malformedVariable(problem)
        }
    }
}

// MARK: - 搜索与筛选

public enum MXFileTemplateLibraryFilter: String, CaseIterable,
    Equatable
{
    case all
    case favorites
    case recent
    case mine
    case builtIn

    public func title(chinese: Bool) -> String {
        switch self {
        case .all: return chinese ? "全部" : "All"
        case .favorites: return chinese ? "收藏" : "Favorites"
        case .recent: return chinese ? "最近使用" : "Recent"
        case .mine: return chinese ? "我的" : "Mine"
        case .builtIn: return chinese ? "内置" : "Built-In"
        }
    }
}

public struct MXFileTemplateGroup: Identifiable, Equatable {
    public var category: MXFileTemplateCategory
    public var templates: [MXFileTemplate]
    public var id: MXFileTemplateCategory { category }
}

public enum MXFileTemplateSearch {

    /// 库内搜索：query 按空白拆词、每词都要命中
    /// （双语标题/扩展名/关键词/摘要/分类/正文，
    /// 不区分大小写）。排序：标题 > 扩展名/关键词 >
    /// 摘要/分类 > 正文；同分保持传入顺序。
    /// 空查询：recent 筛选按最近使用顺序，其余保序。
    public static func search(
        templates: [MXFileTemplate],
        query: String,
        filter: MXFileTemplateLibraryFilter = .all,
        category: MXFileTemplateCategory? = nil,
        favoriteIDs: Set<String> = [],
        recentIDs: [String] = []
    ) -> [MXFileTemplate] {
        var pool = templates.filter { template in
            switch filter {
            case .all: return true
            case .favorites: return favoriteIDs.contains(template.id)
            case .recent: return recentIDs.contains(template.id)
            case .mine: return template.isUserDefined
            case .builtIn: return !template.isUserDefined
            }
        }
        if let category {
            pool = pool.filter { $0.category == category }
        }
        let tokens = query
            .split(whereSeparator: { $0.isWhitespace })
            .map { $0.lowercased() }
        if tokens.isEmpty {
            if filter == .recent {
                let rank = Dictionary(
                    recentIDs.enumerated().map {
                        ($0.element, $0.offset)
                    },
                    uniquingKeysWith: { first, _ in first }
                )
                pool.sort {
                    (rank[$0.id] ?? Int.max)
                        < (rank[$1.id] ?? Int.max)
                }
            }
            return pool
        }
        let scored: [(score: Int, order: Int, template: MXFileTemplate)] =
            pool.enumerated().compactMap { pair in
                var total = 0
                for token in tokens {
                    guard let score = tokenScore(
                        token, template: pair.element
                    ) else { return nil }
                    total += score
                }
                return (total, pair.offset, pair.element)
            }
        return scored
            .sorted {
                $0.score != $1.score
                    ? $0.score < $1.score
                    : $0.order < $1.order
            }
            .map(\.template)
    }

    private static func tokenScore(
        _ token: String, template: MXFileTemplate
    ) -> Int? {
        let titles = (template.titleZH + " " + template.titleEN)
            .lowercased()
        if titles.contains(token) { return 0 }
        if template.fileExtension.lowercased() == token
            || template.keywords.contains(where: {
                $0.lowercased().contains(token)
            }) {
            return 1
        }
        let summary = (
            template.summaryZH + " " + template.summaryEN + " "
                + template.category.title(chinese: true) + " "
                + template.category.title(chinese: false)
        ).lowercased()
        if summary.contains(token) { return 2 }
        if template.body.lowercased().contains(token) { return 3 }
        return nil
    }

    /// 按分类分组（我的模板置顶、空组不出现、组内保序）。
    public static func grouped(
        _ templates: [MXFileTemplate]
    ) -> [MXFileTemplateGroup] {
        MXFileTemplateCategory.allCases
            .sorted { $0.groupOrder < $1.groupOrder }
            .compactMap { category in
                let members = templates.filter {
                    $0.category == category
                }
                return members.isEmpty
                    ? nil
                    : MXFileTemplateGroup(
                        category: category, templates: members
                    )
            }
    }
}

// MARK: - .mxfiletemplate 导入 / 导出

public enum MXFileTemplateFileError: Error, Equatable {
    case notTemplateJSON
    case unsupportedVersion(Int)

    public func message(chinese: Bool) -> String {
        switch self {
        case .notTemplateJSON:
            return chinese
                ? "这不是 .mxfiletemplate 文件（JSON 解析失败）。Xcode 的 .xctemplate 文件夹包不能直接导入，可把正文粘进新建模板。"
                : "Not a .mxfiletemplate file (JSON parsing failed). Xcode .xctemplate bundles can't be imported directly; paste the body into a new template."
        case .unsupportedVersion(let version):
            return chinese
                ? "模板文件版本 \(version) 太新，这个版本的 MiniXcode 读不了。"
                : "Template file version \(version) is too new for this MiniXcode."
        }
    }
}

public enum MXFileTemplateFile {
    public static let currentVersion = 1

    private struct Envelope: Codable {
        var version: Int
        var template: MXFileTemplate
    }

    /// 解析 .mxfiletemplate（JSON）。标题/扩展名等
    /// 校验在入库时做（store.importTemplate）。
    public static func parse(data: Data) throws -> MXFileTemplate {
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(
                Envelope.self, from: data
            )
        } catch {
            throw MXFileTemplateFileError.notTemplateJSON
        }
        guard envelope.version <= currentVersion else {
            throw MXFileTemplateFileError.unsupportedVersion(
                envelope.version
            )
        }
        var template = envelope.template
        template.isUserDefined = true
        return template
    }

    /// 生成 .mxfiletemplate 数据（JSON，带版本号）。
    public static func data(for template: MXFileTemplate) throws -> Data {
        var exported = template
        exported.isUserDefined = true
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Envelope(
            version: currentVersion, template: exported
        ))
    }

    /// 导出文件名：标题清洗掉路径非法字符 + .mxfiletemplate。
    public static func fileName(for template: MXFileTemplate) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = template.titleZH
            .components(separatedBy: illegal)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.isEmpty ? "Template" : cleaned
        return "\(base).mxfiletemplate"
    }
}

// MARK: - 用户模板存储

/// 用户模板 + 收藏 + 最近使用，JSON 落盘（与
/// user-snippets.json 同目录），重启不丢。内置模板不进
/// 存储，只存引用它的收藏/最近 id。落盘失败不挡使用：
/// 内存照常更新、lastPersistenceError 留痕。
public final class MXFileTemplateStore: ObservableObject {
    public static let shared = MXFileTemplateStore()
    public static let maxRecent = 20

    @Published public private(set) var userTemplates: [MXFileTemplate] = []
    @Published public private(set) var favoriteIDs: Set<String> = []
    @Published public private(set) var recentIDs: [String] = []
    @Published public private(set) var lastPersistenceError: String?

    public let storageURL: URL

    private struct Persisted: Codable {
        var version: Int
        var userTemplates: [MXFileTemplate]
        var favoriteIDs: [String]
        var recentIDs: [String]
    }

    public init(
        storageURL: URL = MXFileTemplateStore.defaultStorageURL(),
        loadImmediately: Bool = true
    ) {
        self.storageURL = storageURL
        if loadImmediately {
            load()
        }
    }

    public static func defaultStorageURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MiniXcode", isDirectory: true)
            .appendingPathComponent("user-file-templates.json")
    }

    /// 全部模板：用户模板在前，内置在后保持目录顺序。
    public var allTemplates: [MXFileTemplate] {
        userTemplates + MXFileTemplateCatalog.builtIns
    }

    public func template(id: String) -> MXFileTemplate? {
        allTemplates.first { $0.id == id }
    }

    // MARK: 增删改

    /// 新建用户模板（id 自动生成、标题/扩展名去空白、
    /// 扩展名去掉误带的点并转小写）。
    @discardableResult
    public func add(
        draft: MXFileTemplateDraft
    ) throws -> MXFileTemplate {
        let template = Self.normalized(
            MXFileTemplate(
                id: UUID().uuidString,
                titleZH: draft.title,
                titleEN: draft.title,
                summaryZH: draft.summary,
                summaryEN: draft.summary,
                category: draft.category,
                fileExtension: draft.fileExtension,
                defaultBaseName: draft.defaultBaseName,
                body: draft.body,
                isUserDefined: true
            )
        )
        try MXFileTemplateValidator.validate(template)
        commit(
            userTemplates: userTemplates + [template],
            favoriteIDs: favoriteIDs,
            recentIDs: recentIDs
        )
        return template
    }

    /// 编辑用户模板（内置模板不可改，要改先复制一份）。
    /// 找不到或不是用户模板返回 false，不假装改了。
    @discardableResult
    public func update(_ template: MXFileTemplate) throws -> Bool {
        guard template.isUserDefined,
              let index = userTemplates.firstIndex(where: {
                  $0.id == template.id
              }) else { return false }
        let edited = Self.normalized(template)
        try MXFileTemplateValidator.validate(edited)
        var updated = userTemplates
        updated[index] = edited
        commit(
            userTemplates: updated,
            favoriteIDs: favoriteIDs,
            recentIDs: recentIDs
        )
        return true
    }

    /// 删除用户模板，连带清掉它的收藏/最近记录。
    /// 内置模板删不掉，返回 false。
    @discardableResult
    public func delete(id: String) -> Bool {
        guard userTemplates.contains(where: { $0.id == id })
        else { return false }
        commit(
            userTemplates: userTemplates.filter { $0.id != id },
            favoriteIDs: favoriteIDs.subtracting([id]),
            recentIDs: recentIDs.filter { $0 != id }
        )
        return true
    }

    /// 复制任意模板为用户模板（内置改版走这条）。
    @discardableResult
    public func duplicate(
        _ template: MXFileTemplate, chinese: Bool = true
    ) throws -> MXFileTemplate {
        let copy = MXFileTemplate(
            id: UUID().uuidString,
            titleZH: template.titleZH + (chinese ? " 副本" : " Copy"),
            titleEN: template.titleEN + " Copy",
            summaryZH: template.summaryZH,
            summaryEN: template.summaryEN,
            category: template.isUserDefined
                ? template.category : .custom,
            fileExtension: template.fileExtension,
            defaultBaseName: template.defaultBaseName,
            body: template.body,
            keywords: template.keywords,
            isUserDefined: true
        )
        try MXFileTemplateValidator.validate(copy)
        commit(
            userTemplates: userTemplates + [copy],
            favoriteIDs: favoriteIDs,
            recentIDs: recentIDs
        )
        return copy
    }

    private static func normalized(
        _ template: MXFileTemplate
    ) -> MXFileTemplate {
        var result = template
        result.titleZH = result.titleZH
            .trimmingCharacters(in: .whitespaces)
        result.titleEN = result.titleZH
        result.summaryEN = result.summaryZH
        var ext = result.fileExtension
            .trimmingCharacters(in: .whitespaces)
        while ext.hasPrefix(".") {
            ext.removeFirst()
        }
        result.fileExtension = ext.lowercased()
        result.defaultBaseName = result.defaultBaseName
            .trimmingCharacters(in: .whitespaces)
        return result
    }

    // MARK: 收藏 / 最近使用

    public func isFavorite(id: String) -> Bool {
        favoriteIDs.contains(id)
    }

    /// 切换收藏；模板不存在返回 false。
    @discardableResult
    public func toggleFavorite(id: String) -> Bool {
        guard template(id: id) != nil else { return false }
        var updated = favoriteIDs
        if updated.contains(id) {
            updated.remove(id)
        } else {
            updated.insert(id)
        }
        commit(
            userTemplates: userTemplates,
            favoriteIDs: updated,
            recentIDs: recentIDs
        )
        return true
    }

    /// 记录一次使用（按模板生成文件后调用）：
    /// MRU 置顶、去重、封顶。
    public func recordUse(id: String) {
        guard template(id: id) != nil else { return }
        var updated = recentIDs.filter { $0 != id }
        updated.insert(id, at: 0)
        commit(
            userTemplates: userTemplates,
            favoriteIDs: favoriteIDs,
            recentIDs: Array(updated.prefix(Self.maxRecent))
        )
    }

    // MARK: 导入

    /// 导入 .mxfiletemplate 数据为用户模板。id 与现存
    /// 撞了换新 id；校验不过直接抛错、不入库。
    @discardableResult
    public func importTemplate(
        data: Data
    ) throws -> MXFileTemplate {
        var template = try MXFileTemplateFile.parse(data: data)
        if self.template(id: template.id) != nil {
            template.id = UUID().uuidString
        }
        template = Self.normalized(template)
        try MXFileTemplateValidator.validate(template)
        commit(
            userTemplates: userTemplates + [template],
            favoriteIDs: favoriteIDs,
            recentIDs: recentIDs
        )
        return template
    }

    // MARK: 持久化

    public func load() {
        guard FileManager.default.fileExists(
            atPath: storageURL.path
        ) else {
            userTemplates = []
            favoriteIDs = []
            recentIDs = []
            return
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let persisted = try JSONDecoder().decode(
                Persisted.self, from: data
            )
            // 只认用户模板；收藏/最近里指向已不存在模板的
            // id（内置改名、文件被手改）清掉，不留假条目。
            userTemplates = persisted.userTemplates.filter(
                \.isUserDefined
            )
            let validIDs = Set(allTemplates.map(\.id))
            favoriteIDs = Set(persisted.favoriteIDs)
                .intersection(validIDs)
            var seen: Set<String> = []
            recentIDs = persisted.recentIDs.filter {
                validIDs.contains($0) && seen.insert($0).inserted
            }
            lastPersistenceError = nil
        } catch {
            userTemplates = []
            favoriteIDs = []
            recentIDs = []
            lastPersistenceError = error.localizedDescription
        }
    }

    @discardableResult
    private func commit(
        userTemplates newTemplates: [MXFileTemplate],
        favoriteIDs newFavorites: Set<String>,
        recentIDs newRecents: [String]
    ) -> Bool {
        userTemplates = newTemplates
        favoriteIDs = newFavorites
        recentIDs = newRecents
        do {
            let directory = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(Persisted(
                version: 1,
                userTemplates: newTemplates,
                favoriteIDs: newFavorites.sorted(),
                recentIDs: newRecents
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
