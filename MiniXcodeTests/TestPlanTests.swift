import XCTest
@testable import MiniXcode

/// Test Plan (.xctestplan) 编辑器测试：官方 JSON 子集
/// 解析/生成往返、未知字段原样保留、校验（sanitizer
/// 冲突/超时/重复/语言地区/环境变量/标识）、Shared 与
/// configuration 合并、与已发现用例的映射与过期条目、
/// 新建默认计划与编辑小操作。全部走 MXTestPlan 纯逻辑，
/// 本地不能真跑这一点不在测试里假装。
final class TestPlanTests: XCTestCase {

    private let sampleJSON = """
    {
      "configurations" : [
        {
          "id" : "1D354D3E-7B86-4201-A441-6D23AF535802",
          "name" : "Chinese",
          "options" : {
            "language" : "zh-Hans",
            "region" : "CN",
            "addressSanitizerEnabled" : true
          }
        },
        {
          "id" : "2D354D3E-7B86-4201-A441-6D23AF535803",
          "name" : "English Random",
          "options" : {
            "language" : "en",
            "region" : "US",
            "testExecutionOrdering" : "random"
          }
        }
      ],
      "defaultOptions" : {
        "codeCoverage" : true,
        "codeCoverageTargets" : [
          {
            "containerPath" : "container:Demo.xcodeproj",
            "identifier" : "ABC123",
            "name" : "Demo",
            "productType" : "com.apple.product-type.application"
          }
        ],
        "commandLineArgumentEntries" : [
          { "argument" : "-UITesting" },
          { "argument" : "-Slow", "enabled" : false }
        ],
        "environmentVariableEntries" : [
          { "key" : "API_URL", "value" : "https://example.com" },
          { "key" : "OFF", "value" : "1", "enabled" : false }
        ],
        "maximumTestRepetitions" : 3,
        "targetForVariableExpansion" : {
          "containerPath" : "container:Demo.xcodeproj",
          "name" : "Demo"
        },
        "testRepetitionMode" : "retryOnFailure",
        "testTimeoutsEnabled" : true,
        "defaultTestExecutionTimeAllowance" : 120,
        "maximumTestExecutionTimeAllowance" : 600,
        "preferredScreenCaptureFormat" : "screenshot",
        "systemAttachmentLifetime" : "deleteOnSuccess",
        "userAttachmentLifetime" : "keepAlways"
      },
      "testTargets" : [
        {
          "parallelizable" : true,
          "skippedTests" : [ "DemoTests/testSlow()" ],
          "target" : {
            "containerPath" : "container:Demo.xcodeproj",
            "identifier" : "DEF456",
            "name" : "DemoTests"
          }
        }
      ],
      "version" : 1
    }
    """

    private func codes(_ plan: MXTestPlan) -> Set<String> {
        Set(MXTestPlanValidator.validate(plan).map(\.code))
    }

    private func discovered(
        _ suite: String, _ name: String, path: String
    ) -> DiscoveredTestCase {
        DiscoveredTestCase(
            suiteName: suite, name: name, filePath: path,
            line: 1, framework: .xctest
        )
    }

    // MARK: 解析 / 生成

    func testParseSampleFields() throws {
        let plan = try MXTestPlanCodec.parse(text: sampleJSON)
        XCTAssertEqual(plan.version, 1)
        XCTAssertEqual(plan.configurations.count, 2)
        XCTAssertEqual(plan.configurations[0].name, "Chinese")
        XCTAssertEqual(
            plan.configurations[0].options.language, "zh-Hans"
        )
        XCTAssertEqual(
            plan.configurations[0].options
                .addressSanitizerEnabled, true
        )
        XCTAssertEqual(
            plan.configurations[1].options.testExecutionOrdering,
            .random
        )
        XCTAssertEqual(plan.defaultOptions.codeCoverage, true)
        XCTAssertEqual(
            plan.defaultOptions.codeCoverageTargets?.first?.name,
            "Demo"
        )
        XCTAssertEqual(
            plan.defaultOptions.enabledArguments, ["-UITesting"]
        )
        XCTAssertEqual(
            plan.defaultOptions.enabledEnvironment,
            ["API_URL": "https://example.com"]
        )
        XCTAssertEqual(
            plan.defaultOptions.testRepetitionMode, .retryOnFailure
        )
        XCTAssertEqual(plan.defaultOptions.maximumTestRepetitions, 3)
        XCTAssertEqual(
            plan.defaultOptions.defaultTestExecutionTimeAllowance,
            120
        )
        XCTAssertEqual(
            plan.defaultOptions.systemAttachmentLifetime,
            .deleteOnSuccess
        )
        XCTAssertEqual(plan.testTargets.first?.target.name, "DemoTests")
        XCTAssertEqual(
            plan.testTargets.first?.target.identifier, "DEF456"
        )
        XCTAssertEqual(
            plan.testTargets.first?.skippedTests,
            ["DemoTests/testSlow()"]
        )
        XCTAssertTrue(plan.preservedUnknownKeys.isEmpty)
    }

