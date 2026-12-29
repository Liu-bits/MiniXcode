import XCTest
@testable import MiniXcode

/// 能耗检查器提示测试：高频定时器/从不失效、忙等/轮询、
/// DisplayLink/高帧率/常亮/亮度、定位精度/过滤/后台/不停止、
/// 运动高频/不停止、采集/蓝牙/后台持有/无限动画、plist
/// 后台模式、低电量适配、注释字符串不误报、形态清单计数，
/// 以及命令面板与帮助登记。全部走 MXEnergyInspector 纯逻辑。
final class EnergyInspectorTests: XCTestCase {

    private func analyze(
        _ source: String, path: String = "A.swift"
    ) -> MXEnergyInspectorReport {
        MXEnergyInspector.analyze(files: [
            ProjectFileSnapshot(path: path, content: source)
        ])
    }

    private func findings(
        _ report: MXEnergyInspectorReport, _ kind: MXEnergyFindingKind
    ) -> [MXEnergyFinding] {
        report.findings.filter { $0.kind == kind }
    }

    // MARK: - 定时器

    func testFrequentTimerThresholds() {
        let report = analyze("""
        func start() {
            _ = Timer.scheduledTimer(withTimeInterval: 0.5,
                                     repeats: true) { _ in }
            _ = Timer.publish(every: 0.05, on: .main, in: .common)
            _ = Timer.scheduledTimer(withTimeInterval: 2,
                                     repeats: true) { _ in }
            _ = Timer.scheduledTimer(withTimeInterval: 0.1,
                                     repeats: false) { _ in }
        }
        """)
        let frequent = findings(report, .frequentTimer)
        XCTAssertEqual(frequent.count, 2)
        XCTAssertTrue(frequent.contains { $0.severity == .warning })
        XCTAssertTrue(frequent.contains { $0.severity == .info })
        XCTAssertTrue(frequent.allSatisfy { $0.confidence == .likely })
        // 两个重复定时器全项目从不 invalidate。
        XCTAssertEqual(
            findings(report, .timerNeverInvalidated).count, 2
        )
        XCTAssertEqual(report.siteCount(.timer), 4)
    }

    func testTimerInvalidatedAndDispatchSource() {
        let invalidated = analyze("""
        class Ticker {
            var timer: Timer?
            func start() {
                timer = Timer(timeInterval: 1, repeats: true) { _ in }
                timer?.invalidate()
            }
        }
        """)
        XCTAssertTrue(
            findings(invalidated, .timerNeverInvalidated).isEmpty
        )
        XCTAssertTrue(findings(invalidated, .frequentTimer).isEmpty)

        let dispatch = analyze("""
        func start() {
            let timer = DispatchSource.makeTimerSource()
            timer.schedule(deadline: .now(),
                           repeating: .milliseconds(100))
            timer.resume()
        }
        """)
        XCTAssertEqual(findings(dispatch, .frequentTimer).count, 1)
        XCTAssertEqual(
            findings(dispatch, .frequentTimer).first?.severity, .info
        )
        XCTAssertEqual(reportSiteCount(dispatch, .timer), 2)
    }

    private func reportSiteCount(
        _ report: MXEnergyInspectorReport, _ kind: MXEnergySiteKind
    ) -> Int {
        report.siteCount(kind)
    }

    func testFractionIntervalsParsed() {
        let report = analyze("""
        let publisher = Timer.publish(every: 1.0 / 60.0,
                                      on: .main, in: .common)
        func configure(_ motion: CMMotionManager) {
            motion.deviceMotionUpdateInterval = 1.0 / 120.0
        }
        """)
        let frequent = findings(report, .frequentTimer)
        XCTAssertEqual(frequent.count, 1)
        XCTAssertEqual(frequent.first?.severity, .warning)
        XCTAssertTrue(
            frequent.first?.subject.contains("0.0167s") ?? false
        )
        XCTAssertEqual(
            findings(report, .motionHighFrequency).count, 1
        )
    }

    // MARK: - 忙等 / 轮询

    func testBusyWaitAndPollingLoop() {
        let report = analyze("""
        func spin() {
            while true {}
            repeat { } while true
        }
        func poll() async {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                refresh()
            }
            while true {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                tick()
            }
        }
        func count() {
            var value = 0
            while value < 10 { value += 1 }
            print(value)
        }
        """)
        let busy = findings(report, .busyWaitLoop)
        XCTAssertEqual(busy.count, 2)
        XCTAssertTrue(busy.allSatisfy { $0.severity == .warning })
        // 2 秒轮询报提示；30 秒长睡不报。
        let polling = findings(report, .frequentPolling)
        XCTAssertEqual(polling.count, 1)
        XCTAssertEqual(polling.first?.severity, .info)
        XCTAssertEqual(report.siteCount(.timer), 2)
    }

