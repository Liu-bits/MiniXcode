import Combine
// mach_task_basic_info / task_info / getrusage 等 C 符号来自 Darwin，
// 显式 import，不依赖 Foundation 的传递导入（新 SDK 收紧时不会突然断）。
import Darwin
import Foundation

// MARK: - 模型

/// 一次原始读数（采样器产出）。拿不到的指标为 nil，
/// 界面如实显示「不可用」，不拿 0 冒充。
public struct PerformanceReading: Equatable, Sendable {
    /// 进程常驻内存（mach task_info resident_size）。
    public var residentMemoryBytes: Int64?
    /// 进程累计 CPU 时间（getrusage 用户+系统），CPU% 由相邻读数差算。
    public var cpuTimeSeconds: Double?
    /// ProcessInfo 热状态原始值名：nominal/fair/serious/critical。
    public var thermalState: String
    public var isLowPowerMode: Bool
    /// 设备可用空间（重要用途口径）。
    public var freeDiskBytes: Int64?

    public init(
        residentMemoryBytes: Int64?,
        cpuTimeSeconds: Double?,
        thermalState: String,
        isLowPowerMode: Bool,
        freeDiskBytes: Int64?
    ) {
        self.residentMemoryBytes = residentMemoryBytes
        self.cpuTimeSeconds = cpuTimeSeconds
        self.thermalState = thermalState
        self.isLowPowerMode = isLowPowerMode
        self.freeDiskBytes = freeDiskBytes
    }
}

/// 落进会话的一个采样点（CPU% 已由相邻读数算好）。
public struct PerformanceSample: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    public var residentMemoryBytes: Int64?
    /// 0...核数×100 的百分比；首个采样点无前值，为 nil。
    public var cpuPercent: Double?
    public var thermalState: String
    public var isLowPowerMode: Bool
    public var freeDiskBytes: Int64?

    public init(
        id: UUID = UUID(),
        date: Date,
        residentMemoryBytes: Int64?,
        cpuPercent: Double?,
        thermalState: String,
        isLowPowerMode: Bool,
        freeDiskBytes: Int64?
    ) {
        self.id = id
        self.date = date
        self.residentMemoryBytes = residentMemoryBytes
        self.cpuPercent = cpuPercent
        self.thermalState = thermalState
        self.isLowPowerMode = isLowPowerMode
        self.freeDiskBytes = freeDiskBytes
    }
}

/// 一段性能记录会话。采样对象是 MiniXcode 自身进程——
/// 目标 App 的性能要等真机调试后端接入，这里不冒充。
public struct PerformanceSession: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var label: String
    public var startedAt: Date
    public var endedAt: Date?
    public var samples: [PerformanceSample]

    public init(
        id: UUID = UUID(),
        label: String,
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        samples: [PerformanceSample] = []
    ) {
        self.id = id
        self.label = label
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.samples = samples
    }

    public var durationSeconds: Double {
        let end = endedAt ?? samples.last?.date ?? startedAt
        return max(0, end.timeIntervalSince(startedAt))
    }

    public var peakMemoryBytes: Int64? {
        samples.compactMap(\.residentMemoryBytes).max()
    }

    public var averageMemoryBytes: Int64? {
        let values = samples.compactMap(\.residentMemoryBytes)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Int64(values.count)
    }

    public var peakCPUPercent: Double? {
        samples.compactMap(\.cpuPercent).max()
    }

    public var averageCPUPercent: Double? {
        let values = samples.compactMap(\.cpuPercent)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    /// 出现过的最高热状态（nominal < fair < serious < critical）。
    public var worstThermalState: String? {
        let rank = ["nominal": 0, "fair": 1, "serious": 2, "critical": 3]
        return samples.map(\.thermalState)
            .max { (rank[$0] ?? -1) < (rank[$1] ?? -1) }
    }
}

// MARK: - 采样器（真读数）

/// 读 MiniXcode 自身进程的内存/CPU 与设备状态。
/// 全部走系统公开 API：mach task_info、getrusage、ProcessInfo、
/// 卷可用空间。任何一项失败返回 nil，不编造。
public enum PerformanceSampler {

    public static func read() -> PerformanceReading {
        PerformanceReading(
            residentMemoryBytes: residentMemoryBytes(),
            cpuTimeSeconds: cpuTimeSeconds(),
            thermalState: thermalStateName(ProcessInfo.processInfo.thermalState),
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            freeDiskBytes: freeDiskBytes()
        )
    }

    public static func residentMemoryBytes() -> Int64? {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<mach_task_basic_info>.size
                / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(
                to: integer_t.self, capacity: Int(count)
            ) { rebound in
                task_info(
                    mach_task_self_,
                    task_flavor_t(MACH_TASK_BASIC_INFO),
                    rebound,
                    &count
                )
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return Int64(info.resident_size)
    }

    public static func cpuTimeSeconds() -> Double? {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
        func seconds(_ value: timeval) -> Double {
            Double(value.tv_sec) + Double(value.tv_usec) / 1_000_000
        }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    public static func thermalStateName(
        _ state: ProcessInfo.ThermalState
    ) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    public static func freeDiskBytes() -> Int64? {
        let home = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory())
        let values = try? home.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]
        )
        return values?.volumeAvailableCapacityForImportantUsage
    }
}

// MARK: - 监控器

/// 性能页单一数据源：当前读数、正在记录的会话、历史会话。
/// 记录时每秒采样一次（Timer 在主 RunLoop），停止后整段落盘，
/// 历史最多留 20 段、每段最多 3600 个采样点（约 1 小时），
/// 超出如实截断旧采样而不是无限涨。
public final class PerformanceMonitor: ObservableObject {
    public static let maxHistorySessions = 20
    public static let maxSamplesPerSession = 3600

