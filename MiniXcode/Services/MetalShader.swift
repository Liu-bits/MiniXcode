import Foundation

/// Metal / Shader 模板与静态检查（独立新增，待统一接线：
/// 选中 .metal 文件时显示 MetalShaderView）。
///
/// 做什么：
/// - 生成 .metal 顶点/片段、compute、两者合一的源码骨架，
///   以及与之绑定索引对齐的 Swift MetalKit 渲染骨架和
///   compute 派发骨架；
/// - 扫描 .metal 源码，识别 kernel / vertex / fragment
///   入口函数及其 [[buffer]] / [[texture]] / [[sampler]]
///   绑定（参数名、类型、索引、行号）；
/// - 静态校验：重复入口函数名、缺失入口（无入口或期望的
///   入口不存在）、同一函数内绑定索引重复、索引越界、
///   绑定写法畸形、kernel 返回非 void、顶点/片段不成对、
///   缺 metal_stdlib 引入、括号不配平；
/// - 与 Swift 源码交叉检查：makeFunction(name:) 引用的
///   入口在 .metal 里是否存在，setVertexBuffer /
///   setFragmentTexture / setBuffer 等设置的索引与对应
///   阶段函数的绑定是否对得上。
///
/// 诚实边界：本地后端未接 Metal 编译器（metal / metallib
/// 工具链）之前，这里只有源码模板与静态检查，不编译
/// .metallib、不运行 shader、不假装检查通过就等于能跑。
/// 生成的 Swift 骨架用 makeDefaultLibrary() 加载构建系统
/// 编译进 .app 的 default.metallib；后端没把 .metal 编进
/// IPA 时 library 为 nil，骨架会走失败分支而不是崩溃。
/// 静态检查是词法级扫描（剥注释/字符串后识别关键字与
/// 属性），不是完整 MSL 前端：类型错误、地址空间误用等
/// 仍要等真编译器报错。
///
/// iOS 16 说明：Metal 自 iOS 8、MetalKit/MTKView 自
/// iOS 9 起可用，本项目最低 iOS 16 完全覆盖骨架用到的
/// API；不需要为 Metal 再抬部署目标。真机与模拟器的
/// GPU 能力仍有差别，骨架只用最基础的渲染/计算管线。

// MARK: - 入口函数与绑定种类

public enum MXMetalFunctionKind: String, Codable, CaseIterable,
    Equatable, Sendable {
    case vertex
    case fragment
    case kernel

    public var keyword: String { rawValue }

    public func title(chinese: Bool) -> String {
        switch self {
        case .vertex: return chinese ? "顶点" : "Vertex"
        case .fragment: return chinese ? "片段" : "Fragment"
        case .kernel: return chinese ? "计算（kernel）" : "Compute (kernel)"
        }
    }

    public var systemImage: String {
        switch self {
        case .vertex: return "triangle"
        case .fragment: return "paintbrush"
        case .kernel: return "cpu"
        }
    }
}

public enum MXMetalBindingKind: String, Codable, CaseIterable,
    Equatable, Sendable {
    case buffer
    case texture
    case sampler

    /// Metal 参数表上限（每阶段）：buffer 31 个、texture
    /// 128 个、sampler 16 个，索引从 0 起。个别旧 GPU 的
    /// 实际上限更低，这里只拦超过参数表本身的写法。
    public var maxIndex: Int {
        switch self {
        case .buffer: return 30
        case .texture: return 127
        case .sampler: return 15
        }
    }

    public func title(chinese: Bool) -> String {
        switch self {
        case .buffer: return chinese ? "缓冲区" : "Buffer"
        case .texture: return chinese ? "纹理" : "Texture"
        case .sampler: return chinese ? "采样器" : "Sampler"
        }
    }
}

// MARK: - 扫描结果模型

/// 入口函数的一个参数。name 为 nil 表示源码里没写参数名
/// （只有类型），这类参数不参与重名检查。
public struct MXMetalParameter: Equatable, Sendable {
    public var name: String?
    /// 去掉 [[...]] 属性后的参数文本，如
    /// "constant Uniforms &uniforms"。
    public var declaration: String
    public var line: Int
    /// 参数上的全部属性名，如 ["buffer"]、["stage_in"]。
    public var attributes: [String]

    public init(
        name: String?, declaration: String, line: Int,
        attributes: [String]
    ) {
        self.name = name
        self.declaration = declaration
        self.line = line
        self.attributes = attributes
    }
}

/// 一处 [[buffer(n)]] / [[texture(n)]] / [[sampler(n)]]
/// 绑定。index 为 nil 表示写法畸形（没写索引或索引不是
/// 整数），校验会报 malformedBinding。
public struct MXMetalBinding: Equatable, Sendable, Identifiable {
    public var kind: MXMetalBindingKind
    public var index: Int?
    public var parameterName: String?
    public var functionName: String
    public var functionKind: MXMetalFunctionKind
    public var line: Int

    public var id: String {
        "\(functionName)-\(kind.rawValue)-\(index.map { String($0) } ?? "?")"
            + "-\(line)-\(parameterName ?? "")"
    }

    public init(
        kind: MXMetalBindingKind, index: Int?,
        parameterName: String?, functionName: String,
        functionKind: MXMetalFunctionKind, line: Int
    ) {
        self.kind = kind
        self.index = index
        self.parameterName = parameterName
        self.functionName = functionName
        self.functionKind = functionKind
        self.line = line
    }
}

/// 一个 kernel / vertex / fragment 入口（定义或声明）。
public struct MXMetalFunction: Equatable, Sendable, Identifiable {
    public var kind: MXMetalFunctionKind
    public var name: String
    public var returnType: String
    public var line: Int
    public var parameters: [MXMetalParameter]
    public var bindings: [MXMetalBinding]
    /// true = 有函数体；false = 只有声明（以 ; 结尾），
    /// 声明不能被 makeFunction 找到。
    public var isDefinition: Bool
    /// 是否有 [[stage_in]] 参数。用 stage_in 时 Swift 侧
    /// setVertexBuffer 的索引对应顶点描述符布局而不是
    /// [[buffer]]，交叉检查据此跳过顶点 buffer 对照。
    public var hasStageIn: Bool

    public var id: String { "\(kind.rawValue)-\(name)-\(line)" }

    public init(
        kind: MXMetalFunctionKind, name: String,
        returnType: String, line: Int,
        parameters: [MXMetalParameter],
        bindings: [MXMetalBinding], isDefinition: Bool,
        hasStageIn: Bool
    ) {
        self.kind = kind
        self.name = name
        self.returnType = returnType
        self.line = line
        self.parameters = parameters
        self.bindings = bindings
        self.isDefinition = isDefinition
        self.hasStageIn = hasStageIn
    }
}

public enum MXMetalIssueSeverity: String, Codable, Equatable,
    Sendable {
    case error
    case warning
    case info

    public var rank: Int {
        switch self {
        case .error: return 0
        case .warning: return 1
        case .info: return 2
        }
    }

    public func title(chinese: Bool) -> String {
        switch self {
        case .error: return chinese ? "错误" : "Error"
        case .warning: return chinese ? "警告" : "Warning"
        case .info: return chinese ? "提示" : "Info"
        }
    }

    public var systemImage: String {
        switch self {
        case .error: return "xmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }
}

public enum MXMetalIssueCode: String, Codable, Equatable, Sendable {
    case noEntryPoint
    case missingExpectedEntry
    case duplicateFunctionName
    case duplicateBindingIndex
    case bindingIndexOutOfRange
    case malformedBinding
    case orphanBinding
    case kernelNonVoidReturn
    case vertexVoidReturn
    case unpairedVertex
    case unpairedFragment
    case declarationWithoutBody
    case missingMetalStdlibInclude
    case unbalancedBraces
    case unbalancedParentheses
    case duplicateParameterName
    case swiftFunctionNotFound
    case swiftBindingIndexUnmatched
    case entryNotReferencedFromSwift
}

/// 一条检查结论。line 为 1 起的行号；跨文件结论的 line
/// 指它所说的那份源码（消息里会写明 Swift / .metal）。
public struct MXMetalIssue: Equatable, Sendable, Identifiable {
    public var severity: MXMetalIssueSeverity
    public var code: MXMetalIssueCode
    public var line: Int?
    public var messageChinese: String
    public var messageEnglish: String

    public var id: String {
        "\(code.rawValue)-\(line.map { String($0) } ?? "-")"
            + "-\(messageEnglish)"
    }

    public init(
        severity: MXMetalIssueSeverity, code: MXMetalIssueCode,
        line: Int?, messageChinese: String, messageEnglish: String
    ) {
        self.severity = severity
        self.code = code
        self.line = line
        self.messageChinese = messageChinese
        self.messageEnglish = messageEnglish
    }

    public func message(chinese: Bool) -> String {
        chinese ? messageChinese : messageEnglish
    }
}

/// 一份 .metal 源码的扫描 + 校验结果。
public struct MXMetalShaderReport: Equatable, Sendable {
    public var functions: [MXMetalFunction]
    public var structNames: [String]
    public var includes: [String]
    public var usesMetalNamespace: Bool
    public var issues: [MXMetalIssue]

    public init(
        functions: [MXMetalFunction], structNames: [String],
        includes: [String], usesMetalNamespace: Bool,
        issues: [MXMetalIssue]
    ) {
        self.functions = functions
        self.structNames = structNames
        self.includes = includes
        self.usesMetalNamespace = usesMetalNamespace
        self.issues = issues
    }

    /// 有定义的入口（声明不算，makeFunction 找不到它）。
    public var entryPoints: [MXMetalFunction] {
        functions.filter(\.isDefinition)
    }

    public var bindings: [MXMetalBinding] {
        functions.flatMap(\.bindings)
    }

    public var errors: [MXMetalIssue] {
        issues.filter { $0.severity == .error }
    }

    public var warnings: [MXMetalIssue] {
        issues.filter { $0.severity == .warning }
    }

    /// 无错误才算通过静态检查；警告不拦，但要在界面明说。
    public var isValid: Bool { errors.isEmpty }

    public func functions(
        of kind: MXMetalFunctionKind
    ) -> [MXMetalFunction] {
        entryPoints.filter { $0.kind == kind }
    }

    public func summary(chinese: Bool) -> String {
        let vertex = functions(of: .vertex).count
        let fragment = functions(of: .fragment).count
        let kernel = functions(of: .kernel).count
        if chinese {
            return "顶点 \(vertex) · 片段 \(fragment) · "
                + "计算 \(kernel) · 绑定 \(bindings.count) · "
                + "错误 \(errors.count) · 警告 \(warnings.count)"
        }
        return "Vertex \(vertex) · Fragment \(fragment) · "
            + "Compute \(kernel) · Bindings \(bindings.count) · "
            + "Errors \(errors.count) · Warnings \(warnings.count)"
    }
}

// MARK: - Swift 侧引用

public enum MXMetalSwiftStage: String, Equatable, Sendable {
    case vertex
    case fragment
    case compute

    public var functionKind: MXMetalFunctionKind {
        switch self {
        case .vertex: return .vertex
        case .fragment: return .fragment
        case .compute: return .kernel
        }
    }

    public func title(chinese: Bool) -> String {
        functionKind.title(chinese: chinese)
    }
}

/// Swift 源码里一处与 Metal 入口/绑定有关的调用：
/// makeFunction(name:) 或 set*Buffer/Texture/SamplerState
/// 的 index:。index / functionName 为 nil 表示写的是变量
/// 而不是字面量，静态检查看不出具体值，会跳过对照。
public struct MXMetalSwiftReference: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case functionName
        case buffer
        case texture
        case sampler
    }

    public var kind: Kind
    public var stage: MXMetalSwiftStage?
    public var functionName: String?
    public var index: Int?
    public var line: Int
    public var callName: String

    public init(
        kind: Kind, stage: MXMetalSwiftStage?,
        functionName: String?, index: Int?, line: Int,
        callName: String
    ) {
        self.kind = kind
        self.stage = stage
        self.functionName = functionName
        self.index = index
        self.line = line
        self.callName = callName
    }
}

