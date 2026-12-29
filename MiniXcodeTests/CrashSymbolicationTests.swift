import XCTest
@testable import MiniXcode

/// 崩溃符号化助手测试：.ips usedImages 与旧 .crash Binary Images
/// 解析、dSYM 清单（dwarfdump 输出）解析、UUID+架构匹配、
/// 地址偏移/slide 计算、atos 命令生成、未匹配清单、atos 输出
/// 解析与诚实边界文案。全部走 MXCrashSymbolication 纯逻辑，
/// 不运行 atos/dwarfdump（iOS 沙盒也运行不了）。
final class CrashSymbolicationTests: XCTestCase {

    private let appUUID = "A1B2C3D4-E5F6-4788-99AA-BBCCDDEEFF00"
    private let frameworkUUID = "22223333-4444-5555-6666-777788889999"
    private let systemUUID = "11112222-3333-4444-5555-666677778888"

    private var ipsText: String {
        """
        {"app_name":"SampleApp","timestamp":"2026-12-28 20:00:00.00 +0800","slice_uuid":"\(appUUID)","bundleID":"com.example.sample","bug_type":"309"}
        {"procName":"SampleApp","cpuType":"ARM-64","faultingThread":0,"usedImages":[{"base":4294967296,"size":1048576,"uuid":"\(appUUID)","name":"SampleApp","path":"/private/var/containers/Bundle/Application/X/SampleApp.app/SampleApp"},{"base":6442450944,"size":524288,"uuid":"\(frameworkUUID)","name":"MyKit","path":"/private/var/containers/Bundle/Application/X/SampleApp.app/Frameworks/MyKit.framework/MyKit"},{"base":7000000000,"size":65536,"uuid":"\(systemUUID)","name":"libsystem_pthread.dylib","path":"/usr/lib/system/libsystem_pthread.dylib"}],"threads":[{"name":"main","frames":[{"imageIndex":0,"imageOffset":15036},{"imageIndex":1,"imageOffset":4096,"symbol":"MyKit.start()","symbolLocation":24},{"imageIndex":2,"imageOffset":1234,"symbol":"_pthread_start","symbolLocation":136}]}]}
        """
    }

    private var legacyText: String {
        """
        Process:               SampleApp [123]
        Identifier:            com.example.sample
        Code Type:             ARM-64 (Native)
        Exception Type:        EXC_BAD_ACCESS (SIGSEGV)
        Crashed Thread:        0

        Thread 0 Crashed:
        0   SampleApp   0x0000000100003abc 0x100000000 + 15036
        1   MyKit   0x0000000180001000 0x180000000 + 4096
        2   libsystem_pthread.dylib   0x00000001a2b3c4d5 _pthread_start + 136

        Binary Images:
               0x100000000 -        0x1000fffff SampleApp arm64  <a1b2c3d4e5f6478899aabbccddeeff00> /private/var/containers/Bundle/Application/X/SampleApp.app/SampleApp
               0x180000000 -        0x18007ffff MyKit arm64  <22223333444455556666777788889999> /private/var/containers/Bundle/Application/X/SampleApp.app/Frameworks/MyKit.framework/MyKit
               0x1a2b00000 -        0x1a2bfffff libsystem_pthread.dylib arm64e  <11112222333344445555666677778888> /usr/lib/system/libsystem_pthread.dylib
        """
    }

    private var dsymText: String {
        """
        UUID: \(appUUID) (arm64) /Users/you/Archives/SampleApp.app.dSYM/Contents/Resources/DWARF/SampleApp
        UUID: \(frameworkUUID) (arm64) /Users/you/Archives/MyKit.framework.dSYM/Contents/Resources/DWARF/MyKit
        """
    }

    // MARK: - 规范化