    // MARK: - 显示刷新

    func testDisplayLinkFrameRateIdleTimerBrightness() {
        let report = analyze("""
        class Renderer {
            let link = CADisplayLink(target: self,
                                     selector: #selector(tick))
            @objc func tick() {}
            func configure(_ view: MTKView) {
                _ = MTKView()
                view.preferredFramesPerSecond = 120
                view.preferredFramesPerSecond = 60
                UIApplication.shared.isIdleTimerDisabled = true
                UIScreen.main.brightness = 1.0
            }
        }
        """)
        XCTAssertEqual(
            findings(report, .displayLinkNeverPaused).count, 1
        )
        XCTAssertEqual(findings(report, .highFrameRate).count, 1)
        let idle = findings(report, .idleTimerDisabled)
        XCTAssertEqual(idle.count, 1)
        XCTAssertEqual(idle.first?.severity, .warning)
        XCTAssertEqual(idle.first?.confidence, .likely)
        XCTAssertEqual(findings(report, .maxBrightness).count, 1)
        // link + MTKView + 两个帧率 + 常亮 + 亮度。
        XCTAssertEqual(report.siteCount(.display), 6)
    }

    func testDisplayPausedRestoredAndTimeline() {
        let calm = analyze("""
        class Renderer {
            let link = CADisplayLink(target: self,
                                     selector: #selector(tick))
            @objc func tick() {}
            func stop() {
                link.isPaused = true
                UIApplication.shared.isIdleTimerDisabled = false
            }
        }
        """)
        XCTAssertTrue(calm.findings.isEmpty)

        let restored = analyze("""
        func show() {
            UIApplication.shared.isIdleTimerDisabled = true
        }
        func hide() {
            UIApplication.shared.isIdleTimerDisabled = false
            UIScreen.main.brightness = 0.8
        }
        """)
        let idle = findings(restored, .idleTimerDisabled)
        XCTAssertEqual(idle.count, 1)
        XCTAssertEqual(idle.first?.severity, .info)
        XCTAssertEqual(idle.first?.confidence, .possible)
        XCTAssertTrue(findings(restored, .maxBrightness).isEmpty)

        let fast = analyze("""
        struct Fast: View {
            var body: some View {
                TimelineView(.animation(minimumInterval: 1.0 / 120.0)) {
                    _ in Text("x")
                }
            }
            func configure(_ link: CADisplayLink,
                           _ scene: SCNView) {
                link.preferredFrameRateRange = CAFrameRateRange(
                    minimum: 80, maximum: 120, preferred: 120)
                scene.rendersContinuously = true
            }
        }
        """)
        XCTAssertEqual(findings(fast, .highFrameRate).count, 3)
        XCTAssertEqual(fast.siteCount(.display), 3)
    }

    // MARK: - 定位

    func testLocationAccuracyFilterBackgroundNeverStopped() {
        let report = analyze("""
        class Tracker {
            let manager = CLLocationManager()
            func start() {
                manager.desiredAccuracy = kCLLocationAccuracyBest
                manager.distanceFilter = kCLDistanceFilterNone
                manager.allowsBackgroundLocationUpdates = true
                manager.pausesLocationUpdatesAutomatically = false
                manager.startUpdatingLocation()
                manager.startUpdatingHeading()
                manager.startMonitoringSignificantLocationChanges()
            }
        }
        """)
        XCTAssertEqual(
            findings(report, .bestLocationAccuracy).count, 1
        )
        XCTAssertEqual(findings(report, .noDistanceFilter).count, 1)
        let background = findings(report, .backgroundLocation)
        XCTAssertEqual(background.count, 2)
        XCTAssertTrue(background.contains { $0.severity == .warning })
        XCTAssertEqual(
            findings(report, .locationNeverStopped).count, 2
        )
        XCTAssertEqual(report.siteCount(.location), 8)
    }

    func testLocationEfficientSilent() {
        let report = analyze("""
        class Tracker {
            let manager = CLLocationManager()
            func start() {
                manager.desiredAccuracy =
                    kCLLocationAccuracyHundredMeters
                manager.distanceFilter = 50
                manager.startUpdatingLocation()
            }
            func stop() {
                manager.stopUpdatingLocation()
                manager.startMonitoringSignificantLocationChanges()
            }
        }
        """)
        // 形态 3 处（manager/start/显著变化）< 4，
        // 也不触发低电量适配提示。
        XCTAssertTrue(report.findings.isEmpty)
        XCTAssertEqual(report.siteCount(.location), 3)
    }

    // MARK: - 运动传感器

