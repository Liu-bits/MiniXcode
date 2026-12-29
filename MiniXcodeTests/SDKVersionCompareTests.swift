import XCTest
@testable import MiniXcode

/// SDK 槽位版本对比测试：SDKSettings JSON/plist 解析、清单文本
/// 多种格式、框架/头文件/模块增删、同路径大小与哈希变化、
/// 版本方向、诚实警告与双语 Markdown 报告。
/// 全部走 MXSDKVersionComparer 纯逻辑，不下载任何 SDK。
final class SDKVersionCompareTests: XCTestCase {

    private let hashA = String(repeating: "a", count: 64)
    private let hashB = String(repeating: "b", count: 64)

    private func settingsJSON(version: String) -> String {
        """
        {"CanonicalName":"iphoneos\(version)",
         "DisplayName":"iOS \(version)","Version":"\(version)",
         "DefaultDeploymentTarget":"\(version)",
         "MinimumDeploymentTarget":"12.0",
         "MaximumDeploymentTarget":"\(version)",
         "DefaultProperties":{"PLATFORM_NAME":"iphoneos",
          "DEPLOYMENT_TARGET_SETTING_NAME":"IPHONEOS_DEPLOYMENT_TARGET"},
         "SupportedTargets":{"iphoneos":{"Archs":["arm64"]}},
         "IsInternal":false}
        """
    }

    private func manifest(
        _ label: String, version: String?, lines: String
    ) -> MXSDKManifest {
        var manifest = MXSDKManifest.parse(label: label, text: lines)
        if let version {
            manifest.settings = MXSDKSettingsInfo.parse(
                text: settingsJSON(version: version)
            )
        }
        return manifest
    }

    // MARK: - SDKSettings 解析

    func testParseSDKSettingsJSON() {
        let info = MXSDKSettingsInfo.parse(
            text: settingsJSON(version: "17.5")
        )
        XCTAssertEqual(info?.canonicalName, "iphoneos17.5")
        XCTAssertEqual(info?.displayName, "iOS 17.5")
        XCTAssertEqual(info?.version, "17.5")
        XCTAssertEqual(info?.platformName, "iphoneos")
        XCTAssertEqual(info?.defaultDeploymentTarget, "17.5")
        XCTAssertEqual(info?.minimumDeploymentTarget, "12.0")
        XCTAssertEqual(info?.maximumDeploymentTarget, "17.5")
        XCTAssertEqual(
            info?.deploymentTargetSettingName,
            "IPHONEOS_DEPLOYMENT_TARGET"
        )
        XCTAssertEqual(info?.architectures, ["arm64"])
        XCTAssertEqual(info?.supportedTargetNames, ["iphoneos"])
        XCTAssertEqual(info?.isInternal, false)
    }