    func testNormalizeUUIDForms() {
        XCTAssertEqual(
            MXCrashSymbolication.normalizeUUID(
                "a1b2c3d4e5f6478899aabbccddeeff00"), appUUID)
        XCTAssertEqual(
            MXCrashSymbolication.normalizeUUID(
                "<\(appUUID.lowercased())>"), appUUID)
        XCTAssertEqual(
            MXCrashSymbolication.normalizeUUID("{\(appUUID)}"), appUUID)
        XCTAssertNil(MXCrashSymbolication.normalizeUUID("not-a-uuid"))
        XCTAssertNil(MXCrashSymbolication.normalizeUUID(
            "A1B2C3D4-E5F6-4788-99AA-BBCCDDEEFF0")) // 少一位
        XCTAssertNil(MXCrashSymbolication.normalizeUUID(
            "/path/to/SampleApp.app.dSYM")) // 路径不能凑出假 UUID
    }

    func testNormalizeArchAndHex() {
        XCTAssertEqual(MXCrashSymbolication.normalizeArch("ARM-64"), "arm64")
        XCTAssertEqual(MXCrashSymbolication.normalizeArch("arm64e"), "arm64e")
        XCTAssertEqual(MXCrashSymbolication.normalizeArch("X86-64"), "x86_64")
        XCTAssertNil(MXCrashSymbolication.normalizeArch("banana"))
        XCTAssertNil(MXCrashSymbolication.normalizeArch(nil))
        XCTAssertEqual(MXCrashSymbolication.parseHex("0x100000000"),
                       0x1_0000_0000)
        XCTAssertEqual(MXCrashSymbolication.parseHex("3abc"), 0x3abc)
        XCTAssertNil(MXCrashSymbolication.parseHex("0xZZZ"))
        XCTAssertNil(MXCrashSymbolication.parseHex(""))
        XCTAssertEqual(MXCrashSymbolication.formatHex(0x100003abc),
                       "0x100003abc")
    }

    func testShellQuote() {
        XCTAssertEqual(
            MXCrashSymbolication.shellQuote("/Users/you/My App.dSYM"),
            "'/Users/you/My App.dSYM'")
        XCTAssertEqual(
            MXCrashSymbolication.shellQuote("/it's.dSYM"),
            "'/it'\\''s.dSYM'")
    }

    // MARK: - .ips 解析与匹配

    func testIPSImagesFramesAndMatching() {
        let report = MXCrashSymbolication.analyze(
            crashText: ipsText, dsymText: dsymText)
        XCTAssertEqual(report.processName, "SampleApp")
        XCTAssertEqual(report.reportArch, "arm64")
        XCTAssertEqual(report.images.count, 3)
        XCTAssertEqual(report.images[0].uuid, appUUID)
        XCTAssertEqual(report.images[0].loadAddress, 0x1_0000_0000)
        XCTAssertEqual(report.images[0].size, 1_048_576)
        XCTAssertFalse(report.images[0].isSystemImage)
        XCTAssertTrue(report.images[2].isSystemImage)

        XCTAssertEqual(report.matchedCount, 2)
        XCTAssertEqual(report.matches[0].status, .matched)
        XCTAssertEqual(report.matches[1].status, .matched)
        // 系统镜像没 dSYM 是预期内，不进未匹配清单。
        XCTAssertEqual(report.matches[2].status, .systemUnmatched)
        XCTAssertTrue(report.unmatchedImages.isEmpty)
        XCTAssertTrue(report.unusedDSYMs.isEmpty)

        // 帧：地址 = base + imageOffset，未符号化只有第 0 帧。
        XCTAssertEqual(report.frames.count, 3)
        XCTAssertEqual(report.frames[0].address, 0x1_0000_3abc)
        XCTAssertEqual(report.frames[0].imageOffset, 15036)
        XCTAssertFalse(report.frames[0].isSymbolicated)
        XCTAssertTrue(report.frames[1].isSymbolicated)
        XCTAssertEqual(report.unsymbolicatedFrames.map(\.frameIndex), [0])
    }