    func testMotionHighFrequencyNeverStopped() {
        let report = analyze("""
        class Motion {
            let manager = CMMotionManager()
            func start() {
                manager.deviceMotionUpdateInterval = 0.01
                manager.accelerometerUpdateInterval = 0.1
                manager.startDeviceMotionUpdates()
                manager.startGyroUpdates()
            }
        }
        """)
        let high = findings(report, .motionHighFrequency)
        XCTAssertEqual(high.count, 1)
        XCTAssertEqual(high.first?.severity, .warning)
        XCTAssertEqual(findings(report, .motionNeverStopped).count, 2)
        XCTAssertEqual(report.siteCount(.motion), 5)
    }

    func testMotionStoppedSilent() {
        let report = analyze("""
        class Motion {
            let manager = CMMotionManager()
            func start() {
                manager.deviceMotionUpdateInterval = 1.0 / 30.0
                manager.startDeviceMotionUpdates()
            }
            func stop() { manager.stopDeviceMotionUpdates() }
        }
        """)
        XCTAssertTrue(report.findings.isEmpty)
    }

    // MARK: - 采集 / 蓝牙 / 后台持有 / 动画

    func testCaptureBluetoothBackgroundAnimation() {
        let report = analyze("""
        class Session {
            let capture = AVCaptureSession()
            let central = CBCentralManager()
            func start() {
                capture.startRunning()
                try? AVAudioSession.sharedInstance().setActive(true)
                central.scanForPeripherals(
                    withServices: nil,
                    options: [
                        CBCentralManagerScanOptionAllowDuplicatesKey: true
                    ])
                _ = UIApplication.shared.beginBackgroundTask { }
                _ = ProcessInfo.processInfo.beginActivity(
                    options: .userInitiated, reason: "work")
            }
            func animate(_ animation: CABasicAnimation) {
                _ = Animation.easeInOut.repeatForever(
                    autoreverses: true)
                animation.repeatCount = .infinity
            }
        }
        """)
        XCTAssertEqual(findings(report, .captureNeverStopped).count, 2)
        XCTAssertEqual(
            findings(report, .bluetoothDuplicateScan).count, 1
        )
        XCTAssertEqual(
            findings(report, .bluetoothNeverStopped).count, 1
        )
        XCTAssertEqual(
            findings(report, .backgroundHoldNeverEnded).count, 2
        )
        XCTAssertEqual(findings(report, .endlessAnimation).count, 2)
        XCTAssertEqual(report.siteCount(.capture), 4)
        XCTAssertEqual(report.siteCount(.bluetooth), 3)
        XCTAssertEqual(report.siteCount(.background), 2)
        // CABasicAnimation 类型引用 + repeatForever +
        // repeatCount 三处。
        XCTAssertEqual(report.siteCount(.animation), 3)
    }

    func testCaptureBluetoothBackgroundStoppedSilent() {
        let report = analyze("""
        class Session {
            let capture = AVCaptureSession()
            let central = CBCentralManager()
            var task: UIBackgroundTaskIdentifier = .invalid
            var activity: NSObjectProtocol?
            func start() {
                capture.startRunning()
                try? AVAudioSession.sharedInstance().setActive(true)
                central.scanForPeripherals(withServices: nil)
                task = UIApplication.shared.beginBackgroundTask { }
                activity = ProcessInfo.processInfo.beginActivity(
                    options: .userInitiated, reason: "work")
                _ = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            func stop() {
                capture.stopRunning()
                try? AVAudioSession.sharedInstance().setActive(false)
                central.stopScan()
                UIApplication.shared.endBackgroundTask(task)
                if let activity {
                    ProcessInfo.processInfo.endActivity(activity)
                }
            }
        }
        """)
        XCTAssertTrue(report.findings.isEmpty)
    }

    // MARK: - plist 后台模式 / 低电量适配