// MARK: - 扫描与校验

public enum MXMetalShaderAnalyzer {

    /// 扫描并校验一份 .metal 源码。
    /// expectedEntryPoints：调用方期望存在的入口名（如
    /// Swift 侧要 makeFunction 的名字），缺了逐个报错。
    public static func analyze(
        _ source: String,
        expectedEntryPoints: [String] = []
    ) -> MXMetalShaderReport {
        let chars = strippedCharacters(source, stripStrings: true)
        let lineStarts = makeLineStarts(chars)
        func line(at offset: Int) -> Int {
            lineNumber(at: offset, lineStarts: lineStarts)
        }

        let identifiers = identifierOccurrences(in: chars)
        var functions: [MXMetalFunction] = []
        var parameterRanges: [(start: Int, end: Int)] = []

        for occurrence in identifiers {
            guard let kind = MXMetalFunctionKind(
                rawValue: occurrence.name
            ) else { continue }
            // a.vertex / ns::vertex 不是入口声明。
            if previousSignificantCharacter(
                in: chars, before: occurrence.start
            ) == "." {
                continue
            }
            guard let parsed = parseEntryFunction(
                kind: kind, keyword: occurrence, chars: chars,
                identifiers: identifiers, line: line
            ) else { continue }
            functions.append(parsed.function)
            parameterRanges.append(parsed.parameterRange)
        }
        functions.sort { $0.line < $1.line }

        var issues: [MXMetalIssue] = []
        let definitions = functions.filter(\.isDefinition)

        // 缺失入口：一个有定义的入口都没有。
        if definitions.isEmpty {
            issues.append(MXMetalIssue(
                severity: .error, code: .noEntryPoint, line: nil,
                messageChinese: "没有找到任何入口函数定义"
                    + "（kernel / vertex / fragment）。"
                    + "makeFunction 按名字找入口，"
                    + "没有入口的 .metal 编进 metallib 也用不了。",
                messageEnglish: "No entry-point definition "
                    + "(kernel / vertex / fragment) found. "
                    + "makeFunction looks entries up by name, "
                    + "so a .metal file without one is unusable "
                    + "even if it reaches a metallib."
            ))
        }
        for expected in expectedEntryPoints
        where !definitions.contains(where: { $0.name == expected }) {
            issues.append(MXMetalIssue(
                severity: .error, code: .missingExpectedEntry,
                line: nil,
                messageChinese: "缺少期望的入口函数 "
                    + "「\(expected)」：Swift 侧 "
                    + "makeFunction(name: \"\(expected)\") "
                    + "会返回 nil。",
                messageEnglish: "Expected entry point "
                    + "\"\(expected)\" is missing: "
                    + "makeFunction(name: \"\(expected)\") "
                    + "on the Swift side will return nil."
            ))
        }

        // 重复入口名：普通函数可以重载，但入口按名字查找，
        // 两个同名定义必然冲突。声明 + 定义同名是正常的，
        // 只查定义之间。
        var definitionsByName: [String: [MXMetalFunction]] = [:]
        for function in definitions {
            definitionsByName[function.name, default: []]
                .append(function)
        }
        for (name, group) in definitionsByName where group.count > 1 {
            let lines = group.map { String($0.line) }
                .joined(separator: "、")
            issues.append(MXMetalIssue(
                severity: .error, code: .duplicateFunctionName,
                line: group.first?.line,
                messageChinese: "入口函数名「\(name)」重复定义"
                    + "（第 \(lines) 行）。入口按名字查找，"
                    + "同名定义会互相冲突，请改名。",
                messageEnglish: "Entry point \"\(name)\" is "
                    + "defined more than once (lines \(lines)). "
                    + "Entries are looked up by name, so "
                    + "duplicate definitions conflict; rename one."
            ))
        }

        // 逐函数检查。
        for function in functions {
            if !function.isDefinition {
                issues.append(MXMetalIssue(
                    severity: .warning,
                    code: .declarationWithoutBody,
                    line: function.line,
                    messageChinese: "「\(function.name)」只有声明、"
                        + "没有函数体（第 \(function.line) 行），"
                        + "makeFunction 找不到它。",
                    messageEnglish: "\"\(function.name)\" is only "
                        + "declared, with no body (line "
                        + "\(function.line)); makeFunction "
                        + "cannot find it."
                ))
            }
            if function.kind == .kernel,
               function.returnType != "void" {
                issues.append(MXMetalIssue(
                    severity: .error, code: .kernelNonVoidReturn,
                    line: function.line,
                    messageChinese: "kernel「\(function.name)」"
                        + "返回类型是「\(function.returnType)」，"
                        + "compute 入口必须返回 void，"
                        + "结果写回 [[buffer]] 绑定的内存。",
                    messageEnglish: "Kernel \"\(function.name)\" "
                        + "returns \"\(function.returnType)\"; "
                        + "compute entries must return void and "
                        + "write results through [[buffer]] memory."
                ))
            }
            if function.kind == .vertex,
               function.returnType == "void" {
                issues.append(MXMetalIssue(
                    severity: .error, code: .vertexVoidReturn,
                    line: function.line,
                    messageChinese: "顶点函数「\(function.name)」"
                        + "返回 void：顶点阶段必须返回带 "
                        + "[[position]] 的结构体或 float4。",
                    messageEnglish: "Vertex function "
                        + "\"\(function.name)\" returns void; "
                        + "the vertex stage must return a struct "
                        + "with [[position]] or a float4."
                ))
            }

            // 同一函数内同类绑定索引重复。跨函数同索引是
            // 正常的（各阶段参数表独立），不报。
            var bindingsByKey: [String: [MXMetalBinding]] = [:]
            for binding in function.bindings {
                guard let index = binding.index else { continue }
                let key = "\(binding.kind.rawValue)-\(index)"
                bindingsByKey[key, default: []].append(binding)
                if index < 0 || index > binding.kind.maxIndex {
                    issues.append(MXMetalIssue(
                        severity: .error,
                        code: .bindingIndexOutOfRange,
                        line: binding.line,
                        messageChinese: "「\(function.name)」的 "
                            + "[[\(binding.kind.rawValue)(\(index))]]"
                            + " 索引越界：\(binding.kind.title(chinese: true))"
                            + "参数表索引只能是 "
                            + "0...\(binding.kind.maxIndex)。",
                        messageEnglish: "[[\(binding.kind.rawValue)"
                            + "(\(index))]] in \"\(function.name)\" "
                            + "is out of range: "
                            + "\(binding.kind.title(chinese: false)) "
                            + "argument indices run "
                            + "0...\(binding.kind.maxIndex)."
                    ))
                }
            }
            for group in bindingsByKey.values where group.count > 1 {
                guard let first = group.first,
                      let index = first.index else { continue }
                let names = group
                    .map { $0.parameterName ?? "?" }
                    .joined(separator: "、")
                issues.append(MXMetalIssue(
                    severity: .error,
                    code: .duplicateBindingIndex,
                    line: first.line,
                    messageChinese: "「\(first.functionName)」里 "
                        + "[[\(first.kind.rawValue)(\(index))]] "
                        + "被多个参数占用（\(names)）。"
                        + "同一函数内同类绑定索引必须唯一，"
                        + "Swift 侧 set 到这个索引时分不清给谁。",
                    messageEnglish: "[[\(first.kind.rawValue)"
                        + "(\(index))]] is claimed by several "
                        + "parameters (\(names)) in "
                        + "\"\(first.functionName)\". Binding "
                        + "indices must be unique per function "
                        + "and kind, or the Swift side cannot "
                        + "tell which parameter it is feeding."
                ))
            }

            // 参数重名。
            var parameterLines: [String: [Int]] = [:]
            for parameter in function.parameters {
                guard let name = parameter.name else { continue }
                parameterLines[name, default: []]
                    .append(parameter.line)
            }
            for (name, lines) in parameterLines where lines.count > 1 {
                issues.append(MXMetalIssue(
                    severity: .error,
                    code: .duplicateParameterName,
                    line: lines.first,
                    messageChinese: "「\(function.name)」里参数名"
                        + "「\(name)」重复（第 "
                        + lines.map { String($0) }
                            .joined(separator: "、")
                        + " 行）。",
                    messageEnglish: "Parameter \"\(name)\" is "
                        + "repeated in \"\(function.name)\" "
                        + "(lines "
                        + lines.map { String($0) }
                            .joined(separator: ", ")
                        + ")."
                ))
            }
        }

        // 顶点/片段不成对：渲染管线两者都要，但可能拆在
        // 不同 .metal 文件里，所以只是警告。
        let hasVertex = definitions.contains { $0.kind == .vertex }
        let hasFragment = definitions.contains {
            $0.kind == .fragment
        }
        if hasVertex && !hasFragment {
            issues.append(MXMetalIssue(
                severity: .warning, code: .unpairedVertex, line: nil,
                messageChinese: "有顶点函数、没有片段函数。"
                    + "渲染管线两者都要；如果片段函数在另一个 "
                    + ".metal 文件里可忽略这条。",
                messageEnglish: "Vertex function present but no "
                    + "fragment function. A render pipeline "
                    + "needs both; ignore this if the fragment "
                    + "function lives in another .metal file."
            ))
        }
        if hasFragment && !hasVertex {
            issues.append(MXMetalIssue(
                severity: .warning, code: .unpairedFragment,
                line: nil,
                messageChinese: "有片段函数、没有顶点函数。"
                    + "渲染管线两者都要；如果顶点函数在另一个 "
                    + ".metal 文件里可忽略这条。",
                messageEnglish: "Fragment function present but "
                    + "no vertex function. A render pipeline "
                    + "needs both; ignore this if the vertex "
                    + "function lives in another .metal file."
            ))
        }

        // 全局属性扫描：畸形绑定 + 不在入口参数里的绑定。
        for attribute in allAttributes(in: chars) {
            guard let kind = MXMetalBindingKind(
                rawValue: attribute.name
            ) else { continue }
            let attributeLine = line(at: attribute.start)
            if attribute.index == nil {
                issues.append(MXMetalIssue(
                    severity: .error, code: .malformedBinding,
                    line: attributeLine,
                    messageChinese: "第 \(attributeLine) 行的 "
                        + "[[\(kind.rawValue)]] 写法畸形："
                        + "必须写整数索引，如 "
                        + "[[\(kind.rawValue)(0)]]。",
                    messageEnglish: "Malformed "
                        + "[[\(kind.rawValue)]] on line "
                        + "\(attributeLine): it needs an integer "
                        + "index, e.g. [[\(kind.rawValue)(0)]]."
                ))
            }
            let insideEntryParameters = parameterRanges.contains {
                attribute.start >= $0.start
                    && attribute.start < $0.end
            }
            if !insideEntryParameters {
                issues.append(MXMetalIssue(
                    severity: .warning, code: .orphanBinding,
                    line: attributeLine,
                    messageChinese: "第 \(attributeLine) 行的 "
                        + "[[\(kind.rawValue)]] 不在入口函数参数里，"
                        + "Metal 不会为它绑定任何资源；"
                        + "绑定属性只能写在 kernel / vertex / "
                        + "fragment 的参数上。",
                    messageEnglish: "The [[\(kind.rawValue)]] on "
                        + "line \(attributeLine) is not on an "
                        + "entry-point parameter, so Metal binds "
                        + "nothing to it; binding attributes "
                        + "belong on kernel / vertex / fragment "
                        + "parameters."
                ))
            }
        }

        let includes = includeNames(in: source)
        if !definitions.isEmpty,
           !includes.contains("metal_stdlib") {
            issues.append(MXMetalIssue(
                severity: .warning,
                code: .missingMetalStdlibInclude, line: nil,
                messageChinese: "没有 #include <metal_stdlib>。"
                    + "texture2d、sampler 等标准类型都来自它，"
                    + "缺了大概率编译不过。",
                messageEnglish: "No #include <metal_stdlib>. "
                    + "Standard types such as texture2d and "
                    + "sampler come from it, so this will most "
                    + "likely not compile."
            ))
        }

        let braceDelta = chars.filter { $0 == "{" }.count
            - chars.filter { $0 == "}" }.count
        if braceDelta != 0 {
            issues.append(MXMetalIssue(
                severity: .error, code: .unbalancedBraces, line: nil,
                messageChinese: "大括号不配平：{ 比 } "
                    + (braceDelta > 0
                        ? "多 \(braceDelta) 个。"
                        : "少 \(-braceDelta) 个。"),
                messageEnglish: "Unbalanced braces: "
                    + (braceDelta > 0
                        ? "\(braceDelta) more { than }."
                        : "\(-braceDelta) more } than {.")
            ))
        }
        let parenDelta = chars.filter { $0 == "(" }.count
            - chars.filter { $0 == ")" }.count
        if parenDelta != 0 {
            issues.append(MXMetalIssue(
                severity: .error,
                code: .unbalancedParentheses, line: nil,
                messageChinese: "圆括号不配平：( 比 ) "
                    + (parenDelta > 0
                        ? "多 \(parenDelta) 个。"
                        : "少 \(-parenDelta) 个。"),
                messageEnglish: "Unbalanced parentheses: "
                    + (parenDelta > 0
                        ? "\(parenDelta) more ( than )."
                        : "\(-parenDelta) more ) than (.")
            ))
        }

        return MXMetalShaderReport(
            functions: functions,
            structNames: structNames(
                chars: chars, identifiers: identifiers
            ),
            includes: includes,
            usesMetalNamespace: collapsedWhitespace(chars)
                .contains("using namespace metal"),
            issues: sortedIssues(issues)
        )
    }