    func testIPSAtosCommand() {
        let report = MXCrashSymbolication.analyze(
            crashText: ipsText, dsymText: dsymText)
        let commands = report.atosCommands()
        // 只给有未符号化帧的已匹配镜像生成一条命令。
        XCTAssertTrue(commands.contains(
            "xcrun atos -arch arm64 -o "
                + "'/Users/you/Archives/SampleApp.app.dSYM/Contents/Resources/DWARF/SampleApp'"
                + " -l 0x100000000 0x100003abc"))
        XCTAssertFalse(commands.contains("MyKit.framework.dSYM"))
        // 包含已符号化帧时 MyKit 也生成。
        let all = report.atosCommands(includeSymbolicated: true)
        XCTAssertTrue(all.contains("MyKit.framework.dSYM"))
        XCTAssertTrue(all.contains("-l 0x180000000"))
    }

    func testIPSSliceUUIDMismatchWarns() {
        let mismatched = ipsText.replacingOccurrences(
            of: "\"slice_uuid\":\"\(appUUID)\"",
            with: "\"slice_uuid\":\"99998888-7777-6666-5555-444433332222\"")
        let report = MXCrashSymbolication.analyze(
            crashText: mismatched, dsymText: dsymText)
        XCTAssertTrue(report.warnings.contains {
            if case .sliceUUIDMismatch = $0 { return true }
            return false
        })
    }
}

extension CrashSymbolicationTests {

    // MARK: - 旧 .crash 解析

    func testLegacyBinaryImagesAndFrames() {
        let report = MXCrashSymbolication.analyze(
            crashText: legacyText, dsymText: dsymText)
        XCTAssertEqual(report.processName, "SampleApp")
        XCTAssertEqual(report.reportArch, "arm64")
        XCTAssertEqual(report.images.count, 3)
        // 尖括号里无连字符小写 UUID 被规范化。
        XCTAssertEqual(report.images[0].uuid, appUUID)
        XCTAssertEqual(report.images[0].arch, "arm64")
        XCTAssertEqual(report.images[0].loadAddress, 0x1_0000_0000)
        XCTAssertEqual(report.images[0].size, 0x10_0000)
        XCTAssertEqual(report.images[2].arch, "arm64e")
        XCTAssertTrue(report.images[2].isSystemImage)
        XCTAssertEqual(report.matchedCount, 2)

        XCTAssertEqual(report.frames.count, 3)
        XCTAssertEqual(report.frames[0].imageIndex, 0)
        XCTAssertEqual(report.frames[0].imageOffset, 0x3abc)
        XCTAssertFalse(report.frames[0].isSymbolicated)
        XCTAssertEqual(report.frames[1].imageIndex, 1)
        XCTAssertEqual(report.frames[1].imageOffset, 0x1000)
        XCTAssertTrue(report.frames[2].isSymbolicated)
        XCTAssertEqual(report.frames[2].symbol, "_pthread_start")
    }

    func testLegacyImageNameWithSpacesAndPlusPrefix() {
        let text = """
        Process:               My App [7]
        Code Type:             ARM-64 (Native)
        Crashed Thread:        0

        Thread 0 Crashed:
        0   MyApp   0x0000000100001000 0x100000000 + 4096

        Binary Images:
               0x100000000 -        0x1000fffff +My App arm64  <a1b2c3d4e5f6478899aabbccddeeff00> /private/var/containers/Bundle/Application/X/My App.app/My App
        """
        let report = MXCrashSymbolication.analyze(
            crashText: text, dsymText: "")
        XCTAssertEqual(report.images.count, 1)
        XCTAssertEqual(report.images[0].name, "My App")
        XCTAssertEqual(report.images[0].arch, "arm64")
        XCTAssertEqual(report.images[0].path,
                       "/private/var/containers/Bundle/Application/X/My App.app/My App")
        XCTAssertEqual(report.matches[0].status, .unmatched)
        XCTAssertTrue(report.warnings.contains(.dsymListEmpty))
    }

    // MARK: - dSYM 清单解析