    func testRoundTripPreservesPlan() throws {
        let plan = try MXTestPlanCodec.parse(text: sampleJSON)
        let text = try MXTestPlanCodec.jsonText(for: plan)
        let reparsed = try MXTestPlanCodec.parse(text: text)
        XCTAssertEqual(reparsed, plan)
        // 斜杠不转义、version 是整数形态。
        XCTAssertTrue(text.contains("\"version\" : 1"))
        XCTAssertFalse(text.contains("\\/"))
    }

    func testUnknownFieldsPreservedVerbatim() throws {
        let json = """
        {
          "version": 1,
          "futureTopLevel": {"nested": [1, 2.5, true, null]},
          "configurations": [{
            "id": "1D354D3E-7B86-4201-A441-6D23AF535802",
            "name": "Configuration 1",
            "options": {"simulatedLocation": "London",
                        "diagnosticCollectionPolicy": "always"}
          }],
          "defaultOptions": {"brandNewOption": "x"},
          "testTargets": [{
            "target": {"name": "DemoTests",
                       "containerPath": "container:Demo.xcodeproj",
                       "identifier": "ABC"},
            "futureTargetField": 42
          }]
        }
        """
        let plan = try MXTestPlanCodec.parse(text: json)
        XCTAssertEqual(
            Set(plan.preservedUnknownKeys),
            [
                "futureTopLevel", "simulatedLocation",
                "diagnosticCollectionPolicy", "brandNewOption",
                "futureTargetField",
            ]
        )
        let text = try MXTestPlanCodec.jsonText(for: plan)
        let reparsed = try MXTestPlanCodec.parse(text: text)
        XCTAssertEqual(reparsed, plan)
        XCTAssertTrue(text.contains("simulatedLocation"))
        XCTAssertTrue(codes(plan).contains("preservedUnknownFields"))
    }

    func testUnknownEnumValuesPreserved() throws {
        let json = """
        {"version":1,
         "configurations":[{"id":"1D354D3E-7B86-4201-A441-6D23AF535802",
           "name":"C","options":{}}],
         "defaultOptions":{"testExecutionOrdering":"seededRandom",
           "testRepetitionMode":"untilSuccess"},
         "testTargets":[{"target":{"name":"T",
           "containerPath":"container:D.xcodeproj",
           "identifier":"A"}}]}
        """
        let plan = try MXTestPlanCodec.parse(text: json)
        XCTAssertEqual(
            plan.defaultOptions.testExecutionOrdering,
            .unknown("seededRandom")
        )
        let reparsed = try MXTestPlanCodec.parse(
            text: MXTestPlanCodec.jsonText(for: plan)
        )
        XCTAssertEqual(reparsed, plan)
        XCTAssertTrue(codes(plan).contains("unknownOrdering"))
        XCTAssertTrue(codes(plan).contains("unknownRepetitionMode"))
    }