    func testBackgroundModesPlistPersistentOnly() {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>UIBackgroundModes</key>
        <array>
            <string>location</string>
            <string>audio</string>
            <string>fetch</string>
            <string>processing</string>
            <string>remote-notification</string>
        </array>
        </dict></plist>
        """
        let report = MXEnergyInspector.analyze(files: [
            ProjectFileSnapshot(path: "Info.plist", content: plist),
            ProjectFileSnapshot(path: "A.swift", content: "let x = 1"),
        ])
        XCTAssertEqual(report.scannedFileCount, 1)
        XCTAssertEqual(report.scannedPlistCount, 1)
        // fetch/processing/remote-notification 是系统调度型，不报。
        let modes = findings(report, .backgroundModesPlist)
        XCTAssertEqual(modes.count, 2)
        XCTAssertTrue(modes.contains {
            $0.subject == "UIBackgroundModes: location"
        })
    }

    func testMissingLowPowerAdaptation() {
        let hungry = analyze("""
        class Hub {
            let location = CLLocationManager()
            let motion = CMMotionManager()
            let central = CBCentralManager()
            let capture = AVCaptureSession()
        }
        """)
        XCTAssertEqual(
            findings(hungry, .missingLowPowerAdaptation).count, 1
        )

        let adapted = analyze("""
        class Hub {
            let location = CLLocationManager()
            let motion = CMMotionManager()
            let central = CBCentralManager()
            let capture = AVCaptureSession()
            var hot: Bool {
                ProcessInfo.processInfo.thermalState == .serious
            }
        }
        """)
        XCTAssertTrue(
            findings(adapted, .missingLowPowerAdaptation).isEmpty
        )
    }

    // MARK: - 形态清单 / 注释不误报

    func testSiteInventoryCounts() {
        let report = analyze("""
        class Watcher {
            let timer = Timer.scheduledTimer(withTimeInterval: 2,
                                             repeats: true) { _ in }
            let link = CADisplayLink(target: self,
                                     selector: #selector(tick))
            let location = CLLocationManager()
            let motion = CMMotionManager()
            @objc func tick() {}
            func start(_ session: AVCaptureSession,
                       _ central: CBCentralManager) {
                location.startUpdatingLocation()
                motion.startDeviceMotionUpdates()
                _ = UIApplication.shared.beginBackgroundTask { }
                session.startRunning()
                central.scanForPeripherals(withServices: nil)
                withAnimation { }
            }
        }
        """)
        XCTAssertEqual(report.siteCount(.timer), 1)
        XCTAssertEqual(report.siteCount(.display), 1)
        XCTAssertEqual(report.siteCount(.location), 2)
        XCTAssertEqual(report.siteCount(.motion), 2)
        XCTAssertEqual(report.siteCount(.background), 1)
        XCTAssertEqual(report.siteCount(.capture), 1)
        XCTAssertEqual(report.siteCount(.bluetooth), 1)
        XCTAssertEqual(report.siteCount(.animation), 1)
    }

    func testCommentsAndStringsDoNotReport() {
        let report = analyze("""
        // _ = Timer.scheduledTimer(withTimeInterval: 0.01,
        //                          repeats: true) { _ in }
        /* manager.startUpdatingLocation()
           UIApplication.shared.isIdleTimerDisabled = true */
        let note = "startUpdatingLocation repeatForever 耗电"
        """)
        XCTAssertTrue(report.findings.isEmpty)
        XCTAssertTrue(report.sites.isEmpty)
    }

    func testNonSwiftSkippedAndEmptyReport() {
        let report = MXEnergyInspector.analyze(files: [
            ProjectFileSnapshot(
                path: "README.md",
                content: "Timer.scheduledTimer 耗电"
            )
        ])
        XCTAssertEqual(report.scannedFileCount, 0)
        XCTAssertEqual(report.scannedPlistCount, 0)
        XCTAssertTrue(report.findings.isEmpty)
        XCTAssertTrue(report.sites.isEmpty)
        XCTAssertTrue(
            report.textReport(chinese: true)
                .contains("非运行时耗电测量")
        )
    }

    // MARK: - 报告 / 跳转位置 / 登记

    func testTextReportBilingual() {
        let report = analyze("""
        func spin() { while true {} }
        """)
        let chinese = report.textReport(chinese: true)
        XCTAssertTrue(chinese.contains("能耗检查器提示"))
        XCTAssertTrue(chinese.contains("空转忙等循环"))
        XCTAssertTrue(chinese.contains("能耗形态清单"))
        let english = report.textReport(chinese: false)
        XCTAssertTrue(english.contains("Energy Inspector Hints"))
        XCTAssertTrue(english.contains("Busy-Wait Loop"))
    }

    func testFindingLocationForJump() {
        let report = MXEnergyInspector.analyze(files: [
            ProjectFileSnapshot(
                path: "Sources/A.swift",
                content: "let x = 1\nfunc spin() { while true {} }"
            )
        ])
        let busy = findings(report, .busyWaitLoop).first
        XCTAssertEqual(busy?.filePath, "Sources/A.swift")
        XCTAssertEqual(busy?.line, 2)
        XCTAssertEqual(busy?.locationText, "A.swift:2")
    }

    func testCommandAndHelpRegistration() {
        var context = MXCommandContext()
        context.isWorkspace = true
        context.hasProject = true
        let results = MXCommandRegistry.search(
            query: "能耗检查器", context: context
        )
        XCTAssertTrue(results.contains { $0.id == .openEnergyInspector })
        let english = MXCommandRegistry.search(
            query: "energy inspector", context: context
        )
        XCTAssertTrue(english.contains { $0.id == .openEnergyInspector })

        var noProject = context
        noProject.hasProject = false
        let command = MXCommandRegistry.command(
            for: .openEnergyInspector
        )
        XCTAssertEqual(
            command?.unmetRequirement(in: noProject), .project
        )

        let topics = MXHelpGuide.search("能耗检查器")
        XCTAssertTrue(topics.contains { $0.id == "diagnostics" })
    }
}