    // MARK: Swift 引用扫描

    private static let swiftBindingCalls:
        [String: (MXMetalSwiftStage, MXMetalSwiftReference.Kind)] = [
            "setVertexBuffer": (.vertex, .buffer),
            "setVertexBytes": (.vertex, .buffer),
            "setVertexTexture": (.vertex, .texture),
            "setVertexSamplerState": (.vertex, .sampler),
            "setFragmentBuffer": (.fragment, .buffer),
            "setFragmentBytes": (.fragment, .buffer),
            "setFragmentTexture": (.fragment, .texture),
            "setFragmentSamplerState": (.fragment, .sampler),
            "setBuffer": (.compute, .buffer),
            "setBytes": (.compute, .buffer),
            "setTexture": (.compute, .texture),
            "setSamplerState": (.compute, .sampler),
        ]

    /// 扫描 Swift 源码里的 makeFunction(name:) 与
    /// set*Buffer/Texture/SamplerState(index:) 调用。
    /// 注释会被剥掉，字符串保留（入口名在字符串里）。
    public static func scanSwiftReferences(
        _ source: String
    ) -> [MXMetalSwiftReference] {
        let chars = strippedCharacters(source, stripStrings: false)
        let lineStarts = makeLineStarts(chars)
        var references: [MXMetalSwiftReference] = []

        for occurrence in identifierOccurrences(in: chars) {
            let isMakeFunction = occurrence.name == "makeFunction"
            guard isMakeFunction
                || swiftBindingCalls[occurrence.name] != nil
            else { continue }
            guard let call = callRange(
                after: occurrence.end, in: chars
            ) else { continue }
            let callLine = lineNumber(
                at: occurrence.start, lineStarts: lineStarts
            )
            if isMakeFunction {
                references.append(MXMetalSwiftReference(
                    kind: .functionName, stage: nil,
                    functionName: stringLiteralArgument(
                        label: "name", in: chars, range: call
                    ),
                    index: nil, line: callLine,
                    callName: occurrence.name
                ))
            } else if let mapping = swiftBindingCalls[
                occurrence.name
            ] {
                references.append(MXMetalSwiftReference(
                    kind: mapping.1, stage: mapping.0,
                    functionName: nil,
                    index: integerArgument(
                        label: "index", in: chars, range: call
                    ),
                    line: callLine, callName: occurrence.name
                ))
            }
        }
        return references
    }

    /// .metal 与 Swift 两边对照：入口名对不对得上、绑定
    /// 索引对不对得上。只报对照问题本身，不重复 analyze
    /// 的结论；界面把两份结论合并展示。
    public static func crossCheck(
        metalSource: String, swiftSource: String
    ) -> [MXMetalIssue] {
        let report = analyze(metalSource)
        let references = scanSwiftReferences(swiftSource)
        var issues: [MXMetalIssue] = []
        let definitionNames = Set(report.entryPoints.map(\.name))

        for reference in references
        where reference.kind == .functionName {
            guard let name = reference.functionName else { continue }
            if !definitionNames.contains(name) {
                issues.append(MXMetalIssue(
                    severity: .error,
                    code: .swiftFunctionNotFound,
                    line: reference.line,
                    messageChinese: "Swift 第 \(reference.line) 行 "
                        + "makeFunction(name: \"\(name)\")，"
                        + "但这份 .metal 里没有叫「\(name)」的"
                        + "入口定义，运行时会拿到 nil。",
                    messageEnglish: "Swift line \(reference.line) "
                        + "calls makeFunction(name: \"\(name)\"), "
                        + "but this .metal file defines no entry "
                        + "named \"\(name)\"; it will get nil "
                        + "at runtime."
                ))
            }
        }

        for reference in references where reference.kind != .functionName {
            guard let stage = reference.stage,
                  let index = reference.index else { continue }
            let stageFunctions = report.functions(
                of: stage.functionKind
            )
            // stage_in 的顶点 buffer 索引对应顶点描述符，
            // 不是 [[buffer]]，对照不了就跳过、不误报。
            if stage == .vertex, reference.kind == .buffer,
               stageFunctions.contains(where: \.hasStageIn) {
                continue
            }
            let bindingKind: MXMetalBindingKind
            switch reference.kind {
            case .buffer: bindingKind = .buffer
            case .texture: bindingKind = .texture
            case .sampler: bindingKind = .sampler
            case .functionName: continue
            }
            let knownIndices = Set(
                stageFunctions.flatMap(\.bindings)
                    .filter { $0.kind == bindingKind }
                    .compactMap(\.index)
            )
            if !knownIndices.contains(index) {
                let known = knownIndices.sorted()
                    .map { String($0) }.joined(separator: "、")
                issues.append(MXMetalIssue(
                    severity: .error,
                    code: .swiftBindingIndexUnmatched,
                    line: reference.line,
                    messageChinese: "Swift 第 \(reference.line) 行 "
                        + "\(reference.callName)(…, index: \(index))，"
                        + "但\(stage.title(chinese: true))函数里没有 "
                        + "[[\(bindingKind.rawValue)(\(index))]]"
                        + (known.isEmpty
                            ? "（该阶段没有任何"
                                + "\(bindingKind.title(chinese: true))绑定）。"
                            : "（现有索引：\(known)）。")
                        + "两边索引必须一致，资源才送得到参数手里。",
                    messageEnglish: "Swift line \(reference.line) "
                        + "calls \(reference.callName)(…, "
                        + "index: \(index)), but no "
                        + "\(stage.title(chinese: false)) function "
                        + "declares [[\(bindingKind.rawValue)"
                        + "(\(index))]]"
                        + (known.isEmpty
                            ? " (that stage has no "
                                + "\(bindingKind.title(chinese: false)) "
                                + "bindings at all)."
                            : " (existing indices: \(known)).")
                        + " Indices must match on both sides for "
                        + "the resource to reach the parameter."
                ))
            }
        }

        // .metal 里有、Swift 里从没 makeFunction 过的入口：
        // 可能是给别处用的，只提示。Swift 里一个
        // makeFunction 都没有时不报，避免整屏噪声。
        let referencedNames = Set(
            references.compactMap(\.functionName)
        )
        if !referencedNames.isEmpty {
            for function in report.entryPoints
            where !referencedNames.contains(function.name) {
                issues.append(MXMetalIssue(
                    severity: .info,
                    code: .entryNotReferencedFromSwift,
                    line: function.line,
                    messageChinese: "入口「\(function.name)」"
                        + "（.metal 第 \(function.line) 行）"
                        + "在贴入的 Swift 源码里没有被 "
                        + "makeFunction 引用；如果它在别处用"
                        + "可忽略。",
                    messageEnglish: "Entry \"\(function.name)\" "
                        + "(.metal line \(function.line)) is not "
                        + "referenced by makeFunction in the "
                        + "pasted Swift source; ignore this if "
                        + "it is used elsewhere."
                ))
            }
        }
        return sortedIssues(issues)
    }