    func testParseErrorsAreHonest() {
        XCTAssertThrowsError(try MXTestPlanCodec.parse(text: "  ")) {
            XCTAssertEqual($0 as? MXTestPlanError, .empty)
        }
        XCTAssertThrowsError(
            try MXTestPlanCodec.parse(text: "[1,2]")
        ) {
            XCTAssertEqual($0 as? MXTestPlanError, .notObject)
        }
        XCTAssertThrowsError(
            try MXTestPlanCodec.parse(text: "{oops")
        ) { error in
            guard case .notJSON = error as? MXTestPlanError else {
                return XCTFail("expected notJSON, got \(error)")
            }
        }
        XCTAssertThrowsError(
            try MXTestPlanCodec.parse(
                text: "{\"configurations\": \"nope\"}"
            )
        ) { error in
            guard case .invalidField(let detail) =
                error as? MXTestPlanError else {
                return XCTFail("expected invalidField, got \(error)")
            }
            XCTAssertTrue(detail.contains("configurations"))
        }
    }

    func testMissingSectionsParseButValidate() throws {
        let plan = try MXTestPlanCodec.parse(text: "{}")
        XCTAssertNil(plan.version)
        let found = codes(plan)
        XCTAssertTrue(found.contains("missingVersion"))
        XCTAssertTrue(found.contains("noConfigurations"))
        XCTAssertTrue(found.contains("noTestTargets"))
        // 导出补 version 1。
        let text = try MXTestPlanCodec.jsonText(for: plan)
        XCTAssertTrue(text.contains("\"version\" : 1"))
    }

    // MARK: 合并

    func testEffectiveOptionsMerge() throws {
        let plan = try MXTestPlanCodec.parse(text: sampleJSON)
        let chinese = try XCTUnwrap(plan.configurations.first)
        let effective = plan.effectiveOptions(for: chinese)
        // 配置自己的覆盖 Shared，Shared 的其余字段保留。
        XCTAssertEqual(effective.language, "zh-Hans")
        XCTAssertEqual(effective.region, "CN")
        XCTAssertEqual(effective.codeCoverage, true)
        XCTAssertEqual(effective.addressSanitizerEnabled, true)
        XCTAssertEqual(effective.maximumTestRepetitions, 3)
    }

    func testMergeEnvironmentAndArguments() {
        var shared = MXTestPlanOptions()
        shared.environmentVariableEntries = [
            MXTestPlanEnvironmentEntry(key: "A", value: "1"),
            MXTestPlanEnvironmentEntry(key: "B", value: "2"),
        ]
        shared.commandLineArgumentEntries = [
            MXTestPlanArgumentEntry(argument: "-Shared")
        ]
        var override = MXTestPlanOptions()
        override.environmentVariableEntries = [
            MXTestPlanEnvironmentEntry(key: "B", value: "override"),
            MXTestPlanEnvironmentEntry(key: "C", value: "3"),
        ]
        override.commandLineArgumentEntries = [
            MXTestPlanArgumentEntry(argument: "-Config")
        ]
        let merged = shared.merged(with: override)
        XCTAssertEqual(
            merged.enabledEnvironment,
            ["A": "1", "B": "override", "C": "3"]
        )
        XCTAssertEqual(
            merged.enabledArguments, ["-Shared", "-Config"]
        )
    }

    // MARK: 校验

    func testSanitizerConflictThroughShared() {
        var plan = MXTestPlanDiscovery.makeDefaultPlan(
            projectName: "Demo", discovered: []
        )
        plan.defaultOptions.addressSanitizerEnabled = true
        plan.configurations[0].options.threadSanitizerEnabled = true
        XCTAssertTrue(codes(plan).contains("asanAndTsan"))
        // 拆开就没事。
        plan.configurations[0].options.threadSanitizerEnabled = false
        XCTAssertFalse(codes(plan).contains("asanAndTsan"))
    }

