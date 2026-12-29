import Combine
import Foundation

// MARK: - Source location

/// A position in a source file. Lines are 1-based, matching editors.
public struct SourceLocation: Codable, Equatable, Hashable {
    public var filePath: String
    public var line: Int
    public var column: Int

    public init(filePath: String, line: Int, column: Int = 1) {
        self.filePath = filePath
        self.line = max(1, line)
        self.column = max(1, column)
    }
}

// MARK: - Breakpoints

public struct Breakpoint: Identifiable, Codable, Equatable, Hashable {
    public var id: UUID
    public var filePath: String
    /// 1-based line number.
    public var line: Int
    public var isEnabled: Bool
    /// Optional condition text. Stored for the future real backend; the
    /// local state machine does not evaluate arbitrary expressions.
    public var condition: String?
    /// Number of times execution reached this breakpoint.
    public var hitCount: Int
    /// Skip pausing for the first `ignoreCount` hits.
    public var ignoreCount: Int
    public var logMessage: String?

    public init(
        id: UUID = UUID(),
        filePath: String,
        line: Int,
        isEnabled: Bool = true,
        condition: String? = nil,
        hitCount: Int = 0,
        ignoreCount: Int = 0,
        logMessage: String? = nil
    ) {
        self.id = id
        self.filePath = filePath
        self.line = max(1, line)
        self.isEnabled = isEnabled
        self.condition = condition
        self.hitCount = max(0, hitCount)
        self.ignoreCount = max(0, ignoreCount)
        self.logMessage = logMessage
    }

    public var location: SourceLocation {
        SourceLocation(filePath: filePath, line: line)
    }

    /// Whether the most recent hit should pause execution.
    public var shouldPauseOnLastHit: Bool {
        isEnabled && hitCount > ignoreCount
    }
}

// MARK: - Variable / stack snapshots

/// One variable as shown in the variables view. Children model the
/// expandable rows (struct fields, array elements, ...).
public struct VariableSnapshot: Identifiable, Codable, Equatable, Hashable {
    public var id: UUID
    public var name: String
    public var typeName: String
    public var valueDescription: String
    public var children: [VariableSnapshot]

    public init(
        id: UUID = UUID(),
        name: String,
        typeName: String,
        valueDescription: String,
        children: [VariableSnapshot] = []
    ) {
        self.id = id
        self.name = name
        self.typeName = typeName
        self.valueDescription = valueDescription
        self.children = children
    }

    public var isExpandable: Bool { !children.isEmpty }

    public func find(named name: String) -> VariableSnapshot? {
        if self.name == name { return self }
        for child in children {
            if let found = child.find(named: name) { return found }
        }
        return nil
    }
}

/// A variable row after flattening the tree for display.
public struct VariableRow: Identifiable, Equatable {
    public var id: UUID { variable.id }
    public var variable: VariableSnapshot
    public var depth: Int
    public var isExpanded: Bool
}

public struct StackFrameSnapshot: Identifiable, Codable, Equatable, Hashable {
    public var id: UUID
    public var functionName: String
    public var location: SourceLocation?

    public init(id: UUID = UUID(), functionName: String, location: SourceLocation? = nil) {
        self.id = id
        self.functionName = functionName
        self.location = location
    }
}

public struct WatchExpression: Identifiable, Codable, Equatable, Hashable {
    public var id: UUID
    public var expression: String

    public init(id: UUID = UUID(), expression: String) {
        self.id = id
        self.expression = expression
    }
}

public struct WatchResult: Identifiable, Equatable {
    public var id: UUID { watch.id }
    public var watch: WatchExpression
    /// `nil` when no variable with that exact name is in the snapshot.
    public var variable: VariableSnapshot?
}

// MARK: - Session state machine

public enum PauseReason: Equatable {
    case user
    case breakpoint(UUID)
    case step
    case exception(String)
}

public enum StepKind: String, Equatable, CaseIterable {
    case over
    case into
    case out
}

public enum DebugSessionState: Equatable {
    case idle
    case launching
    case running
    case paused(PauseReason)
    case stepping(StepKind)
    case finished(exitCode: Int?)
    case failed(message: String)

    public var isPaused: Bool {
        if case .paused = self { return true }
        return false
    }

    public var isActive: Bool {
        switch self {
        case .launching, .running, .paused, .stepping: return true
        case .idle, .finished, .failed: return false
        }
    }

    public var canStart: Bool {
        switch self {
        case .idle, .finished, .failed: return true
        case .launching, .running, .paused, .stepping: return false
        }
    }

    public var canStep: Bool { isPaused }

    public var canContinue: Bool { isPaused }