    private static func sortedIssues(
        _ issues: [MXMetalIssue]
    ) -> [MXMetalIssue] {
        issues.sorted {
            if $0.severity.rank != $1.severity.rank {
                return $0.severity.rank < $1.severity.rank
            }
            let leftLine = $0.line ?? Int.max
            let rightLine = $1.line ?? Int.max
            if leftLine != rightLine { return leftLine < rightLine }
            return $0.code.rawValue < $1.code.rawValue
        }
    }
}

// MARK: - 词法扫描（私有）

extension MXMetalShaderAnalyzer {

    struct IdentifierOccurrence {
        var name: String
        var start: Int
        var end: Int  // 不含
    }

    struct AttributeOccurrence {
        var name: String
        /// 括号里的整数；没写括号或不是整数时为 nil。
        var index: Int?
        var start: Int
        var end: Int  // 不含，指向 ]] 之后
    }

    /// 把注释（以及可选的字符串/字符字面量）替换成空格，
    /// 保留换行与总长度，于是行号和偏移与原文一一对应，
    /// 注释里写的 kernel / [[buffer(0)]] 不会误报。
    /// .metal 模式还把预处理行（#include 等）整行抹掉，
    /// 免得 #define 里的关键字被当成入口。
    static func strippedCharacters(
        _ source: String, stripStrings: Bool
    ) -> [Character] {
        var chars = Array(source)
        let count = chars.count
        var index = 0
        while index < count {
            let current = chars[index]
            let next: Character? = index + 1 < count
                ? chars[index + 1] : nil
            if current == "/", next == "/" {
                while index < count, chars[index] != "\n" {
                    chars[index] = " "
                    index += 1
                }
                continue
            }
            if current == "/", next == "*" {
                chars[index] = " "
                chars[index + 1] = " "
                index += 2
                while index < count {
                    if chars[index] == "*",
                       index + 1 < count, chars[index + 1] == "/" {
                        chars[index] = " "
                        chars[index + 1] = " "
                        index += 2
                        break
                    }
                    if chars[index] != "\n" { chars[index] = " " }
                    index += 1
                }
                continue
            }
            if current == "\"" || (stripStrings && current == "'") {
                let quote = current
                if stripStrings { chars[index] = " " }
                index += 1
                while index < count, chars[index] != "\n" {
                    if chars[index] == "\\" {
                        if stripStrings {
                            chars[index] = " "
                            if index + 1 < count,
                               chars[index + 1] != "\n" {
                                chars[index + 1] = " "
                            }
                        }
                        index += 2
                        continue
                    }
                    let isClosing = chars[index] == quote
                    if stripStrings { chars[index] = " " }
                    index += 1
                    if isClosing { break }
                }
                continue
            }
            index += 1
        }
        if stripStrings {
            blankPreprocessorLines(&chars)
        }
        return chars
    }

    private static func blankPreprocessorLines(
        _ chars: inout [Character]
    ) {
        var index = 0
        while index < chars.count {
            var cursor = index
            while cursor < chars.count,
                  chars[cursor] == " " || chars[cursor] == "\t" {
                cursor += 1
            }
            if cursor < chars.count, chars[cursor] == "#" {
                while index < chars.count, chars[index] != "\n" {
                    chars[index] = " "
                    index += 1
                }
            } else {
                while index < chars.count, chars[index] != "\n" {
                    index += 1
                }
            }
            index += 1  // 跳过换行
        }
    }

    static func makeLineStarts(_ chars: [Character]) -> [Int] {
        var starts = [0]
        for (offset, character) in chars.enumerated()
        where character == "\n" {
            starts.append(offset + 1)
        }
        return starts
    }