    func testTimeoutAndRepetitionValidation() {
        var plan = MXTestPlanDiscovery.makeDefaultPlan(
            projectName: "Demo", discovered: []
        )
        plan.defaultOptions.defaultTestExecutionTimeAllowance = 30
        plan.defaultOptions.maximumTestExecutionTimeAllowance = 10
        plan.defaultOptions.maximumTestRepetitions = 0
        let found = codes(plan)
        XCTAssertTrue(found.contains("allowanceRoundsUp"))
        XCTAssertTrue(found.contains("allowanceWithoutTimeouts"))
        XCTAssertTrue(
            found.contains("defaultAllowanceExceedsMaximum")
        )
        XCTAssertTrue(found.contains("invalidRepetitions"))

        plan.defaultOptions.testTimeoutsEnabled = true
        plan.defaultOptions.defaultTestExecutionTimeAllowance = 120
        plan.defaultOptions.maximumTestExecutionTimeAllowance = 600
        plan.defaultOptions.maximumTestRepetitions = 3
        let after = codes(plan)
        XCTAssertTrue(after.contains("repetitionsWithoutMode"))
        XCTAssertFalse(after.contains("allowanceWithoutTimeouts"))
    }

    func testLanguageRegionEnvironmentValidation() {
        var plan = MXTestPlanDiscovery.makeDefaultPlan(
            projectName: "Demo", discovered: []
        )
        plan.defaultOptions.language = "not a language!"
        plan.defaultOptions.region = "usa"
        plan.defaultOptions.environmentVariableEntries = [
            MXTestPlanEnvironmentEntry(key: "1BAD", value: "x"),
            MXTestPlanEnvironmentEntry(key: "GOOD", value: "1"),
            MXTestPlanEnvironmentEntry(key: "GOOD", value: "2"),
        ]
        plan.defaultOptions.commandLineArgumentEntries = [
            MXTestPlanArgumentEntry(argument: " "),
            MXTestPlanArgumentEntry(argument: "-A"),
            MXTestPlanArgumentEntry(argument: "-A"),
        ]
        let found = codes(plan)
        XCTAssertTrue(found.contains("invalidLanguage"))
        XCTAssertTrue(found.contains("invalidRegion"))
        XCTAssertTrue(found.contains("invalidEnvironmentKey"))
        XCTAssertTrue(found.contains("duplicateEnvironmentKey"))
        XCTAssertTrue(found.contains("emptyArgument"))
        XCTAssertTrue(found.contains("duplicateArgument"))
        XCTAssertTrue(MXTestPlanValidator.isValidLanguage("zh-Hans"))
        XCTAssertTrue(MXTestPlanValidator.isValidLanguage("en"))
        XCTAssertTrue(MXTestPlanValidator.isValidRegion("CN"))
        XCTAssertFalse(MXTestPlanValidator.isValidRegion("cn"))
    }

    func testTargetAndIdentifierValidation() {
        var plan = MXTestPlan(
            configurations: [
                MXTestPlanConfiguration(name: "C"),
                MXTestPlanConfiguration(name: "C"),
            ],
            testTargets: [
                MXTestPlanTestTarget(
                    target: MXTestPlanTargetRef(name: "DemoTests"),
                    selectedTests: [
                        "Suite/testA()", "Suite/testA", "bad identifier",
                    ],
                    skippedTests: ["Suite/testA()"]
                ),
                MXTestPlanTestTarget(
                    target: MXTestPlanTargetRef(name: "demotests")
                ),
            ]
        )
        let found = codes(plan)
        XCTAssertTrue(found.contains("duplicateConfigurationName"))
        XCTAssertTrue(found.contains("duplicateTarget"))
        XCTAssertTrue(found.contains("missingTargetIdentifier"))
        XCTAssertTrue(found.contains("missingContainerPath"))
        XCTAssertTrue(found.contains("duplicateTestIdentifier"))
        XCTAssertTrue(found.contains("malformedTestIdentifier"))
        XCTAssertTrue(found.contains("selectedAndSkipped"))
        plan.configurations[1].name = "Other"
        XCTAssertFalse(codes(plan).contains("duplicateConfigurationName"))
    }

    func testSamplePlanHasNoErrors() throws {
        let plan = try MXTestPlanCodec.parse(text: sampleJSON)
        let errors = MXTestPlanValidator.validate(plan)
            .filter { $0.severity == .error }
        XCTAssertTrue(errors.isEmpty, "\(errors)")
    }

    // MARK: 映射