    @Published public private(set) var latestSample: PerformanceSample?
    @Published public private(set) var currentSession: PerformanceSession?
    /// 历史会话，新的在前。
    @Published public private(set) var sessions: [PerformanceSession] = []

    public var isRecording: Bool { currentSession != nil }

    public let rootURL: URL
    private let readingProvider: () -> PerformanceReading
    private var timer: Timer?
    private var lastReading: (date: Date, cpuTimeSeconds: Double)?

    public init(
        rootURL: URL = PerformanceMonitor.defaultRootURL(),
        readingProvider: @escaping () -> PerformanceReading = {
            PerformanceSampler.read()
        }
    ) {
        self.rootURL = rootURL
        self.readingProvider = readingProvider
        restoreSessions()
        refreshLatest()
    }

    public static func defaultRootURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MiniXcode", isDirectory: true)
            .appendingPathComponent("Performance", isDirectory: true)
    }

    // MARK: 当前读数

    /// 刷新一次当前读数（不记录）。CPU% 需要与上次读数做差，
    /// 第一次调用只有内存/热状态等瞬时值。
    @discardableResult
    public func refreshLatest(now: Date = Date()) -> PerformanceSample {
        let sample = makeSample(reading: readingProvider(), at: now)
        latestSample = sample
        return sample
    }

    // MARK: 记录会话

    public func startRecording(label: String, now: Date = Date()) {
        guard currentSession == nil else { return }
        lastReading = nil
        currentSession = PerformanceSession(
            label: label.isEmpty ? "性能记录" : label,
            startedAt: now
        )
        appendSample(reading: readingProvider(), at: now)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) {
            [weak self] _ in
            self?.appendSample(
                reading: self?.readingProvider() ?? PerformanceSampler.read(),
                at: Date()
            )
        }
    }

    @discardableResult
    public func stopRecording(now: Date = Date()) -> PerformanceSession? {
        guard var session = currentSession else { return nil }
        timer?.invalidate()
        timer = nil
        session.endedAt = now
        currentSession = nil
        sessions.insert(session, at: 0)
        if sessions.count > Self.maxHistorySessions {
            sessions = Array(sessions.prefix(Self.maxHistorySessions))
        }
        persistSessions()
        return session
    }

    /// 采样入口（定时器与测试共用）：算 CPU%、追加、截断、更新当前读数。
    public func appendSample(reading: PerformanceReading, at date: Date) {
        let sample = makeSample(reading: reading, at: date)
        latestSample = sample
        guard var session = currentSession else { return }
        session.samples.append(sample)
        if session.samples.count > Self.maxSamplesPerSession {
            session.samples = Array(
                session.samples.suffix(Self.maxSamplesPerSession)
            )
        }
        currentSession = session
    }

    private func makeSample(
        reading: PerformanceReading, at date: Date
    ) -> PerformanceSample {
        var cpuPercent: Double?
        if let cpuTime = reading.cpuTimeSeconds {
            if let last = lastReading {
                let wallDelta = date.timeIntervalSince(last.date)
                let cpuDelta = cpuTime - last.cpuTimeSeconds
                if wallDelta > 0, cpuDelta >= 0 {
                    cpuPercent = cpuDelta / wallDelta * 100
                }
            }
            lastReading = (date, cpuTime)
        }
        return PerformanceSample(
            date: date,
            residentMemoryBytes: reading.residentMemoryBytes,
            cpuPercent: cpuPercent,
            thermalState: reading.thermalState,
            isLowPowerMode: reading.isLowPowerMode,
            freeDiskBytes: reading.freeDiskBytes
        )
    }

    // MARK: 历史管理

    public func deleteSession(id: UUID) {
        sessions.removeAll { $0.id == id }
        persistSessions()
    }

    public func clearHistory() {
        sessions = []
        persistSessions()
    }

    /// 一段会话的纯文本报告（复制/分享用），数字全部来自采样。
    public static func plainTextReport(for session: PerformanceSession) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        func bytes(_ value: Int64?) -> String {
            value.map {
                ByteCountFormatter.string(fromByteCount: $0, countStyle: .memory)
            } ?? "不可用"
        }
        func percent(_ value: Double?) -> String {
            value.map { String(format: "%.1f%%", $0) } ?? "不可用"
        }
        var lines = [
            "MiniXcode 性能记录：\(session.label)",
            "开始：\(formatter.string(from: session.startedAt))",
            "时长：\(String(format: "%.0f", session.durationSeconds)) 秒"
                + " · \(session.samples.count) 个采样点",
            "内存峰值：\(bytes(session.peakMemoryBytes))"
                + " · 平均：\(bytes(session.averageMemoryBytes))",
            "CPU 峰值：\(percent(session.peakCPUPercent))"
                + " · 平均：\(percent(session.averageCPUPercent))",
            "最高热状态：\(session.worstThermalState ?? "不可用")",
            "说明：采样对象为 MiniXcode 自身进程。",
        ]
        if let endedAt = session.endedAt {
            lines.insert("结束：\(formatter.string(from: endedAt))", at: 2)
        }
        return lines.joined(separator: "\n")
    }

    // MARK: 持久化

    private var sessionsURL: URL {
        rootURL.appendingPathComponent("sessions.json")
    }

    private func persistSessions() {
        do {
            try FileManager.default.createDirectory(
                at: rootURL, withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(sessions).write(to: sessionsURL)
        } catch {
            // 保存失败不丢内存里的历史；下次停止记录会重试。
        }
    }

    private func restoreSessions() {
        guard let data = try? Data(contentsOf: sessionsURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        sessions = (try? decoder.decode([PerformanceSession].self, from: data)) ?? []
    }
}
