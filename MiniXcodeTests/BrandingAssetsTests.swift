import UIKit
import XCTest
@testable import MiniXcode

/// 启动屏 / 图标资产真进包的守卫：project.yml 的 UILaunchScreen
/// 引用 LaunchBackground + LaunchMark，AppIcon/AccentColor 走
/// ASSETCATALOG_COMPILER_* 设置。名字写错或 xcassets 没进
/// resources 时 actool 不报错、启动屏只会悄悄变空白——
/// 这里在宿主 App 的 bundle 里真查，查不到就红。
final class BrandingAssetsTests: XCTestCase {

    func testLaunchMarkImageIsInBundle() {
        XCTAssertNotNil(
            UIImage(named: "LaunchMark"),
            "LaunchMark.imageset 没进包，启动屏会没有标记"
        )
    }

    func testLaunchBackgroundHasLightAndDarkVariants() throws {
        let color = try XCTUnwrap(
            UIColor(named: "LaunchBackground"),
            "LaunchBackground.colorset 没进包，启动屏背景会退回默认"
        )
        let light = color.resolvedColor(
            with: UITraitCollection(userInterfaceStyle: .light)
        )
        let dark = color.resolvedColor(
            with: UITraitCollection(userInterfaceStyle: .dark)
        )
        XCTAssertNotEqual(
            light, dark,
            "启动屏背景应随深浅色切换，否则深色模式闪白屏"
        )
    }

    func testAccentColorIsInBundle() {
        XCTAssertNotNil(
            UIColor(named: "AccentColor"),
            "AccentColor.colorset 没进包，全局强调色会退回系统蓝"
        )
    }
}