    func testMappingSingleTarget() throws {
        let plan = try MXTestPlanCodec.parse(text: sampleJSON)
        let tests = [
            discovered("DemoTests", "testFast",
                       path: "Tests/DemoTests.swift"),
            discovered("DemoTests", "testSlow",
                       path: "Tests/DemoTests.swift"),
        ]
        let report = MXTestPlanMapping.map(
            plan: plan, discovered: tests
        )
        XCTAssertEqual(report.includedCount, 1)
        XCTAssertEqual(report.skippedCount, 1)
        XCTAssertEqual(report.staleCount, 0)
        XCTAssertTrue(report.unassigned.isEmpty)
        XCTAssertEqual(
            report.targets.first?.included.first?.name, "testFast"
        )
    }

    func testMappingSelectedSuiteAndStale() {
        let plan = MXTestPlan(
            configurations: [MXTestPlanConfiguration(name: "C")],
            testTargets: [
                MXTestPlanTestTarget(
                    target: MXTestPlanTargetRef(
                        name: "DemoTests",
                        containerPath: "container:Demo.xcodeproj",
                        identifier: "A"
                    ),
                    selectedTests: ["MathTests", "GhostTests/testGone()"],
                    skippedTests: ["MathTests/testSkip()"]
                )
            ]
        )
        let tests = [
            discovered("MathTests", "testAdd",
                       path: "DemoTests/MathTests.swift"),
            discovered("MathTests", "testSkip",
                       path: "DemoTests/MathTests.swift"),
            discovered("OtherTests", "testOther",
                       path: "DemoTests/OtherTests.swift"),
        ]
        let report = MXTestPlanMapping.map(
            plan: plan, discovered: tests
        )
        XCTAssertEqual(report.includedCount, 1)
        // testSkip 被跳过 + testOther 未被选中。
        XCTAssertEqual(report.skippedCount, 2)
        XCTAssertEqual(
            report.targets.first?.staleSelected,
            ["GhostTests/testGone()"]
        )
        let issues = MXTestPlanValidator.validate(
            plan, discovered: tests
        )
        XCTAssertTrue(issues.contains { $0.code == "staleSelected" })
    }

    func testMappingMultipleTargetsByPath() {
        let plan = MXTestPlan(
            configurations: [MXTestPlanConfiguration(name: "C")],
            testTargets: [
                MXTestPlanTestTarget(target: MXTestPlanTargetRef(
                    name: "DemoTests",
                    containerPath: "container:Demo.xcodeproj",
                    identifier: "A"
                )),
                MXTestPlanTestTarget(target: MXTestPlanTargetRef(
                    name: "DemoUITests",
                    containerPath: "container:Demo.xcodeproj",
                    identifier: "B"
                )),
            ]
        )
        let tests = [
            discovered("Unit", "testA",
                       path: "DemoTests/Unit.swift"),
            discovered("UI", "testB",
                       path: "DemoUITests/UI.swift"),
            discovered("Loose", "testC", path: "Loose.swift"),
        ]
        let report = MXTestPlanMapping.map(
            plan: plan, discovered: tests
        )
        XCTAssertEqual(report.includedCount, 2)
        XCTAssertEqual(report.unassigned.map(\.name), ["testC"])
        XCTAssertEqual(
            MXTestPlanDiscovery.inferredTargetName(for: tests[1]),
            "DemoUITests"
        )
        XCTAssertNil(
            MXTestPlanDiscovery.inferredTargetName(for: tests[2])
        )
    }

    func testToggleSkippedAndPruneStale() {
        var plan = MXTestPlan(
            configurations: [MXTestPlanConfiguration(name: "C")],
            testTargets: [
                MXTestPlanTestTarget(
                    target: MXTestPlanTargetRef(name: "DemoTests"),
                    skippedTests: ["Ghost/testGone()"]
                )
            ]
        )
        let test = discovered(
            "DemoTests", "testA", path: "DemoTests/A.swift"
        )
        XCTAssertEqual(
            plan.toggleSkipped(test, targetName: "DemoTests"), true
        )
        XCTAssertEqual(
            plan.testTargets[0].skippedTests,
            ["Ghost/testGone()", "DemoTests/testA()"]
        )
        XCTAssertEqual(
            plan.toggleSkipped(test, targetName: "DemoTests"), false
        )
        XCTAssertEqual(
            plan.testTargets[0].skippedTests, ["Ghost/testGone()"]
        )
        XCTAssertNil(
            plan.toggleSkipped(test, targetName: "Nope")
        )
        XCTAssertEqual(plan.pruneStaleIdentifiers(discovered: [test]), 1)
        XCTAssertNil(plan.testTargets[0].skippedTests)
    }