    func testDSYMListVariants() {
        let text = """
        UUID: \(appUUID) (arm64) /Users/you/My App.app.dSYM/Contents/Resources/DWARF/My App
        \(frameworkUUID.lowercased()) arm64 /tmp/MyKit.framework.dSYM
        99998888777766665555444433332222
        这一行没有 UUID，应跳过
        """
        let entries = MXCrashSymbolication.parseDSYMList(text: text)
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0].uuid, appUUID)
        XCTAssertEqual(entries[0].arch, "arm64")
        // 路径含空格时取到行尾。
        XCTAssertEqual(
            entries[0].path,
            "/Users/you/My App.app.dSYM/Contents/Resources/DWARF/My App")
        XCTAssertEqual(entries[0].displayName, "My App")
        XCTAssertEqual(entries[1].uuid, frameworkUUID)
        XCTAssertEqual(entries[1].path, "/tmp/MyKit.framework.dSYM")
        XCTAssertEqual(entries[2].uuid,
                       "99998888-7777-6666-5555-444433332222")
        XCTAssertNil(entries[2].arch)
        XCTAssertNil(entries[2].path)
    }

    // MARK: - 匹配边界

    func testUnmatchedUnusedAndArchMismatch() {
        // 只给主镜像一份架构标注错误的 dSYM，再加一份无关的。
        let dsym = """
        UUID: \(appUUID) (arm64e) /tmp/SampleApp.app.dSYM
        UUID: 99998888-7777-6666-5555-444433332222 (arm64) /tmp/Other.app.dSYM
        """
        let report = MXCrashSymbolication.analyze(
            crashText: legacyText, dsymText: dsym)
        // UUID 对上但架构文本不一致：仍算匹配，单独标状态。
        XCTAssertEqual(report.matches[0].status, .matchedArchMismatch)
        // MyKit 没 dSYM → 未匹配清单只有它（系统镜像不算）。
        XCTAssertEqual(report.unmatchedImages.map(\.name), ["MyKit"])
        XCTAssertEqual(report.unusedDSYMs.map(\.uuid),
                       ["99998888-7777-6666-5555-444433332222"])
        let list = report.unmatchedListText(chinese: true)
        XCTAssertTrue(list.contains("MyKit"))
        XCTAssertTrue(list.contains(frameworkUUID))
        XCTAssertFalse(list.contains("libsystem_pthread"))
        // 命令里带架构不一致提醒。
        XCTAssertTrue(report.atosCommands().contains("arch mismatch"))
    }

    func testDuplicateDSYMAndMissingPathPlaceholder() {
        let dsym = """
        \(appUUID)
        \(appUUID) (arm64) /tmp/SampleApp.app.dSYM
        """
        let report = MXCrashSymbolication.analyze(
            crashText: legacyText, dsymText: dsym)
        XCTAssertTrue(report.warnings.contains(
            .duplicateDSYMUUID(appUUID)))
        XCTAssertTrue(report.warnings.contains(
            .dsymPathMissing(image: "SampleApp")))
        // 没路径时命令用占位符，明说要替换，不假装是真路径。
        XCTAssertTrue(report.atosCommands()
            .contains("-o '<SampleApp.app.dSYM>'"))
    }

    func testMissingUUIDImage() {
        let text = """
        {"procName":"SampleApp","cpuType":"ARM-64","faultingThread":0,"usedImages":[{"base":4294967296,"size":4096,"name":"SampleApp","path":"/private/var/containers/Bundle/Application/X/SampleApp.app/SampleApp"}],"threads":[{"frames":[{"imageIndex":0,"imageOffset":16}]}]}
        """
        let report = MXCrashSymbolication.analyze(
            crashText: text, dsymText: dsymText)
        XCTAssertEqual(report.matches[0].status, .missingUUID)
        XCTAssertEqual(report.unmatchedImages.map(\.name), ["SampleApp"])
        XCTAssertTrue(report.atosCommands().isEmpty)
    }

    // MARK: - 偏移 / slide 数学

    func testOffsetSlideAndUnslid() {
        let image = MXBinaryImage(
            index: 0, name: "SampleApp", uuid: appUUID, arch: "arm64",
            loadAddress: 0x1_0008_0000, size: 0x10_0000, path: nil)
        XCTAssertEqual(image.offset(of: 0x1_0008_3abc), 0x3abc)
        XCTAssertNil(image.offset(of: 0x1_0007_ffff)) // 范围前
        XCTAssertNil(image.offset(of: 0x1_0018_0000)) // 范围后（不含尾）
        XCTAssertTrue(image.contains(address: 0x1_0017_ffff))
        // 首选基址 0x100000000 → slide 0x80000。
        XCTAssertEqual(image.slide(preferredBase: 0x1_0000_0000), 0x8_0000)
        XCTAssertEqual(
            image.unslidAddress(
                frameAddress: 0x1_0008_3abc,
                preferredBase: 0x1_0000_0000),
            0x1_0000_3abc)
        // 加载地址小于首选基址时不给假 slide。
        XCTAssertNil(image.slide(preferredBase: 0x2_0000_0000))
        XCTAssertNil(image.unslidAddress(
            frameAddress: 0x100, preferredBase: 0x1_0000_0000))
    }

    func testFrameAddressOutOfImageWarns() {
        // 帧声称在 SampleApp 里，但地址远在镜像范围外。
        let text = legacyText.replacingOccurrences(
            of: "0   SampleApp   0x0000000100003abc",
            with: "0   SampleApp   0x0000000199993abc")
        let report = MXCrashSymbolication.analyze(
            crashText: text, dsymText: dsymText)
        XCTAssertTrue(report.warnings.contains {
            if case .frameAddressOutOfImage(let frame, let image) = $0 {
                return frame == 0 && image == "SampleApp"
            }
            return false
        })
    }

    // MARK: - atos 输出解析

    func testAtosOutputParsing() {
        let text = """
        main (in SampleApp) (AppDelegate.swift:42)
        -[ViewController viewDidLoad] (in SampleApp) + 128
        0x0000000100003abc (in SampleApp)
        """
        let lines = MXCrashSymbolication.parseAtosOutput(text: text)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0].symbol, "main")
        XCTAssertEqual(lines[0].imageName, "SampleApp")
        XCTAssertEqual(lines[0].fileLine, "AppDelegate.swift:42")
        XCTAssertTrue(lines[0].isResolved)
        XCTAssertEqual(lines[1].symbol, "-[ViewController viewDidLoad]")
        XCTAssertEqual(lines[1].symbolOffset, 128)
        XCTAssertTrue(lines[1].isResolved)
        // 没解出来的行原样是地址，不冒充已解析。
        XCTAssertFalse(lines[2].isResolved)
    }

    // MARK: - 空输入与诚实文案

    func testUnrecognizedAndEmptyInputs() {
        let garbage = MXCrashSymbolication.analyze(
            crashText: "这不是崩溃日志", dsymText: "")
        XCTAssertTrue(garbage.warnings.contains(.crashTextUnrecognized))
        XCTAssertTrue(garbage.images.isEmpty)
        XCTAssertTrue(garbage.atosCommands().isEmpty)

        let empty = MXCrashSymbolication.analyze(
            crashText: "", dsymText: "")
        XCTAssertTrue(empty.warnings.contains(.crashTextUnrecognized))
    }

    func testTextReportBilingualAndHonest() {
        let report = MXCrashSymbolication.analyze(
            crashText: legacyText, dsymText: dsymText)
        let zh = report.textReport(chinese: true)
        XCTAssertTrue(zh.contains("崩溃符号化助手报告"))
        XCTAssertTrue(zh.contains("xcrun atos"))
        XCTAssertTrue(zh.contains("不能读系统崩溃目录"))
        XCTAssertTrue(zh.contains("不能在 iOS 上运行 atos/dwarfdump"))
        XCTAssertTrue(zh.contains("在 Mac 上执行"))
        let en = report.textReport(chinese: false)
        XCTAssertTrue(en.contains("Crash Symbolication Report"))
        XCTAssertTrue(en.contains("cannot read the system crash directory"))
        XCTAssertTrue(en.contains("run on a Mac") || en.contains("on a Mac"))
        // dwarfdump 收集命令模板。
        XCTAssertTrue(MXCrashSymbolication.dwarfdumpHintText(chinese: true)
            .contains("xcrun dwarfdump --uuid"))
    }
}