    static func lineNumber(
        at offset: Int, lineStarts: [Int]
    ) -> Int {
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lineStarts[middle] <= offset {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low + 1
    }

    private static func isIdentifierStart(_ c: Character) -> Bool {
        c == "_" || c.isLetter
    }

    private static func isIdentifierCharacter(
        _ c: Character
    ) -> Bool {
        c == "_" || c.isLetter || c.isNumber
    }

    static func identifierOccurrences(
        in chars: [Character]
    ) -> [IdentifierOccurrence] {
        var result: [IdentifierOccurrence] = []
        var index = 0
        while index < chars.count {
            if isIdentifierStart(chars[index]) {
                let start = index
                while index < chars.count,
                      isIdentifierCharacter(chars[index]) {
                    index += 1
                }
                result.append(IdentifierOccurrence(
                    name: String(chars[start..<index]),
                    start: start, end: index
                ))
            } else {
                index += 1
            }
        }
        return result
    }

    private static func previousSignificantCharacter(
        in chars: [Character], before offset: Int
    ) -> Character? {
        var index = offset - 1
        while index >= 0 {
            let character = chars[index]
            if character != " ", character != "\t",
               character != "\n", character != "\r" {
                return character
            }
            index -= 1
        }
        return nil
    }

    private static func substring(
        _ chars: [Character], _ range: Range<Int>
    ) -> String {
        let lower = max(0, min(range.lowerBound, chars.count))
        let upper = max(lower, min(range.upperBound, chars.count))
        return String(chars[lower..<upper])
    }

    static func collapsedWhitespace(_ chars: [Character]) -> String {
        String(chars)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private static func collapsed(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// 找与 start 处 '(' 配对的 ')' 位置（不含），
    /// 找不到返回 nil。
    private static func matchingParenthesis(
        in chars: [Character], openAt start: Int
    ) -> Int? {
        var depth = 0
        var index = start
        while index < chars.count {
            if chars[index] == "(" { depth += 1 }
            if chars[index] == ")" {
                depth -= 1
                if depth == 0 { return index }
            }
            index += 1
        }
        return nil
    }

    /// 扫描全部 [[name]] / [[name(index)]] 属性。
    static func allAttributes(
        in chars: [Character]
    ) -> [AttributeOccurrence] {
        var result: [AttributeOccurrence] = []
        var index = 0
        while index + 1 < chars.count {
            guard chars[index] == "[", chars[index + 1] == "["
            else {
                index += 1
                continue
            }
            // 找配对的 ]]
            var cursor = index + 2
            var closing: Int?
            while cursor + 1 < chars.count {
                if chars[cursor] == "]",
                   chars[cursor + 1] == "]" {
                    closing = cursor
                    break
                }
                // 属性里不会有 { } ;，碰到说明不是属性。
                if chars[cursor] == "{" || chars[cursor] == "}"
                    || chars[cursor] == ";" {
                    break
                }
                cursor += 1
            }
            guard let closingIndex = closing else {
                index += 2
                continue
            }
            let inner = substring(
                chars, (index + 2)..<closingIndex
            )
            if let attribute = parseAttribute(
                inner, start: index, end: closingIndex + 2
            ) {
                result.append(attribute)
            }
            index = closingIndex + 2
        }
        return result
    }

    private static func parseAttribute(
        _ inner: String, start: Int, end: Int
    ) -> AttributeOccurrence? {
        let trimmed = inner.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard let first = trimmed.first,
              first == "_" || first.isLetter else { return nil }
        var nameEnd = trimmed.startIndex
        while nameEnd < trimmed.endIndex {
            let character = trimmed[nameEnd]
            guard character == "_" || character.isLetter
                || character.isNumber else { break }
            nameEnd = trimmed.index(after: nameEnd)
        }
        let name = String(trimmed[..<nameEnd])
        let rest = trimmed[nameEnd...]
            .trimmingCharacters(in: .whitespaces)
        var indexValue: Int?
        if rest.hasPrefix("("), rest.hasSuffix(")") {
            let digits = rest.dropFirst().dropLast()
                .trimmingCharacters(in: .whitespaces)
            indexValue = parseIntegerLiteral(String(digits))
        }
        return AttributeOccurrence(
            name: name, index: indexValue, start: start, end: end
        )
    }

    /// 十进制与 0x 十六进制整数（含负号）。
    static func parseIntegerLiteral(_ text: String) -> Int? {
        var value = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "_", with: "")
        var sign = 1
        if value.hasPrefix("-") {
            sign = -1
            value = String(value.dropFirst())
        } else if value.hasPrefix("+") {
            value = String(value.dropFirst())
        }
        // 去掉整数后缀 u/U/l/L。
        while let last = value.last,
              "uUlL".contains(last) {
            value = String(value.dropLast())
        }
        guard !value.isEmpty else { return nil }
        if value.hasPrefix("0x") || value.hasPrefix("0X") {
            guard let parsed = Int(value.dropFirst(2), radix: 16)
            else { return nil }
            return sign * parsed
        }
        guard value.allSatisfy(\.isNumber),
              let parsed = Int(value) else { return nil }
        return sign * parsed
    }

    // MARK: 入口函数解析

    static func parseEntryFunction(
        kind: MXMetalFunctionKind,
        keyword: IdentifierOccurrence,
        chars: [Character],
        identifiers: [IdentifierOccurrence],
        line: (Int) -> Int
    ) -> (function: MXMetalFunction,
          parameterRange: (start: Int, end: Int))? {
        // 关键字之后找参数表的 '('；先碰到 ; { } 说明
        // 这不是函数声明（如把 vertex 当普通词用）。
        var cursor = keyword.end
        var openParen: Int?
        let limit = min(chars.count, keyword.end + 600)
        while cursor < limit {
            let character = chars[cursor]
            if character == "(" {
                openParen = cursor
                break
            }
            if character == ";" || character == "{"
                || character == "}" || character == "=" {
                return nil
            }
            cursor += 1
        }
        guard let open = openParen,
              let close = matchingParenthesis(
                in: chars, openAt: open
              ) else { return nil }

        // 函数名 = '(' 前最后一个标识符，且两者之间只有空白。
        guard let nameOccurrence = identifiers.last(where: {
            $0.start >= keyword.end && $0.end <= open
                && substring(chars, $0.end..<open)
                    .trimmingCharacters(
                        in: .whitespacesAndNewlines
                    ).isEmpty
        }) else { return nil }

        let returnType = collapsed(
            removingAttributes(
                substring(chars, keyword.end..<nameOccurrence.start)
            )
        )

        // 参数表之后跳过空白与属性，看是 { 还是 ;
        var after = close + 1
        while after < chars.count {
            while after < chars.count, chars[after].isWhitespace {
                after += 1
            }
            if after + 1 < chars.count, chars[after] == "[",
               chars[after + 1] == "[",
               let attributeEnd = attributeEnd(
                in: chars, startingAt: after
               ) {
                after = attributeEnd
                continue
            }
            break
        }
        let isDefinition = after < chars.count
            && chars[after] == "{"

        let parameterSlices = splitParameters(
            chars: chars, range: (open + 1)..<close
        )
        var parameters: [MXMetalParameter] = []
        var bindings: [MXMetalBinding] = []
        var hasStageIn = false
        for slice in parameterSlices {
            let sliceChars = Array(
                chars[slice.start..<slice.end]
            )
            let attributes = allAttributes(in: sliceChars)
                .map {
                    AttributeOccurrence(
                        name: $0.name, index: $0.index,
                        start: $0.start + slice.start,
                        end: $0.end + slice.start
                    )
                }
            if attributes.contains(where: { $0.name == "stage_in" }) {
                hasStageIn = true
            }
            let declaration = collapsed(
                removingAttributes(
                    substring(chars, slice.start..<slice.end)
                )
            )
            let parameterName = parameterName(
                declaration: declaration
            )
            parameters.append(MXMetalParameter(
                name: parameterName,
                declaration: declaration,
                line: line(slice.start),
                attributes: attributes.map(\.name)
            ))
            for attribute in attributes {
                guard let bindingKind = MXMetalBindingKind(
                    rawValue: attribute.name
                ) else { continue }
                bindings.append(MXMetalBinding(
                    kind: bindingKind,
                    index: attribute.index,
                    parameterName: parameterName,
                    functionName: nameOccurrence.name,
                    functionKind: kind,
                    line: line(attribute.start)
                ))
            }
        }

        let function = MXMetalFunction(
            kind: kind,
            name: nameOccurrence.name,
            returnType: returnType,
            line: line(keyword.start),
            parameters: parameters,
            bindings: bindings,
            isDefinition: isDefinition,
            hasStageIn: hasStageIn
        )
        return (function, (open, close + 1))
    }

    private static func attributeEnd(
        in chars: [Character], startingAt start: Int
    ) -> Int? {
        var cursor = start + 2
        while cursor + 1 < chars.count {
            if chars[cursor] == "]", chars[cursor + 1] == "]" {
                return cursor + 2
            }
            cursor += 1
        }
        return nil
    }

    /// 按顶层逗号切参数表，<>（模板）/() /[] /{} 内的
    /// 逗号不切，如 texture2d<float, access::sample>。
    private static func splitParameters(
        chars: [Character], range: Range<Int>
    ) -> [(start: Int, end: Int)] {
        var slices: [(start: Int, end: Int)] = []
        var depthParen = 0
        var depthBracket = 0
        var depthBrace = 0
        var depthAngle = 0
        var sliceStart = range.lowerBound
        var index = range.lowerBound
        while index < range.upperBound {
            switch chars[index] {
            case "(": depthParen += 1
            case ")": depthParen = max(0, depthParen - 1)
            case "[": depthBracket += 1
            case "]": depthBracket = max(0, depthBracket - 1)
            case "{": depthBrace += 1
            case "}": depthBrace = max(0, depthBrace - 1)
            case "<": depthAngle += 1
            case ">": depthAngle = max(0, depthAngle - 1)
            case ",":
                if depthParen == 0, depthBracket == 0,
                   depthBrace == 0, depthAngle == 0 {
                    slices.append((sliceStart, index))
                    sliceStart = index + 1
                }
            default:
                break
            }
            index += 1
        }
        slices.append((sliceStart, range.upperBound))
        // 去掉空参数（无参函数、尾随逗号）与纯 void。
        return slices.filter { slice in
            let text = substring(chars, slice.start..<slice.end)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return !text.isEmpty && text != "void"
        }
    }

    /// 去掉文本里的 [[...]] 属性段。
    private static func removingAttributes(_ text: String) -> String {
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(after: index)
            if text[index] == "[", next < text.endIndex,
               text[next] == "[",
               let closing = text.range(
                of: "]]", range: next..<text.endIndex
               ) {
                result += " "
                index = closing.upperBound
                continue
            }
            result.append(text[index])
            index = next
        }
        return result
    }

    /// 参数名 = 声明里最后一个标识符；只有一个标识符时
    /// 那是类型本身、参数没名字，返回 nil。
    /// 数组参数 float values[4] 的名字是 values：
    /// 最后一个标识符是 values（4 不是标识符），成立。
    private static func parameterName(
        declaration: String
    ) -> String? {
        let names = identifierOccurrences(
            in: Array(declaration)
        ).map(\.name)
        guard names.count >= 2, let last = names.last else {
            return nil
        }
        // constant / device 等地址空间词不可能是名字，
        // 但它们只会出现在开头，不影响取最后一个。
        return last
    }

    static func structNames(
        chars: [Character],
        identifiers: [IdentifierOccurrence]
    ) -> [String] {
        var names: [String] = []
        for (position, occurrence) in identifiers.enumerated()
        where occurrence.name == "struct" {
            guard position + 1 < identifiers.count else { continue }
            let next = identifiers[position + 1]
            // struct Name { 或 struct Name : ... 才算定义；
            // struct Name variable; 是变量声明，不收。
            var cursor = next.end
            while cursor < chars.count, chars[cursor].isWhitespace {
                cursor += 1
            }
            guard cursor < chars.count,
                  chars[cursor] == "{" || chars[cursor] == ":"
            else { continue }
            if !names.contains(next.name) {
                names.append(next.name)
            }
        }
        return names
    }

    static func includeNames(in source: String) -> [String] {
        var names: [String] = []
        for rawLine in source.split(
            separator: "\n", omittingEmptySubsequences: false
        ) {
            let line = rawLine.trimmingCharacters(
                in: .whitespaces
            )
            guard line.hasPrefix("#include") else { continue }
            if let open = line.firstIndex(of: "<"),
               let close = line.firstIndex(of: ">"),
               open < close {
                names.append(String(
                    line[line.index(after: open)..<close]
                ))
            } else if let firstQuote = line.firstIndex(of: "\""),
                      let lastQuote = line.lastIndex(of: "\""),
                      firstQuote < lastQuote {
                names.append(String(
                    line[line.index(after: firstQuote)..<lastQuote]
                ))
            }
        }
        return names
    }

    // MARK: Swift 调用解析

    /// 标识符之后（跳过空白）若是 '('，返回括号内范围。
    static func callRange(
        after offset: Int, in chars: [Character]
    ) -> Range<Int>? {
        var cursor = offset
        while cursor < chars.count, chars[cursor].isWhitespace {
            cursor += 1
        }
        guard cursor < chars.count, chars[cursor] == "(",
              let close = matchingParenthesis(
                in: chars, openAt: cursor
              ) else { return nil }
        return (cursor + 1)..<close
    }

    /// 在调用范围里找 label: "字面量"。
    static func stringLiteralArgument(
        label: String, in chars: [Character],
        range: Range<Int>
    ) -> String? {
        guard let valueStart = argumentValueStart(
            label: label, in: chars, range: range
        ) else { return nil }
        var cursor = valueStart
        while cursor < range.upperBound, chars[cursor].isWhitespace {
            cursor += 1
        }
        guard cursor < range.upperBound, chars[cursor] == "\""
        else { return nil }
        cursor += 1
        var value = ""
        while cursor < range.upperBound, chars[cursor] != "\"" {
            if chars[cursor] == "\\" {
                // 插值 \(...) 或转义：不是纯字面量名字。
                return nil
            }
            value.append(chars[cursor])
            cursor += 1
        }
        return value.isEmpty ? nil : value
    }

    /// 在调用范围里找 label: 整数。
    static func integerArgument(
        label: String, in chars: [Character],
        range: Range<Int>
    ) -> Int? {
        guard let valueStart = argumentValueStart(
            label: label, in: chars, range: range
        ) else { return nil }
        var cursor = valueStart
        while cursor < range.upperBound, chars[cursor].isWhitespace {
            cursor += 1
        }
        let start = cursor
        while cursor < range.upperBound,
              chars[cursor].isNumber || chars[cursor] == "_"
                || chars[cursor] == "-"
                || chars[cursor] == "+"
                || chars[cursor] == "x" || chars[cursor] == "X"
                || ("a"..."f").contains(chars[cursor])
                || ("A"..."F").contains(chars[cursor]) {
            cursor += 1
        }
        guard cursor > start else { return nil }
        return parseIntegerLiteral(
            substring(chars, start..<cursor)
        )
    }

    static func argumentValueStart(
        label: String, in chars: [Character],
        range: Range<Int>
    ) -> Int? {
        for occurrence in identifierOccurrences(in: chars)
        where occurrence.name == label
            && occurrence.start >= range.lowerBound
            && occurrence.end <= range.upperBound {
            var cursor = occurrence.end
            while cursor < range.upperBound,
                  chars[cursor].isWhitespace {
                cursor += 1
            }
            if cursor < range.upperBound, chars[cursor] == ":" {
                return cursor + 1
            }
        }
        return nil
    }
}

// MARK: - 模板生成

/// 模板选项。baseName 会被清洗成合法标识符（如
/// "my shader!" -> MyShader），入口名由此派生：
/// myShaderVertex / myShaderFragment / myShaderKernel，
/// Swift 侧 makeFunction 的名字与之一一对应。
public struct MXMetalTemplateOptions: Equatable, Sendable {
    public var baseName: String
    /// 片段函数带 [[texture(0)]] + [[sampler(0)]]，
    /// Swift 骨架相应创建 1x1 纹理与采样器并绑定。
    public var includeTexture: Bool
    /// 片段函数带 constant Uniforms [[buffer(0)]]，
    /// Swift 骨架相应创建 uniform 缓冲区并绑定。
    public var includeUniformBuffer: Bool
    /// 生成代码里的注释语言。
    public var chineseComments: Bool