    // MARK: 新建 / 发现 / 编辑操作

    func testMakeDefaultPlanFromDiscovered() {
        let tests = [
            discovered("Unit", "testA", path: "DemoTests/Unit.swift"),
            discovered("UI", "testB", path: "DemoUITests/UI.swift"),
            discovered("Loose", "testC", path: "Loose.swift"),
        ]
        let plan = MXTestPlanDiscovery.makeDefaultPlan(
            projectName: "Demo", discovered: tests
        )
        XCTAssertEqual(
            plan.testTargets.map(\.target.name),
            ["DemoTests", "DemoUITests"]
        )
        XCTAssertEqual(plan.configurations.count, 1)
        XCTAssertNil(plan.testTargets[0].selectedTests)
        XCTAssertEqual(
            plan.defaultOptions.targetForVariableExpansion?.name,
            "Demo"
        )
        // 没有 identifier 是诚实的，校验要警告。
        XCTAssertTrue(codes(plan).contains("missingTargetIdentifier"))

        let empty = MXTestPlanDiscovery.makeDefaultPlan(
            projectName: "Demo", discovered: []
        )
        XCTAssertEqual(empty.testTargets.count, 1)
        XCTAssertTrue(
            empty.testTargets[0].target.name.hasSuffix("Tests")
        )
    }

    func testDiscoveryInProjectFiles() {
        let files = [
            ProjectFileSnapshot(path: "Demo.xctestplan",
                                content: sampleJSON),
            ProjectFileSnapshot(path: "Broken.xctestplan",
                                content: "{nope"),
            ProjectFileSnapshot(path: "App.swift", content: ""),
        ]
        let candidates = MXTestPlanDiscovery.find(in: files)
        XCTAssertEqual(candidates.count, 2)
        XCTAssertNotNil(
            candidates.first { $0.path == "Broken.xctestplan" }?
                .errorMessage
        )
        XCTAssertEqual(
            candidates.first { $0.path == "Demo.xctestplan" }?
                .plan?.testTargets.count, 1
        )
        XCTAssertTrue(MXTestPlanCodec.isTestPlanPath("A.XCTESTPLAN"))
        XCTAssertFalse(MXTestPlanCodec.isTestPlanPath("A.json"))
        XCTAssertEqual(
            MXTestPlanCodec.suggestedFileName(projectName: "My/App"),
            "My-App.xctestplan"
        )
    }

    func testConfigurationEditingOperations() {
        var plan = MXTestPlanDiscovery.makeDefaultPlan(
            projectName: "Demo", discovered: []
        )
        let firstID = plan.configurations[0].id
        // 最后一个不能删。
        XCTAssertFalse(plan.removeConfiguration(id: firstID))
        let addedID = plan.addConfiguration()
        XCTAssertEqual(plan.configurations.count, 2)
        XCTAssertNotEqual(
            plan.configurations[0].name, plan.configurations[1].name
        )
        let copyID = plan.duplicateConfiguration(id: addedID)
        XCTAssertNotNil(copyID)
        XCTAssertEqual(plan.configurations.count, 3)
        XCTAssertTrue(plan.removeConfiguration(id: addedID))
        XCTAssertEqual(plan.configurations.count, 2)
        XCTAssertNil(plan.duplicateConfiguration(id: "missing"))
    }

    func testTextReportMentionsHonestBoundary() throws {
        let plan = try MXTestPlanCodec.parse(text: sampleJSON)
        let zh = plan.textReport(chinese: true, discovered: [])
        XCTAssertTrue(zh.contains("不能真跑"))
        XCTAssertTrue(zh.contains("Chinese"))
        let en = plan.textReport(chinese: false)
        XCTAssertTrue(en.contains("cannot run locally"))
    }
}