    func testParseSDKSettingsPlistXML() {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>CanonicalName</key><string>iphoneos18.0</string>
        <key>Version</key><string>18.0</string>
        <key>MinimumDeploymentTarget</key><string>15.0</string>
        <key>SupportedTargets</key><dict>
          <key>iphoneos</key><dict>
            <key>Archs</key><array>
              <string>arm64</string><string>arm64e</string>
            </array>
          </dict>
        </dict>
        </dict></plist>
        """
        let info = MXSDKSettingsInfo.parse(text: plist)
        XCTAssertEqual(info?.version, "18.0")
        XCTAssertEqual(info?.minimumDeploymentTarget, "15.0")
        XCTAssertEqual(info?.architectures, ["arm64", "arm64e"])
    }

    func testNonSettingsJSONIsNotClaimedAsSettings() {
        XCTAssertNil(MXSDKSettingsInfo.parse(
            text: #"{"files":[{"path":"a.h","size":1}]}"#
        ))
        XCTAssertNil(MXSDKSettingsInfo.parse(text: "not json at all"))
        XCTAssertNil(MXSDKSettingsInfo.parse(text: #"{"foo":1}"#))
    }

    // MARK: - 清单解析

    func testParseManifestLineFormats() {
        let text = """
        # comment line

        System/Library/Frameworks/UIKit.framework/Headers/UIView.h\t4096\t\(hashA)
        usr/include/stdio.h 8192
        1024 usr/include/stdlib.h
        \(hashB)  usr/lib/libSystem.tbd
        SDKSettings.json
        """
        let manifest = MXSDKManifest.parse(label: "old", text: text)
        XCTAssertEqual(manifest.fileCount, 5)
        XCTAssertEqual(manifest.skippedLineCount, 0)
        let byPath = Dictionary(
            uniqueKeysWithValues: manifest.entries.map { ($0.path, $0) }
        )
        let view = byPath[
            "System/Library/Frameworks/UIKit.framework/Headers/UIView.h"
        ]
        XCTAssertEqual(view?.byteCount, 4096)
        XCTAssertEqual(view?.sha256Hex, hashA)
        XCTAssertEqual(byPath["usr/include/stdio.h"]?.byteCount, 8192)
        XCTAssertEqual(byPath["usr/include/stdlib.h"]?.byteCount, 1024)
        XCTAssertEqual(
            byPath["usr/lib/libSystem.tbd"]?.sha256Hex, hashB
        )
        XCTAssertNil(byPath["SDKSettings.json"]?.byteCount)
    }

    func testParseJSONManifest() {
        let text = """
        {"files":[
          {"path":"a/A.framework/Headers/A.h","size":10,"sha256":"\(hashA)"},
          {"path":"usr/include/b.h","byteCount":20},
          "usr/include/c.h"
        ]}
        """
        let manifest = MXSDKManifest.parse(label: "new", text: text)
        XCTAssertEqual(manifest.fileCount, 3)
        XCTAssertEqual(manifest.knownByteCount, 30)
        XCTAssertEqual(manifest.hashedEntryCount, 1)
        XCTAssertFalse(manifest.hasCompleteSizes)
    }

    func testPathNormalizationDuplicatesAndBadHash() {
        let text = """
        ./usr/include/a.h\t10
        /usr/include/a.h\t20\tnot-a-hash
        usr//include//b.h\t5
        """
        let manifest = MXSDKManifest.parse(label: "x", text: text)
        XCTAssertEqual(manifest.fileCount, 2)
        XCTAssertEqual(manifest.duplicatePathCount, 1)
        // 同路径后一条为准；坏哈希丢弃为 nil，不冒充。
        let a = manifest.entries.first { $0.path == "usr/include/a.h" }
        XCTAssertEqual(a?.byteCount, 20)
        XCTAssertNil(a?.sha256Hex)
    }

    func testParseAutoDetectsSettings() {
        let manifest = MXSDKManifest.parseAuto(
            label: "old", text: settingsJSON(version: "17.5")
        )
        XCTAssertEqual(manifest.settings?.version, "17.5")
        XCTAssertTrue(manifest.entries.isEmpty)
        // 直接走清单入口也不会把 SDKSettings 按行乱拆。
        let direct = MXSDKManifest.parse(
            label: "old", text: settingsJSON(version: "18.0")
        )
        XCTAssertEqual(direct.settings?.version, "18.0")
        XCTAssertTrue(direct.entries.isEmpty)
    }

    func testEntryClassification() {
        let header = MXSDKManifestEntry(
            path: "System/Library/Frameworks/UIKit.framework/Headers/UIView.h"
        )
        XCTAssertEqual(header.frameworkName, "UIKit")
        XCTAssertTrue(header.isHeader)
        XCTAssertFalse(header.isModule)

        let stub = MXSDKManifestEntry(path: "usr/lib/libswiftCore.tbd")
        XCTAssertEqual(stub.frameworkName, "libswiftCore")

        let module = MXSDKManifestEntry(
            path: "System/Library/Frameworks/SwiftUI.framework/Modules/"
                + "SwiftUI.swiftmodule/arm64.swiftinterface"
        )
        XCTAssertTrue(module.isModule)
        XCTAssertTrue(module.isSwiftInterface)
        XCTAssertEqual(module.frameworkName, "SwiftUI")

        let modulemap = MXSDKManifestEntry(
            path: "usr/include/module.modulemap"
        )
        XCTAssertTrue(modulemap.isModule)
        XCTAssertNil(modulemap.frameworkName)
    }

    // MARK: - 对比

    func testCompareUpgradeAddRemoveAndChanged() {
        let old = manifest("旧", version: "17.5", lines: """
        System/Library/Frameworks/UIKit.framework/Headers/UIView.h\t4096\t\(hashA)
        System/Library/Frameworks/OldKit.framework/Headers/OldKit.h\t1024
        usr/include/stdio.h\t8192\t\(hashA)
        """)
        let new = manifest("新", version: "18.0", lines: """
        System/Library/Frameworks/UIKit.framework/Headers/UIView.h\t4608\t\(hashB)
        System/Library/Frameworks/UIKit.framework/Headers/UIGlass.h\t512
        System/Library/Frameworks/NewKit.framework/Headers/NewKit.h\t1024
        System/Library/Frameworks/NewKit.framework/Modules/NewKit.swiftmodule/arm64.swiftinterface\t3072
        usr/include/stdio.h\t8192\t\(hashA)
        """)
        let report = MXSDKVersionComparer.compare(old: old, new: new)
        XCTAssertEqual(report.direction, .upgrade)
        XCTAssertEqual(report.addedFrameworks, ["NewKit"])
        XCTAssertEqual(report.removedFrameworks, ["OldKit"])
        XCTAssertTrue(report.addedHeaders.contains {
            $0.hasSuffix("UIGlass.h")
        })
        XCTAssertTrue(report.removedHeaders.contains {
            $0.hasSuffix("OldKit.h")
        })
        XCTAssertEqual(report.addedModules.count, 1)
        XCTAssertTrue(report.removedModules.isEmpty)
        XCTAssertEqual(report.addedFileCount, 3)
        XCTAssertEqual(report.removedFileCount, 1)
        XCTAssertEqual(report.changedEntries.count, 1)
        XCTAssertEqual(report.changedEntries.first?.sizeDelta, 512)
        XCTAssertEqual(report.changedEntries.first?.hashChanged, true)
        XCTAssertEqual(report.unchangedCount, 1)
        XCTAssertTrue(report.sizesComplete)
        XCTAssertEqual(
            report.knownSizeDelta,
            new.knownByteCount - old.knownByteCount
        )
        // 有 swiftinterface，不报该警告；哈希不完整要报。
        XCTAssertFalse(report.warnings.contains(.noSwiftInterface))
        XCTAssertTrue(report.warnings.contains(.hashesIncomplete))
        XCTAssertFalse(report.warnings.contains(.missingSettings))
        XCTAssertTrue(report.hasAnyChange)
    }

    func testCompareDowngradeSameAndUnknownDirection() {
        let lines = "usr/include/a.h\t10"
        let downgrade = MXSDKVersionComparer.compare(
            old: manifest("a", version: "18.0", lines: lines),
            new: manifest("b", version: "17.5", lines: lines)
        )
        XCTAssertEqual(downgrade.direction, .downgrade)

        let same = MXSDKVersionComparer.compare(
            old: manifest("a", version: "17.5", lines: lines),
            new: manifest("b", version: "17.5", lines: lines)
        )
        XCTAssertEqual(same.direction, .same)
        XCTAssertFalse(same.hasAnyChange)
        XCTAssertEqual(same.unchangedCount, 1)

        let unknown = MXSDKVersionComparer.compare(
            old: manifest("a", version: nil, lines: lines),
            new: manifest("b", version: "17.5", lines: lines)
        )
        XCTAssertEqual(unknown.direction, .unknown)
        XCTAssertTrue(unknown.warnings.contains(.missingSettings))
    }

    func testHashOnlyChangeDetectedAndUnknownHashNotClaimed() {
        let old = manifest("a", version: nil, lines: """
        usr/include/a.h\t10\t\(hashA)
        usr/include/b.h\t10
        """)
        let new = manifest("b", version: nil, lines: """
        usr/include/a.h\t10\t\(hashB)
        usr/include/b.h\t10
        """)
        let report = MXSDKVersionComparer.compare(old: old, new: new)
        XCTAssertEqual(report.changedEntries.count, 1)
        XCTAssertEqual(report.changedEntries.first?.path, "usr/include/a.h")
        XCTAssertEqual(report.changedEntries.first?.sizeDelta, 0)
        XCTAssertEqual(report.changedEntries.first?.hashChanged, true)
        // b.h 没哈希：只能算清单层面未变化，并给出警告。
        XCTAssertEqual(report.unchangedCount, 1)
        XCTAssertTrue(report.warnings.contains(.hashesIncomplete))
        XCTAssertTrue(report.warnings.contains(.noSwiftInterface))
    }

    func testEmptyAndIncompleteWarnings() {
        let report = MXSDKVersionComparer.compare(
            old: MXSDKManifest(label: "空", entries: []),
            new: manifest("新", version: nil, lines: "usr/include/a.h")
        )
        XCTAssertTrue(report.warnings.contains(.emptyManifest))
        XCTAssertTrue(report.warnings.contains(.missingSettings))
        XCTAssertFalse(report.sizesComplete)
        XCTAssertEqual(report.addedFileCount, 1)
    }

    // MARK: - 报告

    func testMarkdownBilingualAndHonest() {
        let old = manifest("旧 SDK", version: "17.5", lines: """
        System/Library/Frameworks/OldKit.framework/Headers/OldKit.h\t1024
        """)
        let new = manifest("新 SDK", version: "18.0", lines: """
        System/Library/Frameworks/NewKit.framework/Headers/NewKit.h\t2048
        """)
        let report = MXSDKVersionComparer.compare(old: old, new: new)

        let zh = report.markdown(chinese: true)
        XCTAssertTrue(zh.contains("SDK 槽位版本对比"))
        XCTAssertTrue(zh.contains("不下载 SDK"))
        XCTAssertTrue(zh.contains("不是完整的 API diff"))
        XCTAssertTrue(zh.contains("NewKit"))
        XCTAssertTrue(zh.contains("OldKit"))
        XCTAssertTrue(zh.contains("17.5"))
        XCTAssertTrue(zh.contains("18.0"))
        XCTAssertTrue(zh.contains("注意事项"))

        let en = report.markdown(chinese: false)
        XCTAssertTrue(en.contains("SDK slot comparison"))
        XCTAssertTrue(en.contains("no SDK is downloaded"))
        XCTAssertTrue(en.contains("Added frameworks"))
        XCTAssertTrue(en.contains("Caveats"))

        XCTAssertTrue(report.summary(chinese: true).contains("升级"))
        XCTAssertTrue(report.summary(chinese: false).contains("Upgrade"))
    }

    func testMarkdownTruncatesLongLists() {
        let many = (0..<150).map {
            "usr/include/h\($0).h\t1"
        }.joined(separator: "\n")
        let report = MXSDKVersionComparer.compare(
            old: MXSDKManifest(label: "a", entries: []),
            new: MXSDKManifest.parse(label: "b", text: many)
        )
        let markdown = report.markdown(chinese: true, listLimit: 100)
        XCTAssertTrue(markdown.contains("另有 50 项未列出"))
        XCTAssertEqual(report.addedHeaders.count, 150)
    }
}
