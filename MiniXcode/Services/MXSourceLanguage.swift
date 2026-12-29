import Foundation

/// 源码语言归类：扩展名 → 编辑器行为（语法高亮 / 行注释 / 代码辅助）。
/// 无扩展名按 Swift 处理，与 SymbolIndex / EditorAssist / CodeFormatter 同口径。
enum MXSourceLanguage: Equatable {
    case swift
    case cFamily
    case generic

    /// C / C++ 及对应头文件扩展名。
    static let cFamilyExtensions: Set<String> = [
        "c", "h", "cc", "cpp", "cxx", "hpp", "hh", "hxx"
    ]

    /// 支持 `//` 行注释的代码文件扩展名；CSS 只支持块注释，不在内。
    static let slashCommentExtensions: Set<String> = cFamilyExtensions.union([
        "swift", "m", "mm", "js", "jsx", "ts", "tsx", "java", "kt", "kts",
        "scala", "go", "rs", "cs", "dart", "groovy", "zig", "metal", "php",
    ])

    static func detect(fileExtension: String) -> MXSourceLanguage {
        let ext = fileExtension.lowercased()
        if ext.isEmpty || ext == "swift" { return .swift }
        if cFamilyExtensions.contains(ext) { return .cFamily }
        return .generic
    }

    static func isCFamily(fileExtension: String) -> Bool {
        cFamilyExtensions.contains(fileExtension.lowercased())
    }

    static func supportsLineComments(fileExtension: String) -> Bool {
        let ext = fileExtension.lowercased()
        if ext.isEmpty { return true }
        return slashCommentExtensions.contains(ext)
    }
}
