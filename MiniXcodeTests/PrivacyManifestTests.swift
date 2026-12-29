import XCTest
@testable import MiniXcode

/// Necessary functional tests: PrivacyInfo.xcprivacy editor model
/// (official four-key parse/serialize round-trip, unknown keys
/// kept at top level and inside entries, data-type/purpose and
/// required-reason catalogs, tracking-domain format, duplicate
/// and required-field validation, tracking consistency, honest
/// warnings for unknown/SDK-only values, import/export bytes).
/// Build embedding into the IPA is intentionally not covered:
/// that is the build backend's job, not this file editor's.
final class PrivacyManifestTests: XCTestCase {

    // MARK: - 模板与往返

    func testTemplateHasFourKeysAndRoundTrips() throws {
        let document = MXPrivacyManifestDocument.template()
        XCTAssertFalse(document.tracking)
        XCTAssertTrue(document.trackingDomains.isEmpty)
        XCTAssertTrue(document.collectedDataTypes.isEmpty)
        XCTAssertTrue(document.accessedAPITypes.isEmpty)
        XCTAssertTrue(document.validationIssues().isEmpty)
        XCTAssertTrue(document.warnings().isEmpty)

        let text = document.serialized()
        for key in MXPrivacyManifestCatalog.topLevelKeys {
            XCTAssertTrue(text.contains("<key>\(key)</key>"), key)
        }
        let reparsed = try MXPrivacyManifestDocument.parse(text)
        XCTAssertEqual(reparsed, document)
        XCTAssertEqual(reparsed.serialized(), text)
        XCTAssertTrue(reparsed.missingTopLevelKeys.isEmpty)
    }