    public var displayText: String {
        switch self {
        case .idle: return "未启动"
        case .launching: return "正在启动"
        case .running: return "运行中"
        case .paused(.user): return "已暂停"
        case .paused(.breakpoint): return "停在断点"
        case .paused(.step): return "单步后暂停"
        case .paused(.exception(let message)): return "异常暂停：\(message)"
        case .stepping(.over): return "单步跳过"
        case .stepping(.into): return "单步进入"
        case .stepping(.out): return "单步跳出"
        case .finished(let exitCode):
            if let exitCode { return "已结束（退出码 \(exitCode)）" }
            return "已结束"
        case .failed(let message): return "调试失败：\(message)"
        }
    }
}

public struct DebugEvent: Identifiable, Equatable {
    public var id: UUID
    public var date: Date
    public var message: String

    public init(id: UUID = UUID(), date: Date = Date(), message: String) {
        self.id = id
        self.date = date
        self.message = message
    }
}

// MARK: - Engine

/// Breakpoint store + stepping state machine + variable snapshots.
///
/// Honest scope: no LLDB / device debug backend is attached yet
/// (`isRealBackendAttached == false`). This layer owns the models and the
/// legal state transitions the UI drives, and stepping advances the local
/// source location deterministically. It does not control a running app;
/// when a real backend lands it feeds snapshots in through
/// `setSnapshot(variables:callStack:location:)` and `registerHit(at:)`.
public final class DebuggerEngine: ObservableObject {
    @Published public private(set) var state: DebugSessionState = .idle
    @Published public private(set) var breakpoints: [Breakpoint]
    @Published public private(set) var currentLocation: SourceLocation?
    @Published public private(set) var variables: [VariableSnapshot] = []
    @Published public private(set) var callStack: [StackFrameSnapshot] = []
    @Published public private(set) var watches: [WatchExpression] = []
    @Published public private(set) var consoleLines: [String] = []
    @Published public private(set) var events: [DebugEvent] = []

    public let isRealBackendAttached = false
    public var backendNotice: String {
        "当前版本还不能连接真机上的 App：断点、变量与单步界面可先用，"
            + "调试数据来自本地快照，不会暂停正在运行的 App。"
    }

    public init(breakpoints: [Breakpoint] = []) {
        self.breakpoints = breakpoints
    }

    // MARK: Breakpoint editing

    @discardableResult
    public func addBreakpoint(filePath: String, line: Int) -> Breakpoint {
        if let existing = breakpoint(filePath: filePath, line: line) {
            return existing
        }
        let breakpoint = Breakpoint(filePath: filePath, line: line)
        breakpoints.append(breakpoint)
        sortBreakpoints()
        return breakpoint
    }

    /// Adds a breakpoint, or removes the existing one at that line.
    /// Returns the new breakpoint, or `nil` when one was removed.
    @discardableResult
    public func toggleBreakpoint(filePath: String, line: Int) -> Breakpoint? {
        if let existing = breakpoint(filePath: filePath, line: line) {
            removeBreakpoint(id: existing.id)
            return nil
        }
        return addBreakpoint(filePath: filePath, line: line)
    }

    public func removeBreakpoint(id: UUID) {
        breakpoints.removeAll { $0.id == id }
    }

    public func setBreakpointEnabled(id: UUID, isEnabled: Bool) {
        guard let index = breakpoints.firstIndex(where: { $0.id == id }) else { return }
        breakpoints[index].isEnabled = isEnabled
    }

    public func breakpoint(filePath: String, line: Int) -> Breakpoint? {
        breakpoints.first { $0.filePath == filePath && $0.line == max(1, line) }
    }

    public func breakpoints(inFile filePath: String) -> [Breakpoint] {
        breakpoints.filter { $0.filePath == filePath }
    }

    private func sortBreakpoints() {
        breakpoints.sort {
            ($0.filePath, $0.line) < ($1.filePath, $1.line)
        }
    }

    // MARK: Session control

    @discardableResult
    public func start(at location: SourceLocation? = nil) -> Bool {
        guard state.canStart else { return false }
        state = .running
        currentLocation = location
        log("调试会话启动")
        return true
    }

    @discardableResult
    public func pause() -> Bool {
        switch state {
        case .running, .stepping:
            state = .paused(.user)
            log("已暂停")
            return true
        default:
            return false
        }
    }

    @discardableResult
    public func resume() -> Bool {
        guard state.canContinue else { return false }
        state = .running
        log("继续运行")
        return true
    }

    @discardableResult
    public func stepOver() -> Bool { step(.over) }

    @discardableResult
    public func stepInto() -> Bool { step(.into) }