    public init(
        baseName: String = "Triangle",
        includeTexture: Bool = true,
        includeUniformBuffer: Bool = true,
        chineseComments: Bool = true
    ) {
        self.baseName = baseName
        self.includeTexture = includeTexture
        self.includeUniformBuffer = includeUniformBuffer
        self.chineseComments = chineseComments
    }

    public var typeName: String {
        MXMetalTemplates.sanitizedTypeName(baseName)
    }

    public var vertexFunctionName: String {
        Self.lowercasedFirst(typeName) + "Vertex"
    }

    public var fragmentFunctionName: String {
        Self.lowercasedFirst(typeName) + "Fragment"
    }

    public var kernelFunctionName: String {
        Self.lowercasedFirst(typeName) + "Kernel"
    }

    static func lowercasedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }
}

public enum MXMetalTemplateKind: String, CaseIterable, Equatable,
    Sendable, Identifiable {
    case renderMetal
    case computeMetal
    case combinedMetal
    case metalKitSwift
    case computeSwift

    public var id: String { rawValue }

    public var isMetalSource: Bool {
        switch self {
        case .renderMetal, .computeMetal, .combinedMetal:
            return true
        case .metalKitSwift, .computeSwift:
            return false
        }
    }

    public func title(chinese: Bool) -> String {
        switch self {
        case .renderMetal:
            return chinese
                ? "渲染 .metal（顶点 + 片段）"
                : "Render .metal (vertex + fragment)"
        case .computeMetal:
            return chinese
                ? "计算 .metal（kernel）"
                : "Compute .metal (kernel)"
        case .combinedMetal:
            return chinese
                ? "合一 .metal（渲染 + 计算）"
                : "Combined .metal (render + compute)"
        case .metalKitSwift:
            return chinese
                ? "Swift MetalKit 渲染骨架"
                : "Swift MetalKit render skeleton"
        case .computeSwift:
            return chinese
                ? "Swift compute 派发骨架"
                : "Swift compute dispatch skeleton"
        }
    }

    public func detail(chinese: Bool) -> String {
        switch self {
        case .renderMetal:
            return chinese
                ? "顶点读 [[buffer(0)]] 位置数组，片段读 "
                    + "uniform / 纹理 / 采样器；与 MetalKit "
                    + "骨架的绑定索引对齐。"
                : "Vertex reads positions from [[buffer(0)]]; "
                    + "fragment reads uniforms / texture / "
                    + "sampler. Indices match the MetalKit "
                    + "skeleton."
        case .computeMetal:
            return chinese
                ? "kernel 把输入缓冲区逐元素翻倍写回输出，"
                    + "带越界检查；与 compute 派发骨架对齐。"
                : "Kernel doubles each input element into the "
                    + "output buffer with a bounds check; "
                    + "matches the dispatch skeleton."
        case .combinedMetal:
            return chinese
                ? "渲染与计算入口放同一份 .metal，"
                    + "共用一次 #include。"
                : "Render and compute entries in one .metal "
                    + "file sharing a single #include."
        case .metalKitSwift:
            return chinese
                ? "MTKView + 渲染管线 + 三角形绘制。"
                    + "用 makeDefaultLibrary 加载 metallib，"
                    + "加载不到走失败分支不崩溃。"
                : "MTKView + render pipeline + triangle draw. "
                    + "Loads the metallib via "
                    + "makeDefaultLibrary and fails gracefully "
                    + "when it is missing."
        case .computeSwift:
            return chinese
                ? "创建计算管线、绑定三个缓冲区、"
                    + "按线程组派发并读回结果。"
                : "Builds a compute pipeline, binds three "
                    + "buffers, dispatches threadgroups and "
                    + "reads the result back."
        }
    }

    public func suggestedFileName(
        options: MXMetalTemplateOptions
    ) -> String {
        switch self {
        case .renderMetal:
            return "\(options.typeName).metal"
        case .computeMetal:
            return "\(options.typeName)Compute.metal"
        case .combinedMetal:
            return "\(options.typeName)Shaders.metal"
        case .metalKitSwift:
            return "\(options.typeName)Renderer.swift"
        case .computeSwift:
            return "\(options.typeName)Compute.swift"
        }
    }

    public func source(options: MXMetalTemplateOptions) -> String {
        switch self {
        case .renderMetal:
            return MXMetalTemplates.metalRenderSource(options)
        case .computeMetal:
            return MXMetalTemplates.metalComputeSource(options)
        case .combinedMetal:
            return MXMetalTemplates.metalCombinedSource(options)
        case .metalKitSwift:
            return MXMetalTemplates.swiftMetalKitSource(options)
        case .computeSwift:
            return MXMetalTemplates.swiftComputeSource(options)
        }
    }
}

public enum MXMetalTemplates {

    /// 把任意名字清洗成 PascalCase 标识符：非字母数字
    /// 当分隔符、每段首字母大写；数字开头或空名或与
    /// Metal/Swift 关键字撞名时补 Shader 前后缀。
    public static func sanitizedTypeName(_ raw: String) -> String {
        let parts = raw.split(whereSeparator: {
            !($0.isLetter || $0.isNumber)
        })
        var name = parts.map { part -> String in
            guard let first = part.first else { return "" }
            return first.uppercased() + part.dropFirst()
        }.joined()
        if name.isEmpty {
            name = "Shader"
        } else if let first = name.first, first.isNumber {
            name = "Shader" + name
        }
        let reserved: Set<String> = [
            "vertex", "fragment", "kernel", "metal", "struct",
            "class", "enum", "protocol", "extension", "func",
            "var", "let", "return", "void", "sampler", "texture",
            "buffer", "constant", "device", "threadgroup",
        ]
        if reserved.contains(name.lowercased()) {
            name += "Shader"
        }
        return name
    }

    static func comment(
        _ options: MXMetalTemplateOptions,
        chinese: String, english: String
    ) -> String {
        "// " + (options.chineseComments ? chinese : english)
    }

    private static func metalHeader(
        _ options: MXMetalTemplateOptions
    ) -> String {
        """
        \(comment(options,
            chinese: "由 MiniXcode Metal 模板生成。这是源码骨架："
                + "需要构建后端把 .metal 编译成 .metallib "
                + "打进 .app，Swift 侧 makeDefaultLibrary "
                + "才找得到入口。",
            english: "Generated by the MiniXcode Metal template. "
                + "This is a source skeleton: the build backend "
                + "must compile the .metal file into a .metallib "
                + "inside the .app before makeDefaultLibrary "
                + "can find these entries."))
        #include <metal_stdlib>
        using namespace metal;
        """
    }

    // MARK: .metal 渲染骨架

    public static func metalRenderSource(
        _ options: MXMetalTemplateOptions
    ) -> String {
        metalHeader(options) + "\n\n"
            + renderBody(options) + "\n"
    }

    private static func renderBody(
        _ options: MXMetalTemplateOptions
    ) -> String {
        let type = options.typeName
        var fragmentParameters = [
            "\(type)VertexOut in [[stage_in]]"
        ]
        if options.includeUniformBuffer {
            fragmentParameters.append(
                "constant \(type)Uniforms &uniforms [[buffer(0)]]"
            )
        }
        if options.includeTexture {
            fragmentParameters.append(
                "texture2d<float> colorTexture [[texture(0)]]"
            )
            fragmentParameters.append(
                "sampler colorSampler [[sampler(0)]]"
            )
        }
        let parameterList = fragmentParameters
            .joined(separator: ",\n    ")

        var fragmentBody: [String] = []
        if options.includeTexture {
            fragmentBody.append(
                "    float4 sampled = colorTexture.sample("
                    + "colorSampler, in.uv);"
            )
        } else {
            fragmentBody.append("    (void)in.uv;")
        }
        let baseColor = options.includeUniformBuffer
            ? "uniforms.color"
            : "float4(0.2, 0.6, 1.0, 1.0)"
        if options.includeTexture {
            fragmentBody.append(
                "    return float4(\(baseColor).rgb * sampled.rgb, "
                    + "\(baseColor).a);"
            )
        } else {
            fragmentBody.append("    return \(baseColor);")
        }

        var sections: [String] = []
        if options.includeUniformBuffer {
            sections.append("""
            \(comment(options,
                chinese: "与 Swift 侧同名结构体逐字段对应"
                    + "（float4 对 SIMD4<Float>）。改字段时"
                    + "两边一起改，并注意对齐填充。",
                english: "Mirrors the Swift struct field for field "
                    + "(float4 <-> SIMD4<Float>). Change both "
                    + "sides together and mind alignment padding."))
            struct \(type)Uniforms {
                float4 color;
            };
            """)
        }
        sections.append("""
        struct \(type)VertexOut {
            float4 position [[position]];
            float2 uv;
        };

        \(comment(options,
            chinese: "位置数组由 Swift 侧 setVertexBuffer(..., "
                + "index: 0) 送入，与 [[buffer(0)]] 对应。",
            english: "Positions arrive via setVertexBuffer(..., "
                + "index: 0) on the Swift side, matching "
                + "[[buffer(0)]]."))
        vertex \(type)VertexOut \(options.vertexFunctionName)(
            const device float2 *positions [[buffer(0)]],
            uint vertexID [[vertex_id]])
        {
            \(type)VertexOut out;
            float2 position = positions[vertexID];
            out.position = float4(position, 0.0, 1.0);
            out.uv = position * 0.5 + 0.5;
            return out;
        }

        fragment float4 \(options.fragmentFunctionName)(
            \(parameterList))
        {
        \(fragmentBody.joined(separator: "\n"))
        }
        """)
        return sections.joined(separator: "\n\n")
    }

