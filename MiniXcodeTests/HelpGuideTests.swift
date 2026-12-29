import XCTest
@testable import MiniXcode

/// 内置帮助文档 / 首次引导的功能测试。
/// 守卫：文章 id 唯一、双语完整、搜索双语都命中且排序稳定、
/// 引导步骤引用的帮助文章存在、完成版本持久化且
/// 恢复默认不让引导重弹。
final class HelpGuideTests: XCTestCase {

    // MARK: - 文章登记完整性

    func testTopicIDsUniqueAndLookupWorks() {
        let ids = MXHelpGuide.topics.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "帮助文章 id 重复")
        XCTAssertFalse(ids.isEmpty)
        for topic in MXHelpGuide.topics {
            XCTAssertEqual(MXHelpGuide.topic(id: topic.id), topic)
        }
        XCTAssertNil(MXHelpGuide.topic(id: "no-such-topic"))
    }

    func testTopicsBilingualAndComplete() {
        for topic in MXHelpGuide.topics {
            XCTAssertFalse(topic.titleZH.isEmpty, topic.id)
            XCTAssertFalse(topic.titleEN.isEmpty, topic.id)
            XCTAssertFalse(topic.summaryZH.isEmpty, topic.id)
            XCTAssertFalse(topic.summaryEN.isEmpty, topic.id)
            XCTAssertFalse(topic.systemImage.isEmpty, topic.id)
            XCTAssertFalse(topic.keywords.isEmpty, topic.id)
            XCTAssertFalse(topic.blocks.isEmpty, topic.id)
            for block in topic.blocks {
                XCTAssertTrue(
                    block.isComplete,
                    "\(topic.id) 有未译完的正文块：\(block)"
                )
            }
        }
    }

    func testEveryCategoryHasTopicsAndGroupingCoversAll() {
        let groups = MXHelpGuide.grouped()
        XCTAssertEqual(groups.count, MXHelpCategory.allCases.count)
        XCTAssertEqual(
            groups.flatMap(\.topics).count,
            MXHelpGuide.topics.count
        )
        for group in groups {
            XCTAssertTrue(
                group.topics.allSatisfy { $0.category == group.category }
            )
        }
        // 分组顺序与分类声明顺序一致
        XCTAssertEqual(
            groups.map(\.category),
            MXHelpCategory.allCases
        )
    }

    func testHonestLimitsDocumented() {
        // 未接入项必须在帮助里明说，不能只写好听的。
        let faq = MXHelpGuide.topic(id: "faq-limits")
        XCTAssertNotNil(faq)
        let body = faq?.blocks
            .map { $0.text(chinese: true) }
            .joined(separator: " ") ?? ""
        XCTAssertTrue(body.contains("编译器"))
        XCTAssertTrue(body.contains("模拟器"))
        XCTAssertTrue(body.contains("不能"))
    }

    // MARK: - 搜索

    func testSearchEmptyReturnsAllInOrder() {
        XCTAssertEqual(MXHelpGuide.search(""), MXHelpGuide.topics)
        XCTAssertEqual(MXHelpGuide.search("   "), MXHelpGuide.topics)
    }

    func testSearchChineseEnglishAndPinyin() {
        XCTAssertTrue(
            MXHelpGuide.search("构建").contains { $0.id == "build-ipa" }
        )
        XCTAssertTrue(
            MXHelpGuide.search("build").contains { $0.id == "build-ipa" }
        )
        XCTAssertTrue(
            MXHelpGuide.search("goujian").contains { $0.id == "build-ipa" }
        )
        XCTAssertTrue(
            MXHelpGuide.search("槽位").contains {
                $0.id == "toolchain-slots"
            }
        )
        XCTAssertTrue(
            MXHelpGuide.search("xip").contains {
                $0.id == "toolchain-slots"
            }
        )
    }

    func testSearchTitleBeatsBodyAndMultiTokenIsAND() {
        // 标题命中的排在仅正文命中的前面
        let results = MXHelpGuide.search("帮助")
        XCTAssertFalse(results.isEmpty)
        XCTAssertTrue(
            results.first?.titleZH.contains("帮助") == true
                || results.first?.keywords.contains("帮助") == true
        )
        // 多词 AND：两个词都得命中
        let both = MXHelpGuide.search("git push")
        XCTAssertTrue(both.contains { $0.id == "git-packages-schemes" })
        XCTAssertTrue(
            MXHelpGuide.search("git 不存在的词xyz").isEmpty
        )
    }

    func testSearchNoMatchReturnsEmpty() {
        XCTAssertTrue(MXHelpGuide.search("不存在的词xyz123").isEmpty)
    }

    // MARK: - 首次引导

    func testOnboardingStepsCompleteAndReferenceRealTopics() {
        XCTAssertEqual(MXOnboarding.steps.count, 5)
        let ids = MXOnboarding.steps.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
        for step in MXOnboarding.steps {
            XCTAssertFalse(step.titleZH.isEmpty, step.id)
            XCTAssertFalse(step.titleEN.isEmpty, step.id)
            XCTAssertFalse(step.bodyZH.isEmpty, step.id)
            XCTAssertFalse(step.bodyEN.isEmpty, step.id)
            XCTAssertFalse(step.systemImage.isEmpty, step.id)
            // 动作与动作文案要么都有、要么都没有
            XCTAssertEqual(
                step.action == nil,
                step.actionTitleZH == nil,
                step.id
            )
            XCTAssertEqual(
                step.actionTitleZH == nil,
                step.actionTitleEN == nil,
                step.id
            )
            if let topicID = step.helpTopicID {
                XCTAssertNotNil(
                    MXHelpGuide.topic(id: topicID),
                    "\(step.id) 引用的帮助文章 \(topicID) 不存在"
                )
            }
        }
    }

    func testOnboardingShouldShowByVersion() {
        XCTAssertTrue(MXOnboarding.shouldShow(completedVersion: 0))
        XCTAssertFalse(
            MXOnboarding.shouldShow(
                completedVersion: MXOnboarding.currentVersion
            )
        )
        XCTAssertFalse(
            MXOnboarding.shouldShow(
                completedVersion: MXOnboarding.currentVersion + 1
            )
        )
        if MXOnboarding.currentVersion > 1 {
            XCTAssertTrue(
                MXOnboarding.shouldShow(
                    completedVersion: MXOnboarding.currentVersion - 1
                )
            )
        }
    }

    func testOnboardingCompletionPersistsAndSurvivesReset() throws {
        let suiteName = "MiniXcodeTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
        }

        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.onboardingCompletedVersion, 0)
        XCTAssertTrue(settings.needsOnboarding)

        settings.markOnboardingCompleted()
        XCTAssertFalse(settings.needsOnboarding)
        XCTAssertEqual(
            settings.onboardingCompletedVersion,
            MXOnboarding.currentVersion
        )

        // 新实例从同一 defaults 恢复，不再弹引导
        let restored = AppSettings(defaults: defaults)
        XCTAssertFalse(restored.needsOnboarding)

        // 恢复默认（主题/语言/字号）不让引导重弹
        restored.resetToDefaults()
        XCTAssertFalse(restored.needsOnboarding)
        XCTAssertEqual(
            AppSettings(defaults: defaults).onboardingCompletedVersion,
            MXOnboarding.currentVersion
        )
    }

    // MARK: - 命令入口

    func testHelpAndOnboardingCommandsRegistered() {
        let help = MXCommandRegistry.command(for: .openHelp)
        XCTAssertNotNil(help)
        // 帮助在单文件窗口也能开：不能带 workspace 条件
        XCTAssertFalse(
            help?.requirements.contains(.workspace) == true
        )
        let replay = MXCommandRegistry.command(for: .replayOnboarding)
        XCTAssertNotNil(replay)
        // 重看引导只在工作区（单文件窗口置灰说明）
        XCTAssertTrue(
            replay?.requirements.contains(.workspace) == true
        )
        // 帮助快捷键与快速帮助（⌃⌘?）不冲突
        XCTAssertNotEqual(
            help?.shortcut,
            MXCommandRegistry.command(for: .quickHelp)?.shortcut
        )
    }
}
