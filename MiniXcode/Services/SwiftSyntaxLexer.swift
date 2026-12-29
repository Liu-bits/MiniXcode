import Foundation
import UIKit

/// Single-pass syntax tokenizer used by the editor highlighter.
///
/// The old highlighter ran eight regular expressions over the whole file on
/// every keystroke. That is slow on large files and causes visible lag. This
/// lexer walks the UTF-16 units once, skips comments and strings as whole
/// regions, and emits one colored run per token. Cost is linear in file size
/// with a small constant and no regex engine calls.
enum SwiftSyntaxLexer {
    struct Run {
        let range: NSRange
        let color: UIColor
    }

    private static let keywords: Set<String> = [
        // Swift
        "associatedtype", "class", "deinit", "enum", "extension", "fileprivate",
        "func", "import", "init", "inout", "internal", "let", "open", "operator",
        "precedencegroup", "protocol", "public", "rethrows", "static", "struct",
        "subscript", "typealias", "var", "break", "case", "catch", "continue",
        "default", "defer", "do", "else", "fallthrough", "for", "guard", "if",
        "in", "repeat", "return", "switch", "throw", "where", "while", "as",
        "Any", "false", "is", "nil", "self", "Self", "super", "throws", "true",
        "try", "async", "await", "actor", "some", "any", "weak", "unowned",
        "lazy", "final", "override", "required", "convenience", "mutating",
        "nonmutating", "optional", "indirect", "isolated", "nonisolated",
        "package", "consume", "copy", "borrowing", "consuming", "macro",
        // Common keywords in other languages supported by the editor
        "function", "const", "export", "from", "interface", "extends",
        "implements", "new", "this", "null", "undefined", "typeof", "instanceof",
        "void", "int", "float", "double", "char", "bool", "long", "short",
        "unsigned", "signed", "sizeof", "template", "namespace", "using",
        "virtual", "explicit", "inline", "constexpr", "auto", "def", "elif",
        "lambda", "pass", "with", "yield", "global", "nonlocal", "None",
        "True", "False", "not", "and", "or", "print", "go", "select", "chan",
        "range", "type", "match", "fn", "pub", "impl", "trait", "use", "mod",
        "crate", "unsafe"
    ]

    static func coloredRuns(
        in source: String, theme: MXEditorTheme
    ) -> [Run] {
        let units = Array(source.utf16)
        let count = units.count
        guard count > 0 else { return [] }

        let keywordColor = theme.keyword.uiColor
        let stringColor = theme.string.uiColor
        let commentColor = theme.comment.uiColor
        let numberColor = theme.number.uiColor
        let typeColor = theme.type.uiColor
        let attributeColor = theme.attribute.uiColor

        var runs: [Run] = []
        var index = 0

        func append(_ start: Int, _ end: Int, _ color: UIColor) {
            guard end > start else { return }
            runs.append(Run(
                range: NSRange(location: start, length: end - start),
                color: color
            ))
        }

        func isIdentifierStart(_ unit: UInt16) -> Bool {
            (unit >= 0x41 && unit <= 0x5A)
                || (unit >= 0x61 && unit <= 0x7A)
                || unit == 0x5F
        }

        func isIdentifierContinue(_ unit: UInt16) -> Bool {
            isIdentifierStart(unit) || (unit >= 0x30 && unit <= 0x39)
        }

        while index < count {
            let unit = units[index]
            let next = index + 1 < count ? units[index + 1] : 0

            // Line comment //
            if unit == 0x2F, next == 0x2F {
                var end = index + 2
                while end < count, units[end] != 0x0A { end += 1 }
                append(index, end, commentColor)
                index = end
                continue
            }

            // Block comment /* ... */ (supports nesting, Swift style)
            if unit == 0x2F, next == 0x2A {
                var end = index + 2
                var depth = 1
                while end < count, depth > 0 {
                    let current = units[end]
                    let following = end + 1 < count ? units[end + 1] : 0
                    if current == 0x2F, following == 0x2A {
                        depth += 1
                        end += 2
                    } else if current == 0x2A, following == 0x2F {
                        depth -= 1
                        end += 2
                    } else {
                        end += 1
                    }
                }
                append(index, end, commentColor)
                index = end
                continue
            }

            // String literal: """ multiline """, "normal", or 'other'
            if unit == 0x22 || unit == 0x27 {
                let quote = unit
                let isTriple = quote == 0x22
                    && index + 2 < count
                    && units[index + 1] == 0x22
                    && units[index + 2] == 0x22
                var end = index + (isTriple ? 3 : 1)
                if isTriple {
                    while end < count {
                        if units[end] == 0x5C {
                            end += 2
                        } else if units[end] == 0x22,
                                  end + 2 < count,
                                  units[end + 1] == 0x22,
                                  units[end + 2] == 0x22 {
                            end += 3
                            break
                        } else {
                            end += 1
                        }
                    }
                } else {
                    while end < count {
                        let current = units[end]
                        if current == 0x5C {
                            end += 2
                        } else if current == quote {
                            end += 1
                            break
                        } else if current == 0x0A {
                            break
                        } else {
                            end += 1
                        }
                    }
                }
                append(index, min(end, count), stringColor)
                index = min(end, count)
                continue
            }

            // Attributes / macros: @MainActor, #if, #Preview
            if unit == 0x40 || unit == 0x23 {
                if isIdentifierStart(next) {
                    var end = index + 2
                    while end < count, isIdentifierContinue(units[end]) { end += 1 }
                    append(index, end, attributeColor)
                    index = end
                } else {
                    index += 1
                }
                continue
            }

            // Numbers: 42, 0xFF, 3.14, 1_000
            if unit >= 0x30, unit <= 0x39 {
                var end = index + 1
                while end < count {
                    let current = units[end]
                    if (current >= 0x30 && current <= 0x39)
                        || (current >= 0x41 && current <= 0x5A)
                        || (current >= 0x61 && current <= 0x7A)
                        || current == 0x5F {
                        end += 1
                    } else if current == 0x2E {
                        // Don't swallow ranges like 1...5.
                        if end + 1 < count, units[end + 1] == 0x2E { break }
                        end += 1
                    } else {
                        break
                    }
                }
                append(index, end, numberColor)
                index = end
                continue
            }

            // Identifiers, keywords and type names
            if isIdentifierStart(unit) {
                var end = index + 1
                while end < count, isIdentifierContinue(units[end]) { end += 1 }
                let first = units[index]
                let length = end - index
                let isUpper = first >= 0x41 && first <= 0x5A
                // Only short identifiers can be keywords; skip String
                // allocation for long names and ordinary type names.
                if length <= (isUpper ? 5 : 15) {
                    let word = String(
                        decoding: units[index..<end], as: UTF16.self
                    )
                    if keywords.contains(word) {
                        append(index, end, keywordColor)
                        index = end
                        continue
                    }
                }
                if isUpper {
                    append(index, end, typeColor)
                }
                index = end
                continue
            }

            index += 1
        }
        return runs
    }
}