    // MARK: .metal 计算骨架

    public static func metalComputeSource(
        _ options: MXMetalTemplateOptions
    ) -> String {
        metalHeader(options) + "\n\n"
            + computeBody(options) + "\n"
    }

    private static func computeBody(
        _ options: MXMetalTemplateOptions
    ) -> String {
        """
        \(comment(options,
            chinese: "三个缓冲区由 Swift 侧 setBuffer(..., index:) "
                + "按 0/1/2 送入。gid 可能超出 count"
                + "（线程组按整组派发），必须先做越界检查。",
            english: "The three buffers arrive via setBuffer(..., "
                + "index:) at 0/1/2 on the Swift side. gid can "
                + "exceed count because threadgroups dispatch "
                + "whole, so bounds-check first."))
        kernel void \(options.kernelFunctionName)(
            const device float *input [[buffer(0)]],
            device float *output [[buffer(1)]],
            constant uint &count [[buffer(2)]],
            uint gid [[thread_position_in_grid]])
        {
            if (gid >= count) {
                return;
            }
            output[gid] = input[gid] * 2.0;
        }
        """
    }

    public static func metalCombinedSource(
        _ options: MXMetalTemplateOptions
    ) -> String {
        metalHeader(options) + "\n\n"
            + renderBody(options) + "\n\n"
            + computeBody(options) + "\n"
    }
}

// MARK: - Swift 骨架生成

extension MXMetalTemplates {

    /// Swift MetalKit 渲染骨架：MTKView + 管线 + 三角形。
    /// 入口名与绑定索引和 metalRenderSource 严格对齐，
    /// crossCheck 对这对生成物应报零错误（有测试守着）。
    public static func swiftMetalKitSource(
        _ options: MXMetalTemplateOptions
    ) -> String {
        let type = options.typeName
        var lines: [String] = []
        lines.append(comment(options,
            chinese: "由 MiniXcode Metal 模板生成，配套 "
                + "\(type).metal。makeDefaultLibrary 加载构建"
                + "系统编译进 .app 的 default.metallib；"
                + "后端没把 .metal 编进 IPA 时这里会走失败"
                + "分支显示提示，而不是崩溃。最低 iOS 16 "
                + "完全覆盖用到的 MetalKit API。",
            english: "Generated by the MiniXcode Metal template, "
                + "paired with \(type).metal. "
                + "makeDefaultLibrary loads the default.metallib "
                + "the build system compiles into the .app; if "
                + "the backend has not compiled the .metal file "
                + "into the IPA this shows a fallback label "
                + "instead of crashing. iOS 16 covers every "
                + "MetalKit API used here."))
        lines.append("""
        import Metal
        import MetalKit
        import SwiftUI
        import UIKit
        """)

        if options.includeUniformBuffer {
            lines.append("""
            \(comment(options,
                chinese: "与 .metal 里 \(type)Uniforms 逐字段对应"
                    + "（SIMD4<Float> 对 float4）。",
                english: "Mirrors \(type)Uniforms in the .metal "
                    + "file field for field "
                    + "(SIMD4<Float> <-> float4)."))
            struct \(type)Uniforms {
                var color: SIMD4<Float>
            }
            """)
        }

        var storedProperties = [
            "    private let commandQueue: MTLCommandQueue",
            "    private let pipelineState: MTLRenderPipelineState",
            "    private let positionBuffer: MTLBuffer",
        ]
        if options.includeUniformBuffer {
            storedProperties.append(
                "    private let uniformBuffer: MTLBuffer"
            )
        }
        if options.includeTexture {
            storedProperties.append(
                "    private let colorTexture: MTLTexture"
            )
            storedProperties.append(
                "    private let colorSampler: MTLSamplerState"
            )
        }

        var setup: [String] = []
        setup.append("""
                guard let device = mtkView.device,
                      let queue = device.makeCommandQueue(),
                      let library = device.makeDefaultLibrary(),
                      let vertexFunction = library.makeFunction(
                        name: "\(options.vertexFunctionName)"),
                      let fragmentFunction = library.makeFunction(
                        name: "\(options.fragmentFunctionName)")
                else { return nil }
        """)
        setup.append("""
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = vertexFunction
                descriptor.fragmentFunction = fragmentFunction
                descriptor.colorAttachments[0].pixelFormat =
                    mtkView.colorPixelFormat
                guard let pipeline = try? device
                    .makeRenderPipelineState(descriptor: descriptor)
                else { return nil }
        """)
        setup.append("""
                var positions: [SIMD2<Float>] = [
                    SIMD2(-0.8, -0.8),
                    SIMD2(0.8, -0.8),
                    SIMD2(0, 0.8),
                ]
                guard let positionsBuffer = device.makeBuffer(
                    bytes: &positions,
                    length: MemoryLayout<SIMD2<Float>>.stride
                        * positions.count,
                    options: .storageModeShared
                ) else { return nil }
        """)
        if options.includeUniformBuffer {
            setup.append("""
                var uniforms = \(type)Uniforms(
                    color: SIMD4(0.2, 0.6, 1.0, 1.0)
                )
                guard let uniformsBuffer = device.makeBuffer(
                    bytes: &uniforms,
                    length: MemoryLayout<\(type)Uniforms>.stride,
                    options: .storageModeShared
                ) else { return nil }
            """)
        }
        if options.includeTexture {
            setup.append("""
                \(comment(options,
                    chinese: "1x1 白色纹理占位：采样结果为白色，"
                        + "片段颜色等于 uniform 颜色。换成真"
                        + "图片时用 MTKTextureLoader 加载。",
                    english: "1x1 white placeholder texture: "
                        + "sampling yields white, so the fragment "
                        + "color equals the uniform color. Load "
                        + "real images with MTKTextureLoader."))
                let textureDescriptor = MTLTextureDescriptor
                    .texture2DDescriptor(
                        pixelFormat: .rgba8Unorm,
                        width: 1, height: 1, mipmapped: false
                    )
                textureDescriptor.usage = .shaderRead
                guard let texture = device.makeTexture(
                    descriptor: textureDescriptor
                ) else { return nil }
                var whitePixel: [UInt8] = [255, 255, 255, 255]
                texture.replace(
                    region: MTLRegionMake2D(0, 0, 1, 1),
                    mipmapLevel: 0,
                    withBytes: &whitePixel,
                    bytesPerRow: 4
                )
                let samplerDescriptor = MTLSamplerDescriptor()
                samplerDescriptor.minFilter = .linear
                samplerDescriptor.magFilter = .linear
                guard let sampler = device.makeSamplerState(
                    descriptor: samplerDescriptor
                ) else { return nil }
            """)
        }
        var assignments = [
            "        commandQueue = queue",
            "        pipelineState = pipeline",
            "        positionBuffer = positionsBuffer",
        ]
        if options.includeUniformBuffer {
            assignments.append(
                "        uniformBuffer = uniformsBuffer"
            )
        }
        if options.includeTexture {
            assignments.append("        colorTexture = texture")
            assignments.append("        colorSampler = sampler")
        }
        assignments.append("        super.init()")

        var drawBindings = [
            "        encoder.setRenderPipelineState(pipelineState)",
            "        encoder.setVertexBuffer(",
            "            positionBuffer, offset: 0, index: 0)",
        ]
        if options.includeUniformBuffer {
            drawBindings.append(
                "        encoder.setFragmentBuffer("
            )
            drawBindings.append(
                "            uniformBuffer, offset: 0, index: 0)"
            )
        }
        if options.includeTexture {
            drawBindings.append(
                "        encoder.setFragmentTexture("
                    + "colorTexture, index: 0)"
            )
            drawBindings.append(
                "        encoder.setFragmentSamplerState("
                    + "colorSampler, index: 0)"
            )
        }

        let failureText = options.chineseComments
            ? "Metal 不可用：设备不支持或 metallib 未打进 App。"
            : "Metal unavailable: unsupported device or "
                + "metallib not bundled."

        lines.append("""
        final class \(type)Renderer: NSObject, MTKViewDelegate {
        \(storedProperties.joined(separator: "\n"))

            init?(mtkView: MTKView) {
        \(setup.joined(separator: "\n"))
        \(assignments.joined(separator: "\n"))
            }

            func mtkView(
                _ view: MTKView, drawableSizeWillChange size: CGSize
            ) {}

            func draw(in view: MTKView) {
                guard let drawable = view.currentDrawable,
                      let passDescriptor =
                        view.currentRenderPassDescriptor,
                      let commandBuffer =
                        commandQueue.makeCommandBuffer(),
                      let encoder = commandBuffer
                        .makeRenderCommandEncoder(
                            descriptor: passDescriptor)
                else { return }
        \(drawBindings.joined(separator: "\n"))
                encoder.drawPrimitives(
                    type: .triangle, vertexStart: 0, vertexCount: 3
                )
                encoder.endEncoding()
                commandBuffer.present(drawable)
                commandBuffer.commit()
            }
        }

        struct \(type)MetalView: UIViewRepresentable {
            final class Coordinator {
                var renderer: \(type)Renderer?
            }

            func makeCoordinator() -> Coordinator { Coordinator() }

            func makeUIView(context: Context) -> UIView {
                guard let device = MTLCreateSystemDefaultDevice()
                else { return failureLabel() }
                let mtkView = MTKView(frame: .zero, device: device)
                mtkView.clearColor = MTLClearColor(
                    red: 0.08, green: 0.08, blue: 0.1, alpha: 1
                )
                mtkView.colorPixelFormat = .bgra8Unorm
                guard let renderer = \(type)Renderer(
                    mtkView: mtkView
                ) else { return failureLabel() }
                context.coordinator.renderer = renderer
                mtkView.delegate = renderer
                return mtkView
            }

            func updateUIView(
                _ uiView: UIView, context: Context
            ) {}

            private func failureLabel() -> UILabel {
                let label = UILabel()
                label.text = "\(failureText)"
                label.textAlignment = .center
                label.numberOfLines = 0
                return label
            }
        }
        """)
        return lines.joined(separator: "\n\n") + "\n"
    }