    @discardableResult
    public func stepOut() -> Bool { step(.out) }

    /// One deterministic step of the local state machine: paused ->
    /// stepping -> paused at the next location (or on a breakpoint there).
    @discardableResult
    public func step(_ kind: StepKind) -> Bool {
        guard state.canStep else { return false }
        state = .stepping(kind)

        switch kind {
        case .over, .into:
            if let location = currentLocation {
                currentLocation = SourceLocation(
                    filePath: location.filePath,
                    line: location.line + 1,
                    column: 1
                )
            }
        case .out:
            if callStack.count > 1 {
                callStack.removeFirst()
                if let callerLocation = callStack.first?.location {
                    currentLocation = callerLocation
                }
            } else if let location = currentLocation {
                currentLocation = SourceLocation(
                    filePath: location.filePath,
                    line: location.line + 1,
                    column: 1
                )
            }
        }

        if let location = currentLocation,
           let hit = recordHit(at: location), hit.shouldPauseOnLastHit {
            state = .paused(.breakpoint(hit.id))
            log("停在断点 \(location.filePath):\(location.line)")
        } else {
            state = .paused(.step)
            log("单步完成")
        }
        return true
    }

    /// Called when execution reaches a location. Increments the hit count
    /// and, while running, pauses if the breakpoint asks for it.
    /// Returns `true` when execution should pause here.
    @discardableResult
    public func registerHit(at location: SourceLocation) -> Bool {
        guard let hit = recordHit(at: location), hit.shouldPauseOnLastHit else {
            return false
        }
        currentLocation = location
        if state == .running {
            state = .paused(.breakpoint(hit.id))
            log("停在断点 \(location.filePath):\(location.line)")
        }
        return true
    }

    private func recordHit(at location: SourceLocation) -> Breakpoint? {
        guard let index = breakpoints.firstIndex(where: {
            $0.filePath == location.filePath && $0.line == location.line && $0.isEnabled
        }) else { return nil }
        breakpoints[index].hitCount += 1
        if let logMessage = breakpoints[index].logMessage, !logMessage.isEmpty {
            appendConsole(logMessage)
        }
        return breakpoints[index]
    }

    @discardableResult
    public func stop() -> Bool {
        guard state.isActive else { return false }
        state = .finished(exitCode: nil)
        log("调试会话停止")
        return true
    }

    public func finish(exitCode: Int?) {
        state = .finished(exitCode: exitCode)
        log("调试会话结束")
    }

    public func fail(message: String) {
        state = .failed(message: message)
        log("调试失败：\(message)")
    }

    public func reset() {
        state = .idle
        currentLocation = nil
        variables = []
        callStack = []
        log("调试会话重置")
    }

    // MARK: Snapshots & variables

    public func setSnapshot(
        variables: [VariableSnapshot],
        callStack: [StackFrameSnapshot],
        location: SourceLocation? = nil
    ) {
        self.variables = variables
        self.callStack = callStack
        if let location { currentLocation = location }
    }

    public func variable(named name: String) -> VariableSnapshot? {
        for variable in variables {
            if let found = variable.find(named: name) { return found }
        }
        return nil
    }

    /// Depth-first rows for the variables view; children appear only when
    /// their parent id is in `expandedIDs`.
    public func flattenedVariables(expandedIDs: Set<UUID>) -> [VariableRow] {
        var rows: [VariableRow] = []
        func walk(_ variable: VariableSnapshot, depth: Int) {
            let expanded = expandedIDs.contains(variable.id)
            rows.append(VariableRow(variable: variable, depth: depth, isExpanded: expanded))
            if expanded {
                for child in variable.children { walk(child, depth: depth + 1) }
            }
        }
        for variable in variables { walk(variable, depth: 0) }
        return rows
    }

    // MARK: Watches & console

    @discardableResult
    public func addWatch(expression: String) -> WatchExpression? {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let existing = watches.first(where: { $0.expression == trimmed }) {
            return existing
        }
        let watch = WatchExpression(expression: trimmed)
        watches.append(watch)
        return watch
    }

    public func removeWatch(id: UUID) {
        watches.removeAll { $0.id == id }
    }

    /// Exact-name lookup against the current snapshot. Arbitrary expression
    /// evaluation needs the real backend and is intentionally not faked.
    public func evaluateWatches() -> [WatchResult] {
        watches.map { WatchResult(watch: $0, variable: variable(named: $0.expression)) }
    }

    public func appendConsole(_ line: String) {
        consoleLines.append(line)
    }

    public func clearConsole() {
        consoleLines.removeAll()
    }

    private func log(_ message: String) {
        events.append(DebugEvent(message: message))
    }
}