    func testParseRealisticFileAndKeepUnknownKeys() throws {
        var document = try MXPrivacyManifestDocument.parse("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>NSPrivacyTracking</key>
            <true/>
            <key>NSPrivacyTrackingDomains</key>
            <array>
                <string>tracking.example.com</string>
            </array>
            <key>NSPrivacyCollectedDataTypes</key>
            <array>
                <dict>
                    <key>NSPrivacyCollectedDataType</key>
                    <string>NSPrivacyCollectedDataTypeDeviceID</string>
                    <key>NSPrivacyCollectedDataTypeLinked</key>
                    <true/>
                    <key>NSPrivacyCollectedDataTypeTracking</key>
                    <true/>
                    <key>NSPrivacyCollectedDataTypePurposes</key>
                    <array>
                        <string>NSPrivacyCollectedDataTypePurposeThirdPartyAdvertising</string>
                        <string>NSPrivacyCollectedDataTypePurposeAnalytics</string>
                    </array>
                    <key>XCustomEntryKey</key>
                    <string>keep &amp; me</string>
                </dict>
            </array>
            <key>NSPrivacyAccessedAPITypes</key>
            <array>
                <dict>
                    <key>NSPrivacyAccessedAPIType</key>
                    <string>NSPrivacyAccessedAPICategoryUserDefaults</string>
                    <key>NSPrivacyAccessedAPITypeReasons</key>
                    <array>
                        <string>CA92.1</string>
                    </array>
                </dict>
            </array>
            <key>XCustomTopKey</key>
            <string>future</string>
        </dict>
        </plist>
        """)
        XCTAssertTrue(document.tracking)
        XCTAssertEqual(document.trackingDomains, ["tracking.example.com"])
        XCTAssertEqual(document.collectedDataTypes.count, 1)
        let entry = document.collectedDataTypes[0]
        XCTAssertEqual(
            entry.type, "NSPrivacyCollectedDataTypeDeviceID"
        )
        XCTAssertTrue(entry.linkedToIdentity)
        XCTAssertTrue(entry.usedForTracking)
        XCTAssertEqual(entry.purposes.count, 2)
        XCTAssertEqual(
            entry.extraValues["XCustomEntryKey"], .string("keep & me")
        )
        XCTAssertEqual(document.accessedAPITypes.count, 1)
        XCTAssertEqual(document.accessedAPITypes[0].reasons, ["CA92.1"])
        XCTAssertEqual(document.otherKeys, ["XCustomTopKey"])
        XCTAssertTrue(document.validationIssues().isEmpty)

        // 表单改动后未知键（顶层与条目内）原样保留。
        document.tracking = false
        document.trackingDomains = []
        document.collectedDataTypes[0].usedForTracking = false
        let reparsed = try MXPrivacyManifestDocument.parse(
            document.serialized()
        )
        XCTAssertEqual(
            reparsed.otherValues["XCustomTopKey"], .string("future")
        )
        XCTAssertEqual(
            reparsed.collectedDataTypes[0]
                .extraValues["XCustomEntryKey"],
            .string("keep & me")
        )
        XCTAssertEqual(reparsed, document)
    }

    func testMissingTopLevelKeysWarnAndSerializeFillsThem() throws {
        let document = try MXPrivacyManifestDocument.parse("""
        <plist version="1.0"><dict>
            <key>NSPrivacyTracking</key><false/>
        </dict></plist>
        """)
        XCTAssertEqual(
            Set(document.missingTopLevelKeys),
            [
                "NSPrivacyTrackingDomains",
                "NSPrivacyCollectedDataTypes",
                "NSPrivacyAccessedAPITypes",
            ]
        )
        // 缺键只提醒不拦保存，序列化自动补齐四键。
        XCTAssertTrue(document.validationIssues().isEmpty)
        XCTAssertTrue(document.warnings().contains {
            $0.contains("NSPrivacyTrackingDomains")
        })
        let reparsed = try MXPrivacyManifestDocument.parse(
            document.serialized()
        )
        XCTAssertTrue(reparsed.missingTopLevelKeys.isEmpty)
    }

    func testParseFailuresThrow() {
        XCTAssertThrowsError(
            try MXPrivacyManifestDocument.parse("not a plist")
        )
        XCTAssertThrowsError(try MXPrivacyManifestDocument.parse(""))
        XCTAssertThrowsError(try MXPrivacyManifestDocument.parse("""
        <plist version="1.0"><array><string>x</string></array></plist>
        """))
        // 顶层键类型错误。
        XCTAssertThrowsError(try MXPrivacyManifestDocument.parse("""
        <plist version="1.0"><dict>
            <key>NSPrivacyTracking</key><string>yes</string>
        </dict></plist>
        """))
        XCTAssertThrowsError(try MXPrivacyManifestDocument.parse("""
        <plist version="1.0"><dict>
            <key>NSPrivacyTrackingDomains</key><string>a.com</string>
        </dict></plist>
        """))
        // 数据类型条目缺必填字段（用途）。
        XCTAssertThrowsError(try MXPrivacyManifestDocument.parse("""
        <plist version="1.0"><dict>
            <key>NSPrivacyCollectedDataTypes</key>
            <array><dict>
                <key>NSPrivacyCollectedDataType</key>
                <string>NSPrivacyCollectedDataTypeUserID</string>
                <key>NSPrivacyCollectedDataTypeLinked</key><true/>
                <key>NSPrivacyCollectedDataTypeTracking</key><false/>
            </dict></array>
        </dict></plist>
        """))
        // Required Reason 条目缺理由数组。
        XCTAssertThrowsError(try MXPrivacyManifestDocument.parse("""
        <plist version="1.0"><dict>
            <key>NSPrivacyAccessedAPITypes</key>
            <array><dict>
                <key>NSPrivacyAccessedAPIType</key>
                <string>NSPrivacyAccessedAPICategoryDiskSpace</string>
            </dict></array>
        </dict></plist>
        """))
    }

    // MARK: - 目录完整性

    func testCatalogsAreUniqueAndComplete() {
        let types = MXPrivacyManifestCatalog.dataTypes
        XCTAssertEqual(Set(types.map { $0.value }).count, types.count)
        XCTAssertTrue(types.allSatisfy {
            $0.value.hasPrefix("NSPrivacyCollectedDataType")
                && !$0.chineseLabel.isEmpty
                && !$0.englishLabel.isEmpty
        })
        // 常见类型都在目录里。
        for suffix in [
            "Name", "EmailAddress", "PreciseLocation", "UserID",
            "DeviceID", "ProductInteraction", "CrashData",
            "PhotosorVideos", "OtherDataTypes",
        ] {
            XCTAssertNotNil(
                MXPrivacyManifestCatalog.dataType(
                    forValue: "NSPrivacyCollectedDataType" + suffix
                ),
                suffix
            )
        }
        XCTAssertFalse(
            MXPrivacyManifestCatalog.dataTypeGroups(chinese: true)
                .isEmpty
        )
        for group in MXPrivacyManifestCatalog
            .dataTypeGroups(chinese: false) {
            XCTAssertFalse(
                MXPrivacyManifestCatalog
                    .dataTypes(inGroup: group, chinese: false)
                    .isEmpty
            )
        }

        let purposes = MXPrivacyManifestCatalog.purposes
        XCTAssertEqual(purposes.count, 6)
        XCTAssertEqual(
            Set(purposes.map { $0.value }).count, purposes.count
        )
        XCTAssertNotNil(MXPrivacyManifestCatalog.purpose(
            forValue:
                "NSPrivacyCollectedDataTypePurposeAppFunctionality"
        ))

        // 官方五类 Required Reason API，理由代码类内唯一。
        let categories = MXPrivacyManifestCatalog.accessedAPICategories
        XCTAssertEqual(categories.count, 5)
        XCTAssertEqual(
            Set(categories.map { $0.value }),
            [
                "NSPrivacyAccessedAPICategoryFileTimestamp",
                "NSPrivacyAccessedAPICategorySystemBootTime",
                "NSPrivacyAccessedAPICategoryDiskSpace",
                "NSPrivacyAccessedAPICategoryActiveKeyboards",
                "NSPrivacyAccessedAPICategoryUserDefaults",
            ]
        )
        for category in categories {
            XCTAssertFalse(category.reasons.isEmpty, category.value)
            XCTAssertEqual(
                Set(category.reasons.map { $0.code }).count,
                category.reasons.count,
                category.value
            )
            XCTAssertFalse(category.exampleAPIs.isEmpty)
        }
        // 典型代码与 SDK-only 标记。
        let defaults = MXPrivacyManifestCatalog.accessedCategory(
            forValue: "NSPrivacyAccessedAPICategoryUserDefaults"
        )!
        XCTAssertEqual(
            defaults.reason(forCode: "CA92.1")?.isSDKOnly, false
        )
        XCTAssertEqual(
            defaults.reason(forCode: "C56D.1")?.isSDKOnly, true
        )
        let timestamps = MXPrivacyManifestCatalog.accessedCategory(
            forValue: "NSPrivacyAccessedAPICategoryFileTimestamp"
        )!
        XCTAssertEqual(
            timestamps.reason(forCode: "0A2A.1")?.isSDKOnly, true
        )
        XCTAssertNotNil(timestamps.reason(forCode: "C617.1"))
    }

    // MARK: - 编辑助手

    func testEditingHelpersDeduplicate() {
        var document = MXPrivacyManifestDocument.template()

        XCTAssertNil(document.addTrackingDomain(" Example.COM "))
        XCTAssertEqual(document.trackingDomains, ["example.com"])
        XCTAssertNotNil(document.addTrackingDomain("example.com"))
        XCTAssertNotNil(
            document.addTrackingDomain("https://bad.example.com/x")
        )
        document.removeTrackingDomain("EXAMPLE.com")
        XCTAssertTrue(document.trackingDomains.isEmpty)

        XCTAssertTrue(document.addCollectedDataType(
            "NSPrivacyCollectedDataTypeEmailAddress"
        ))
        XCTAssertFalse(document.addCollectedDataType(
            "NSPrivacyCollectedDataTypeEmailAddress"
        ))
        let entryID = document.collectedDataTypes[0].entryID
        document.togglePurpose(
            entryID: entryID,
            purpose: "NSPrivacyCollectedDataTypePurposeAppFunctionality"
        )
        document.togglePurpose(
            entryID: entryID,
            purpose: "NSPrivacyCollectedDataTypePurposeAnalytics"
        )
        XCTAssertEqual(document.collectedDataTypes[0].purposes.count, 2)
        document.togglePurpose(
            entryID: entryID,
            purpose: "NSPrivacyCollectedDataTypePurposeAnalytics"
        )
        XCTAssertEqual(
            document.collectedDataTypes[0].purposes,
            ["NSPrivacyCollectedDataTypePurposeAppFunctionality"]
        )
        document.removeCollectedDataType(id: entryID)
        XCTAssertTrue(document.collectedDataTypes.isEmpty)

        XCTAssertTrue(document.addAccessedCategory(
            "NSPrivacyAccessedAPICategoryUserDefaults"
        ))
        XCTAssertFalse(document.addAccessedCategory(
            "NSPrivacyAccessedAPICategoryUserDefaults"
        ))
        document.toggleReason(
            category: "NSPrivacyAccessedAPICategoryUserDefaults",
            reason: "CA92.1"
        )
        XCTAssertEqual(document.accessedAPITypes[0].reasons, ["CA92.1"])
        // 未开启的类别切换理由会先开启。
        document.toggleReason(
            category: "NSPrivacyAccessedAPICategoryDiskSpace",
            reason: "E174.1"
        )
        XCTAssertEqual(
            document.accessedEntry(
                forCategory: "NSPrivacyAccessedAPICategoryDiskSpace"
            )?.reasons,
            ["E174.1"]
        )
        document.removeAccessedCategory(
            "NSPrivacyAccessedAPICategoryDiskSpace"
        )
        XCTAssertNil(document.accessedEntry(
            forCategory: "NSPrivacyAccessedAPICategoryDiskSpace"
        ))
    }

    // MARK: - 域名格式

    func testTrackingDomainValidation() {
        for valid in [
            "example.com", "tracking.example.com",
            "a-b.example.co.uk", "xn--fsq.example.com",
            "example.xn--fiqs8s",
        ] {
            XCTAssertTrue(
                MXPrivacyManifestDocument
                    .isValidTrackingDomain(valid),
                valid
            )
        }
        for invalid in [
            "", "localhost", "https://example.com",
            "example.com/path", "example.com:8080",
            "*.example.com", "exam_ple.com", "example..com",
            "-example.com", "example-.com", ".example.com",
            "example.com.", "1.2.3.4", "exam ple.com",
            "example.c", "例子.com",
        ] {
            XCTAssertFalse(
                MXPrivacyManifestDocument
                    .isValidTrackingDomain(invalid),
                invalid
            )
        }
    }

    // MARK: - 校验

    func testValidationCatchesTrackingInconsistency() {
        var document = MXPrivacyManifestDocument.template()
        document.tracking = true
        XCTAssertTrue(document.validationIssues().contains {
            $0.contains("追踪域名为空")
        })
        document.trackingDomains = ["tracking.example.com"]
        XCTAssertTrue(document.validationIssues().isEmpty)

        document.tracking = false
        XCTAssertTrue(document.validationIssues().contains {
            $0.contains("还留着追踪域名")
        })

        // 数据类型标追踪但总开关关。
        document.trackingDomains = []
        document.collectedDataTypes = [
            MXPrivacyCollectedDataEntry(
                type: "NSPrivacyCollectedDataTypeDeviceID",
                usedForTracking: true,
                purposes: [
                    "NSPrivacyCollectedDataTypePurposeAnalytics",
                ]
            ),
        ]
        XCTAssertTrue(document.validationIssues().contains {
            $0.contains("NSPrivacyTracking")
        })
        // 英文版同样有问题（双语校验）。
        XCTAssertFalse(
            document.validationIssues(chinese: false).isEmpty
        )
    }

    func testValidationCatchesDuplicatesAndMissingRequired() {
        var document = MXPrivacyManifestDocument.template()
        document.tracking = true
        document.trackingDomains = [
            "tracking.example.com", "TRACKING.example.com",
            "https://bad.example.com",
        ]
        document.collectedDataTypes = [
            MXPrivacyCollectedDataEntry(
                type: "NSPrivacyCollectedDataTypeUserID"
            ),
            MXPrivacyCollectedDataEntry(
                type: "NSPrivacyCollectedDataTypeUserID",
                purposes: [
                    "NSPrivacyCollectedDataTypePurposeAnalytics",
                    "NSPrivacyCollectedDataTypePurposeAnalytics",
                ]
            ),
        ]
        document.accessedAPITypes = [
            MXPrivacyAccessedAPIEntry(
                category: "NSPrivacyAccessedAPICategoryUserDefaults"
            ),
            MXPrivacyAccessedAPIEntry(
                category: "NSPrivacyAccessedAPICategoryUserDefaults",
                reasons: ["CA92.1", "CA92.1"]
            ),
        ]
        let issues = document.validationIssues()
        XCTAssertTrue(issues.contains { $0.contains("重复") },
                      "\(issues)")
        XCTAssertTrue(issues.contains { $0.contains("格式不对") },
                      "\(issues)")
        XCTAssertTrue(issues.contains { $0.contains("还没选用途") },
                      "\(issues)")
        XCTAssertTrue(issues.contains { $0.contains("还没选") },
                      "\(issues)")
        // 重复声明：数据类型与类别各一条。
        XCTAssertEqual(
            issues.filter { $0.contains("重复声明") }.count, 2,
            "\(issues)"
        )

        // 修好后通过。
        document.trackingDomains = ["tracking.example.com"]
        document.collectedDataTypes = [
            MXPrivacyCollectedDataEntry(
                type: "NSPrivacyCollectedDataTypeUserID",
                linkedToIdentity: true,
                usedForTracking: true,
                purposes: [
                    "NSPrivacyCollectedDataTypePurposeAnalytics",
                ]
            ),
        ]
        document.accessedAPITypes = [
            MXPrivacyAccessedAPIEntry(
                category: "NSPrivacyAccessedAPICategoryUserDefaults",
                reasons: ["CA92.1"]
            ),
        ]
        XCTAssertTrue(document.validationIssues().isEmpty)
    }

    // MARK: - 提醒（未知值 / SDK-only 不拦保存）

    func testWarningsForUnknownAndSDKOnlyValues() {
        var document = MXPrivacyManifestDocument.template()
        document.collectedDataTypes = [
            MXPrivacyCollectedDataEntry(
                type: "NSPrivacyCollectedDataTypeFutureThing",
                purposes: ["NSPrivacyCollectedDataTypePurposeFuture"]
            ),
        ]
        document.accessedAPITypes = [
            MXPrivacyAccessedAPIEntry(
                category: "NSPrivacyAccessedAPICategoryUserDefaults",
                reasons: ["C56D.1", "ZZZZ.9"]
            ),
            MXPrivacyAccessedAPIEntry(
                category: "NSPrivacyAccessedAPICategoryFuture",
                reasons: ["AAAA.1"]
            ),
        ]
        // 未知值与 SDK-only 只提醒，不算硬问题、不删除。
        XCTAssertTrue(document.validationIssues().isEmpty)
        let warnings = document.warnings()
        XCTAssertTrue(warnings.contains {
            $0.contains("NSPrivacyCollectedDataTypeFutureThing")
        }, "\(warnings)")
        XCTAssertTrue(warnings.contains {
            $0.contains("NSPrivacyCollectedDataTypePurposeFuture")
        }, "\(warnings)")
        XCTAssertTrue(warnings.contains {
            $0.contains("C56D.1") && $0.contains("SDK")
        }, "\(warnings)")
        XCTAssertTrue(warnings.contains { $0.contains("ZZZZ.9") },
                      "\(warnings)")
        XCTAssertTrue(warnings.contains {
            $0.contains("NSPrivacyAccessedAPICategoryFuture")
        }, "\(warnings)")
        // 英文提醒同样产出。
        XCTAssertFalse(document.warnings(chinese: false).isEmpty)

        // 往返后未知值原样保留。
        let reparsed = try? MXPrivacyManifestDocument.parse(
            document.serialized()
        )
        XCTAssertEqual(reparsed, document)
    }

    func testWarningWhenTrackingButNoDataTypeMarked() {
        var document = MXPrivacyManifestDocument.template()
        document.tracking = true
        document.trackingDomains = ["tracking.example.com"]
        XCTAssertTrue(document.validationIssues().isEmpty)
        XCTAssertTrue(document.warnings().contains {
            $0.contains("没有数据类型标为用于追踪")
        })
    }

    // MARK: - 导入导出

    func testImportExportDataRoundTrip() throws {
        var document = MXPrivacyManifestDocument.template()
        document.addCollectedDataType(
            "NSPrivacyCollectedDataTypeCrashData"
        )
        let entryID = document.collectedDataTypes[0].entryID
        document.togglePurpose(
            entryID: entryID,
            purpose: "NSPrivacyCollectedDataTypePurposeAnalytics"
        )
        document.toggleReason(
            category: "NSPrivacyAccessedAPICategorySystemBootTime",
            reason: "35F9.1"
        )
        XCTAssertTrue(document.validationIssues().isEmpty)

        let data = document.exportData()
        let imported = try MXPrivacyManifestDocument.parse(data)
        XCTAssertEqual(imported, document)
        XCTAssertEqual(imported.exportData(), data)

        XCTAssertEqual(
            MXPrivacyManifestCatalog.fileName, "PrivacyInfo.xcprivacy"
        )
        XCTAssertTrue(MXPrivacyManifestCatalog
            .isPrivacyManifestFileName("PrivacyInfo.xcprivacy"))
        XCTAssertFalse(MXPrivacyManifestCatalog
            .isPrivacyManifestFileName("privacyinfo.xcprivacy"))
        XCTAssertFalse(MXPrivacyManifestCatalog
            .isPrivacyManifestFileName("PrivacyInfo.plist"))
    }
}