    /// Swift compute 派发骨架：与 metalComputeSource 的
    /// kernel 名和 [[buffer(0/1/2)]] 对齐。
    public static func swiftComputeSource(
        _ options: MXMetalTemplateOptions
    ) -> String {
        let type = options.typeName
        return """
        \(comment(options,
            chinese: "由 MiniXcode Metal 模板生成，配套 "
                + "\(type)Compute.metal（或合一文件）里的 "
                + "\(options.kernelFunctionName)。"
                + "metallib 未打进 .app 时返回 nil。",
            english: "Generated by the MiniXcode Metal template, "
                + "paired with \(options.kernelFunctionName) in "
                + "\(type)Compute.metal (or the combined file). "
                + "Returns nil when the metallib is not bundled."))
        import Metal

        enum \(type)Compute {
            /// 把 input 逐元素翻倍；任何一步失败返回 nil。
            static func run(
                device: MTLDevice, input: [Float]
            ) -> [Float]? {
                guard !input.isEmpty,
                      let queue = device.makeCommandQueue(),
                      let library = device.makeDefaultLibrary(),
                      let function = library.makeFunction(
                        name: "\(options.kernelFunctionName)"),
                      let pipeline = try? device
                        .makeComputePipelineState(function: function)
                else { return nil }

                let byteCount = MemoryLayout<Float>.stride
                    * input.count
                var inputValues = input
                var count = UInt32(input.count)
                guard let inputBuffer = device.makeBuffer(
                        bytes: &inputValues, length: byteCount,
                        options: .storageModeShared),
                      let outputBuffer = device.makeBuffer(
                        length: byteCount,
                        options: .storageModeShared),
                      let countBuffer = device.makeBuffer(
                        bytes: &count,
                        length: MemoryLayout<UInt32>.stride,
                        options: .storageModeShared),
                      let commandBuffer = queue.makeCommandBuffer(),
                      let encoder = commandBuffer
                        .makeComputeCommandEncoder()
                else { return nil }

                encoder.setComputePipelineState(pipeline)
                encoder.setBuffer(inputBuffer, offset: 0, index: 0)
                encoder.setBuffer(outputBuffer, offset: 0, index: 1)
                encoder.setBuffer(countBuffer, offset: 0, index: 2)
                let threadsPerGroup = min(
                    pipeline.maxTotalThreadsPerThreadgroup,
                    input.count
                )
                let groupCount = (input.count + threadsPerGroup - 1)
                    / threadsPerGroup
                encoder.dispatchThreadgroups(
                    MTLSize(width: groupCount, height: 1, depth: 1),
                    threadsPerThreadgroup: MTLSize(
                        width: threadsPerGroup, height: 1, depth: 1
                    )
                )
                encoder.endEncoding()
                commandBuffer.commit()
                commandBuffer.waitUntilCompleted()

                let pointer = outputBuffer.contents().bindMemory(
                    to: Float.self, capacity: input.count
                )
                return Array(UnsafeBufferPointer(
                    start: pointer, count: input.count
                ))
            }
        }
        """ + "\n"
    }
}

// MARK: - 诚实说明与 iOS 16 笔记

public struct MXMetalNote: Equatable, Sendable, Identifiable {
    public var id: String
    public var titleChinese: String
    public var titleEnglish: String
    public var bodyChinese: String
    public var bodyEnglish: String

    public init(
        id: String, titleChinese: String, titleEnglish: String,
        bodyChinese: String, bodyEnglish: String
    ) {
        self.id = id
        self.titleChinese = titleChinese
        self.titleEnglish = titleEnglish
        self.bodyChinese = bodyChinese
        self.bodyEnglish = bodyEnglish
    }

    public func title(chinese: Bool) -> String {
        chinese ? titleChinese : titleEnglish
    }

    public func body(chinese: Bool) -> String {
        chinese ? bodyChinese : bodyEnglish
    }
}

public enum MXMetalShaderHonesty {

    /// 界面顶部明说的边界：模板 + 静态检查 ≠ 编译运行。
    public static func banner(chinese: Bool) -> String {
        if chinese {
            return "这里只有源码模板与静态检查：本地后端未接 "
                + "Metal 编译器前，不编译 .metallib、不运行 "
                + "shader。检查通过只说明入口名与绑定索引"
                + "自洽，不保证 MSL 类型与地址空间无误；"
                + "真编译要等后端把 .metal 编进 .app。"
        }
        return "Source templates and static checks only: until "
            + "the local backend wires up the Metal compiler, "
            + "nothing here compiles a .metallib or runs a "
            + "shader. Passing checks means entry names and "
            + "binding indices are self-consistent, not that "
            + "MSL types and address spaces are correct; real "
            + "compilation waits for the backend to build the "
            + ".metal file into the .app."
    }

    public static let notes: [MXMetalNote] = [
        MXMetalNote(
            id: "ios16",
            titleChinese: "iOS 16 覆盖范围",
            titleEnglish: "iOS 16 coverage",
            bodyChinese: "Metal 自 iOS 8、MetalKit/MTKView 自 "
                + "iOS 9 起可用，本项目最低 iOS 16 完全覆盖"
                + "模板用到的 API，不需要为 Metal 抬部署目标。"
                + "模拟器与真机的 GPU 能力仍有差别，模板只用"
                + "最基础的渲染/计算管线。",
            bodyEnglish: "Metal ships since iOS 8 and "
                + "MetalKit/MTKView since iOS 9, so the iOS 16 "
                + "deployment target covers every API the "
                + "templates use; no target bump needed for "
                + "Metal. Simulator and device GPUs still "
                + "differ, so templates stick to basic render "
                + "and compute pipelines."
        ),
        MXMetalNote(
            id: "metallib",
            titleChinese: ".metal 怎么变成能跑的库",
            titleEnglish: "How .metal becomes a runnable library",
            bodyChinese: "Xcode 构建时用 metal 编译器把 target "
                + "里的 .metal 编成 default.metallib 打进 "
                + ".app，Swift 侧 makeDefaultLibrary() 加载、"
                + "makeFunction(name:) 按入口名取函数。本地"
                + "后端没接这条链之前，模板生成的 Swift 会走"
                + "失败分支（library 为 nil），不会假装能跑。",
            bodyEnglish: "At build time Xcode compiles the "
                + "target's .metal files into default.metallib "
                + "inside the .app; Swift loads it with "
                + "makeDefaultLibrary() and fetches entries by "
                + "name with makeFunction(name:). Until the "
                + "local backend wires that chain up, generated "
                + "Swift takes its failure branch (library is "
                + "nil) instead of pretending to run."
        ),
        MXMetalNote(
            id: "binding-indices",
            titleChinese: "绑定索引两边必须一致",
            titleEnglish: "Binding indices must match both sides",
            bodyChinese: "[[buffer(n)]] / [[texture(n)]] / "
                + "[[sampler(n)]] 的 n 是参数索引：Swift 侧 "
                + "setVertexBuffer / setFragmentTexture / "
                + "setBuffer 的 index 必须与对应阶段函数的 n "
                + "相同，资源才送得到参数手里。各阶段参数表"
                + "独立，顶点 buffer(0) 与片段 buffer(0) "
                + "互不冲突；同一函数内同类索引重复才是错误。",
            bodyEnglish: "The n in [[buffer(n)]] / "
                + "[[texture(n)]] / [[sampler(n)]] is an "
                + "argument table index: the index in "
                + "setVertexBuffer / setFragmentTexture / "
                + "setBuffer must equal n for that stage or the "
                + "resource never reaches the parameter. "
                + "Stages have separate tables, so vertex "
                + "buffer(0) and fragment buffer(0) do not "
                + "conflict; duplicates within one function "
                + "and kind are the error."
        ),
        MXMetalNote(
            id: "argument-limits",
            titleChinese: "参数表上限",
            titleEnglish: "Argument table limits",
            bodyChinese: "每阶段最多 31 个 buffer（索引 "
                + "0...30）、128 个 texture（0...127）、"
                + "16 个 sampler（0...15）。检查器只拦超过"
                + "参数表本身的索引；个别旧 GPU 的实际上限"
                + "更低，要以目标设备为准。",
            bodyEnglish: "Per stage: at most 31 buffers "
                + "(indices 0...30), 128 textures (0...127) "
                + "and 16 samplers (0...15). The checker only "
                + "rejects indices beyond the table itself; "
                + "some older GPUs allow fewer, so check "
                + "against the target device."
        ),
        MXMetalNote(
            id: "static-check-scope",
            titleChinese: "静态检查的边界",
            titleEnglish: "Scope of the static check",
            bodyChinese: "检查器是词法级扫描：剥掉注释与字符串"
                + "后识别入口关键字与 [[...]] 属性。它能抓"
                + "重名、缺入口、索引重复/越界、与 Swift 侧"
                + "对不上；抓不了 MSL 类型错误、地址空间误用、"
                + "结构体布局不一致——那些要等真编译器。",
            bodyEnglish: "The checker is a lexical scan: it "
                + "strips comments and strings, then recognizes "
                + "entry keywords and [[...]] attributes. It "
                + "catches duplicate names, missing entries, "
                + "duplicate/out-of-range indices and Swift "
                + "mismatches; it cannot catch MSL type errors, "
                + "address-space misuse or struct layout "
                + "mismatches — those need the real compiler."
        ),
    ]
}
