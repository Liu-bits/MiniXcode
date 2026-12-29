import Foundation

// MARK: - SwiftData / Core Data 数据模板
//
// 对应 Xcode 新建 SwiftUI App 时 Storage 选 SwiftData /
// Core Data 生成的那套文件。两者是二选一的本机持久化
// 方案，不是扩展、也不是独立 target：模型与界面源码都
// 进宿主 target，参与 MiniXcode 的 iOS 编译。
//
// SwiftData（iOS 17+）：
//   Item.swift                  @Model 模型类
//   SwiftData/SwiftDataSetup.md 接线与迁移说明
//   新建项目模板的 @main 入口已带共享 ModelContainer、
//   ContentView 已带 @Query 列表（增/删）；给现有项目
//   添加时不自动改用户的 @main 入口，.modelContainer
//   那一行与最低系统抬到 17.0 须手动做，控制台与说明
//   明说。新建项目直接把最低系统定为 17.0（项目记录与
//   Info.plist 同步），不生成注定报可用性错误的工程。
//
// Core Data（iOS 16+）：
//   Item.swift                  NSManagedObject 子类
//                               （手动 codegen，见下）
//   Persistence.swift           NSPersistentContainer
//                               控制器（shared/preview）
//   <项目>.xcdatamodeld/…       数据模型（contents +
//                               .xccurrentversion）
//   CoreData/CoreDataSetup.md   接线与迁移说明
//   新建项目模板的 @main 入口已注入
//   managedObjectContext、ContentView 已带
//   @FetchRequest 列表（增/删）；给现有项目添加时
//   同样不自动改入口，注入那一行须手动加。
//
// 诚实边界：
// - MiniXcode 构建后端没接 momc：.xcdatamodeld 的
//   contents 不会被编译成 .momd 进 IPA。Persistence
//   因此先找包里的 .momd（在 Mac 上用 Xcode 构建时
//   有），找不到就用程序化构建的同构模型兜底
//   （同一实体/属性），MiniXcode 出的 IPA 也能真存
//   数据，不假装模型已编译。代价：改模型时 contents
//   与 Persistence 里的程序化模型两处都要改并保持
//   一致，说明与构建日志都明说；只改一处时 Xcode 版
//   与 MiniXcode 版看到的模型会不一致。
// - 模型实体 codeGenerationType=manual：Xcode 不自动
//   生成 NSManagedObject 子类，Item.swift 就是那份
//   手写子类，两边不重名冲突；在 Xcode 模型编辑器里
//   改成 Class 生成会与 Item.swift 重复定义，须删掉
//   手写的那份。
// - SwiftData 的 @Model 是宏：编译须槽位 Swift 工具链
//   带 SwiftData 宏插件，缺插件时编译日志会报宏展开
//   失败，不假装已验证能编。
// - 两套模板都不开 CloudKit 同步：那需要 iCloud
//   entitlements、容器标识与（Core Data 的）
//   NSPersistentCloudKitContainer /（SwiftData 的）
//   ModelConfiguration cloudKitDatabase 配置，模板
//   说明里写了开启路径，但默认不生成注定签不了名的
//   entitlements，也不假装数据已上云。
// - 两套模板二选一：都生成根目录 Item.swift，同时
//   添加会撞名（添加计划跳过已存在文件并说明），
//   不要叠加使用。

/// 数据模板种类（新建项目模板与文件树 + 菜单共用）。
public enum MXDataStoreKind: String, CaseIterable, Equatable,
    Sendable
{
    case swiftData
    case coreData

    public var displayName: String {
        switch self {
        case .swiftData: return "SwiftData"
        case .coreData: return "Core Data"
        }
    }

    public var systemImage: String {
        switch self {
        case .swiftData: return "cylinder.split.1x2"
        case .coreData: return "cylinder"
        }
    }

    /// 该方案要求的最低 iOS 版本。SwiftData 是
    /// iOS 17 才有的框架，低于它源码过不了可用性检查。
    public var minimumOSVersion: String {
        switch self {
        case .swiftData: return "17.0"
        case .coreData: return "16.0"
        }
    }
}

/// 一套数据模板的完整计划：文件 + 诚实说明。
public struct DataStoreTemplatePlan: Equatable, Sendable {
    public var kind: MXDataStoreKind
    /// Core Data 的容器/模型名（清洗后的项目类型名，
    /// 与 .xcdatamodeld 同名）；SwiftData 为实体名 Item。
    public var modelName: String
    public var files: [ExtensionTemplateFile]
    /// 生成后打开给用户看的模型源码路径。
    public var mainSourcePath: String
    /// Core Data 的模型 contents 路径；SwiftData 为 nil。
    public var dataModelContentsPath: String?
    /// 接线说明路径。
    public var setupGuidePath: String
    /// 诚实边界说明（日志/README 用）。
    public var notes: [String]

    public func projectFiles(now: Date = Date()) -> [ProjectFile] {
        files.map {
            ProjectFile(
                relativePath: $0.relativePath,
                content: $0.content,
                modifiedAt: now
            )
        }
    }
}

public enum DataStoreTemplateFactory {
    public static let itemSourcePath = "Item.swift"
    public static let persistenceSourcePath = "Persistence.swift"
    public static let swiftDataGuidePath =
        "SwiftData/SwiftDataSetup.md"
    public static let coreDataGuidePath =
        "CoreData/CoreDataSetup.md"

    /// 版本号比较（"16.1" < "17.0"）：按点分段逐段比
    /// 数字，非数字段按 0 处理，段数不同补 0。
    public static func version(
        _ version: String, isAtLeast minimum: String
    ) -> Bool {
        func parts(_ text: String) -> [Int] {
            text.split(separator: ".").map { Int($0) ?? 0 }
        }
        let lhs = parts(version)
        let rhs = parts(minimum)
        for index in 0..<max(lhs.count, rhs.count) {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            if left != right { return left > right }
        }
        return true
    }

    public static func makePlan(
        kind: MXDataStoreKind,
        projectName: String
    ) -> DataStoreTemplatePlan {
        switch kind {
        case .swiftData:
            return swiftDataPlan(projectName: projectName)
        case .coreData:
            return coreDataPlan(projectName: projectName)
        }
    }

    // MARK: 识别

    /// 项目里是否已有该方案的代码：Swift 源码遮罩
    /// 注释/字符串后认形态（注释里提一句不算），
    /// 导入的 Xcode 工程同样认得出。返回最该打开的
    /// 那份：SwiftData 优先 @Model 所在文件，其次
    /// modelContainer 接线处；Core Data 优先
    /// NSPersistentContainer 所在文件，其次
    /// NSManagedObject 子类，最后 .xcdatamodeld。
    public static func existingPath(
        kind: MXDataStoreKind,
        in files: [ProjectFile]
    ) -> String? {
        var candidates: [(priority: Int, path: String)] = []
        for file in files {
            let components = file.relativePath
                .split(separator: "/").map(String.init)
            if kind == .coreData,
               components.contains(where: {
                   $0.lowercased().hasSuffix(".xcdatamodeld")
               }) {
                candidates.append((2, file.relativePath))
                continue
            }
            guard file.relativePath.lowercased()
                .hasSuffix(".swift") else { continue }
            let masked = SwiftSourceMask.mask(file.content)
            switch kind {
            case .swiftData:
                if masked.contains("@Model") {
                    candidates.append((0, file.relativePath))
                } else if masked.contains("modelContainer")
                    || masked.contains("ModelContainer") {
                    candidates.append((1, file.relativePath))
                } else if masked.contains("import SwiftData") {
                    candidates.append((2, file.relativePath))
                }
            case .coreData:
                if masked.contains("NSPersistentContainer")
                    || masked.contains(
                        "NSPersistentCloudKitContainer"
                    ) {
                    candidates.append((0, file.relativePath))
                } else if masked.contains("NSManagedObject") {
                    candidates.append((1, file.relativePath))
                }
            }
        }
        return candidates
            .sorted {
                $0.priority != $1.priority
                    ? $0.priority < $1.priority
                    : $0.path < $1.path
            }
            .first?.path
    }

    public static func isInstalled(
        kind: MXDataStoreKind,
        in files: [ProjectFile]
    ) -> Bool {
        existingPath(kind: kind, in: files) != nil
    }

    /// 给现有项目添加时的落盘计划：已有任一同路径文件
    /// 就跳过该份并说明（不覆盖用户改动），其余照常
    /// 添加。两套模板都生成 Item.swift，叠加添加时
    /// 第二套的 Item.swift 会在这里被跳过并明说。
    public static func filesToAdd(
        plan: DataStoreTemplatePlan,
        existingPaths: Set<String>
    ) -> (
        files: [ExtensionTemplateFile],
        skippedNotes: [String]
    ) {
        var files: [ExtensionTemplateFile] = []
        var skippedNotes: [String] = []
        for file in plan.files {
            if existingPaths.contains(file.relativePath) {
                skippedNotes.append(
                    "\(file.relativePath) 已存在，未覆盖。"
                )
                continue
            }
            files.append(file)
        }
        return (files, skippedNotes)
    }

    // MARK: - SwiftData 计划

    private static func swiftDataPlan(
        projectName: String
    ) -> DataStoreTemplatePlan {
        let displayName = projectName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return DataStoreTemplatePlan(
            kind: .swiftData,
            modelName: "Item",
            files: [
                ExtensionTemplateFile(
                    relativePath: itemSourcePath,
                    content: swiftDataItemSource()
                ),
                ExtensionTemplateFile(
                    relativePath: swiftDataGuidePath,
                    content: swiftDataGuide(
                        displayName: displayName.isEmpty
                            ? "App" : displayName
                    )
                ),
            ],
            mainSourcePath: itemSourcePath,
            dataModelContentsPath: nil,
            setupGuidePath: swiftDataGuidePath,
            notes: [
                "SwiftData 须 iOS 17+：新建项目模板已把"
                    + "最低系统定为 17.0；给现有项目添加时"
                    + "须手动把 @main 入口接上"
                    + " .modelContainer(for: Item.self)"
                    + " 并把最低系统抬到 17.0（Info.plist"
                    + " 表单），不自动改你的入口。",
                "@Model 是宏：编译须本机 Swift 工具链带"
                    + " SwiftData 宏插件，缺插件时编译"
                    + "日志会报宏展开失败。",
                "模板只做本机存储，未开 CloudKit 同步："
                    + "要同步须另配 iCloud entitlements"
                    + " 与 ModelConfiguration 的"
                    + " cloudKitDatabase，见"
                    + " \(swiftDataGuidePath)。",
                "SwiftData 与 Core Data 模板二选一，"
                    + "都生成根目录 Item.swift，不要叠加。",
            ]
        )
    }

    private static func swiftDataItemSource() -> String {
        """
        import Foundation
        import SwiftData

        /// SwiftData 模型（iOS 17+）。
        ///
        /// @Model 把普通类变成可持久化实体：存储属性
        /// 自动成为字段。改字段后旧数据靠轻量迁移
        /// 适配（加可选/带默认值的新字段最稳）；删字段、
        /// 改类型这类破坏性变更要写 VersionedSchema +
        /// SchemaMigrationPlan，见 SwiftDataSetup.md。
        @Model
        final class Item {
            var title: String
            var timestamp: Date

            init(title: String = "", timestamp: Date = Date()) {
                self.title = title
                self.timestamp = timestamp
            }
        }
        """
    }

    private static func swiftDataGuide(
        displayName: String
    ) -> String {
        """
        # \(displayName) 的 SwiftData 接线说明

        SwiftData 是 iOS 17+ 的持久化框架：`@Model` 类
        是实体，`ModelContainer` 管存储，视图里用
        `@Query` 读、`@Environment(\\.modelContext)` 写。

        ## 新建项目模板已接好

        - 最低系统已定为 iOS 17.0（项目记录与
          Info.plist 的 MinimumOSVersion 同步）。
        - `@main` 入口带共享 `ModelContainer` 并以
          `.modelContainer(...)` 注入根视图；容器创建
          失败时回退内存存储并在控制台打印原因
          （App 能打开，但那次运行的数据不落盘，
          看到打印要查存储配置，不要当没事）。
        - `ContentView` 用 `@Query` 按时间倒序列表，
          工具栏 + 新增、左滑/编辑模式删除。

        ## 给现有项目添加时手动接线

        MiniXcode 不自动改你的 `@main` 入口，两步手动做：

        1. 入口根视图加 `.modelContainer(for: Item.self)`
           （或照新建模板建共享容器再注入）。
        2. 最低系统抬到 17.0：Info.plist 表单改
           MinimumOSVersion。低于 17.0 编译会报
           SwiftData 可用性错误，构建日志也会提醒。

        ## 改模型与迁移

        - 加带默认值/可选的新字段：轻量迁移自动适配。
        - 删字段、改类型、改关系：写 `VersionedSchema`
          + `SchemaMigrationPlan` 再发版，否则旧用户
          升级后容器打开失败、回退内存存储丢数据面。
        - 关系用普通属性引用 + `@Relationship` 标注
          删除规则；唯一约束用
          `@Attribute(.unique)`（开了就不能同时开
          CloudKit 同步，见下）。

        ## CloudKit 同步（模板未开）

        模板只做本机存储。要同步：开发者后台开 iCloud
        容器、entitlements 加 iCloud 能力、
        `ModelConfiguration` 传 `cloudKitDatabase`，
        且所有字段须可选或有默认值、不能用
        `.unique`。免费 Apple ID 签名下 iCloud 能力
        受限，正式同步一般要付费开发者账号实测。

        ## 诚实边界

        - `@Model` 是宏，编译须槽位 Swift 工具链带
          SwiftData 宏插件；缺插件编译日志报宏展开
          失败，不假装能编。
        - iOS 16 及更低系统装不了这个模板的构建
          （最低 17.0）；要兼容 16 请改用 Core Data
          模板，两套二选一、不要叠加（都生成
          Item.swift）。
        """
    }

    // MARK: - Core Data 计划

    private static func coreDataPlan(
        projectName: String
    ) -> DataStoreTemplatePlan {
        let displayName = projectName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let modelName = ProjectTemplateFactory
            .sanitizedTypeName(from: projectName)
        let contentsPath = "\(modelName).xcdatamodeld/"
            + "\(modelName).xcdatamodel/contents"
        let currentVersionPath = "\(modelName).xcdatamodeld/"
            + ".xccurrentversion"
        return DataStoreTemplatePlan(
            kind: .coreData,
            modelName: modelName,
            files: [
                ExtensionTemplateFile(
                    relativePath: itemSourcePath,
                    content: coreDataItemSource()
                ),
                ExtensionTemplateFile(
                    relativePath: persistenceSourcePath,
                    content: coreDataPersistenceSource(
                        modelName: modelName
                    )
                ),
                ExtensionTemplateFile(
                    relativePath: contentsPath,
                    content: coreDataModelContents()
                ),
                ExtensionTemplateFile(
                    relativePath: currentVersionPath,
                    content: coreDataCurrentVersion(
                        modelName: modelName
                    )
                ),
                ExtensionTemplateFile(
                    relativePath: coreDataGuidePath,
                    content: coreDataGuide(
                        displayName: displayName.isEmpty
                            ? "App" : displayName,
                        modelName: modelName
                    )
                ),
            ],
            mainSourcePath: itemSourcePath,
            dataModelContentsPath: contentsPath,
            setupGuidePath: coreDataGuidePath,
            notes: [
                "Core Data 兼容 iOS 16+：新建项目模板的"
                    + " @main 入口已注入"
                    + " managedObjectContext；给现有项目"
                    + "添加时须手动把"
                    + " PersistenceController.shared"
                    + ".container.viewContext 注入根视图，"
                    + "不自动改你的入口。",
                "MiniXcode 没接 momc："
                    + "\(modelName).xcdatamodeld 不会被"
                    + "编译成 .momd 进 IPA，Persistence"
                    + " 会用程序化构建的同构模型兜底"
                    + "（同一实体/属性），数据照样真存；"
                    + "在 Mac 上用 Xcode 构建时则用编译"
                    + "出的 .momd。改模型时 contents 与"
                    + " Persistence 里的程序化模型两处"
                    + "都要改并保持一致。",
                "实体是手动 codegen：Item.swift 就是"
                    + " NSManagedObject 子类；在 Xcode"
                    + " 模型编辑器改成 Class 生成前先删"
                    + "手写的 Item.swift，否则重复定义。",
                "模板只做本机存储，未开 CloudKit 同步"
                    + "（须 NSPersistentCloudKitContainer"
                    + " + iCloud entitlements），见"
                    + " \(coreDataGuidePath)。",
                "Core Data 与 SwiftData 模板二选一，"
                    + "都生成根目录 Item.swift，不要叠加。",
            ]
        )
    }

    private static func coreDataItemSource() -> String {
        """
        import CoreData
        import Foundation

        /// Core Data 实体 Item 的手写子类。
        ///
        /// 模型里 codeGenerationType=manual，Xcode 不会
        /// 再自动生成一份同名类。在 Xcode 模型编辑器里
        /// 给实体加/改属性时，这里 @NSManaged 属性要
        /// 同步改；改成 Class 自动生成前先删本文件。
        @objc(Item)
        final class Item: NSManagedObject {}

        extension Item {
            @nonobjc
            class func fetchRequest() -> NSFetchRequest<Item> {
                NSFetchRequest<Item>(entityName: "Item")
            }

            @NSManaged var title: String?
            @NSManaged var timestamp: Date?
        }

        extension Item: Identifiable {}
        """
    }

    private static func coreDataPersistenceSource(
        modelName: String
    ) -> String {
        """
        import CoreData

        /// Core Data 持久化控制器。
        ///
        /// 模型来源二选一、内容同构：在 Mac 上用 Xcode
        /// 构建时包里有 momc 编译的 \(modelName).momd，
        /// 直接用它；MiniXcode 构建没接 momc、包里没有
        /// .momd 时，用下面程序化构建的同构模型兜底
        /// （同一实体/属性），数据照样真存。改模型时
        /// .xcdatamodeld 的 contents 与这里的
        /// programmaticModel() 两处都要改并保持一致，
        /// 只改一处两边看到的模型会不一致。
        struct PersistenceController {
            static let shared = PersistenceController()

            /// 预览/测试用内存存储，带 10 条示例数据。
            static let preview: PersistenceController = {
                let result = PersistenceController(inMemory: true)
                let viewContext = result.container.viewContext
                for index in 0..<10 {
                    let newItem = Item(context: viewContext)
                    newItem.title = "示例 \\(index + 1)"
                    newItem.timestamp = Date()
                }
                do {
                    try viewContext.save()
                } catch {
                    print("Core Data 预览数据保存失败：\\(error)")
                }
                return result
            }()

            let container: NSPersistentContainer

            init(inMemory: Bool = false) {
                container = NSPersistentContainer(
                    name: "\(modelName)",
                    managedObjectModel: Self.managedObjectModel()
                )
                if inMemory {
                    container.persistentStoreDescriptions.first?
                        .url = URL(fileURLWithPath: "/dev/null")
                }
                container.loadPersistentStores { _, error in
                    if let error {
                        // 不 fatalError：存储打不开时 App
                        // 还能启动，控制台打印原因；此时
                        // 读写会失败，看到打印要查模型
                        // 迁移/存储文件，不要当没事。
                        print("Core Data 存储加载失败：\\(error)")
                    }
                }
                container.viewContext
                    .automaticallyMergesChangesFromParent = true
            }

            /// 保存主上下文（无改动直接返回）。
            func save() {
                let context = container.viewContext
                guard context.hasChanges else { return }
                do {
                    try context.save()
                } catch {
                    print("Core Data 保存失败：\\(error)")
                }
            }

            private static func managedObjectModel()
                -> NSManagedObjectModel
            {
                if let url = Bundle.main.url(
                    forResource: "\(modelName)",
                    withExtension: "momd"
                ), let model = NSManagedObjectModel(
                    contentsOf: url
                ) {
                    return model
                }
                return programmaticModel()
            }

            /// 与 \(modelName).xcdatamodeld 同构的程序化
            /// 模型（实体 Item：title/timestamp，均可选）。
            private static func programmaticModel()
                -> NSManagedObjectModel
            {
                let title = NSAttributeDescription()
                title.name = "title"
                title.attributeType = .stringAttributeType
                title.isOptional = true
                title.defaultValue = ""

                let timestamp = NSAttributeDescription()
                timestamp.name = "timestamp"
                timestamp.attributeType = .dateAttributeType
                timestamp.isOptional = true

                let item = NSEntityDescription()
                item.name = "Item"
                item.managedObjectClassName = "Item"
                item.properties = [title, timestamp]

                let model = NSManagedObjectModel()
                model.entities = [item]
                return model
            }
        }
        """
    }

    /// .xcdatamodeld 的模型 contents（Xcode 模型编辑器
    /// 读写的 XML）。与 Persistence 的程序化模型同构：
    /// 实体 Item（手动 codegen），title/timestamp 均可选。
    private static func coreDataModelContents() -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <model type="com.apple.IDECoreDataModeler.DataModel" documentVersion="1.0" lastSavedToolsVersion="1" systemVersion="1" minimumToolsVersion="Automatic" sourceLanguage="Swift" userDefinedModelVersionIdentifier="">
            <entity name="Item" representedClassName="Item" syncable="YES" codeGenerationType="manual">
                <attribute name="title" optional="YES" attributeType="String" defaultValueString=""/>
                <attribute name="timestamp" optional="YES" attributeType="Date" usesScalarValueType="NO"/>
            </entity>
            <elements>
                <element name="Item" positionX="-63" positionY="18" width="128" height="88"/>
            </elements>
        </model>
        """
    }

    private static func coreDataCurrentVersion(
        modelName: String
    ) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>_XCCurrentVersionName</key>
            <string>\(modelName).xcdatamodel</string>
        </dict>
        </plist>
        """
    }

    private static func coreDataGuide(
        displayName: String,
        modelName: String
    ) -> String {
        """
        # \(displayName) 的 Core Data 接线说明

        Core Data 兼容 iOS 16+：`\(modelName).xcdatamodeld`
        是模型，`PersistenceController` 管存储，视图里
        用 `@FetchRequest` 读、
        `@Environment(\\.managedObjectContext)` 写。

        ## 新建项目模板已接好

        - `@main` 入口把
          `PersistenceController.shared.container.viewContext`
          以 `.environment(\\.managedObjectContext, …)`
          注入根视图。
        - `ContentView` 用 `@FetchRequest` 按时间倒序
          列表，工具栏 + 新增、左滑/编辑模式删除，
          改动后保存上下文（保存失败打印控制台，
          不 fatalError 闪退）。

        ## 给现有项目添加时手动接线

        MiniXcode 不自动改你的 `@main` 入口：把上面那行
        `.environment(\\.managedObjectContext, …)` 加到
        根视图即可，最低系统不用抬（16.0 可用）。

        ## 模型两处同构（重要）

        MiniXcode 构建后端没接 momc：
        `\(modelName).xcdatamodeld` 的 contents 不会被
        编译成 `.momd` 进 IPA。`Persistence.swift` 因此
        先找包里的 `.momd`（在 Mac 上用 Xcode 构建时
        有），找不到就用程序化构建的同构模型兜底，
        MiniXcode 出的 IPA 也能真存数据。

        代价是改模型要改两处并保持一致：

        1. `\(modelName).xcdatamodeld/\(modelName).xcdatamodel/contents`
           （在 Xcode 里用模型编辑器改，或直接改 XML）。
        2. `Persistence.swift` 的 `programmaticModel()`
           （实体/属性/可选/默认值逐项对齐）。
        3. `Item.swift` 的 `@NSManaged` 属性同步改。

        只改一处，Xcode 版与 MiniXcode 版看到的模型会
        不一致，旧数据还可能因模型不兼容打不开存储。

        实体是手动 codegen（codeGenerationType=manual），
        `Item.swift` 就是子类；在 Xcode 模型编辑器改成
        Class 自动生成前先删手写的 `Item.swift`，
        否则重复定义。

        ## 改模型与迁移

        - 加可选/带默认值的新属性：轻量迁移通常自动
          适配（`NSPersistentContainer` 默认开启
          自动迁移推断）。
        - 删属性、改类型、改关系：要在 Xcode 里加
          新模型版本（Add Model Version）并更新
          `.xccurrentversion`，程序化模型同步改；
          破坏性变更还要写映射模型，否则旧用户升级
          后存储加载失败（控制台打印，数据读不出）。

        ## CloudKit 同步（模板未开）

        模板只做本机存储。要同步：把
        `NSPersistentContainer` 换
        `NSPersistentCloudKitContainer`、开发者后台开
        iCloud 容器、entitlements 加 iCloud 与后台
        远程通知，且模型字段须可选或有默认值。
        免费 Apple ID 签名下 iCloud 能力受限，
        正式同步一般要付费开发者账号实测。

        ## 诚实边界

        - `.xcdatamodeld` 在 MiniXcode 构建里不编译、
          不进 .app（构建日志明说），靠程序化模型
          兜底；这不是假装 momc 已接入。
        - 要兼容 iOS 17+ 且想用新 API 可改 SwiftData
          模板；两套二选一、不要叠加（都生成
          Item.swift）。
        """
    }

    // MARK: - 新建项目模板的入口与界面源码

    /// @main 入口（新建项目模板用；给现有项目添加时
    /// 不自动改用户入口，见 notes）。
    public static func appEntrySource(
        kind: MXDataStoreKind,
        typeName: String
    ) -> String {
        switch kind {
        case .swiftData:
            return """
            import SwiftData
            import SwiftUI

            @main
            struct \(typeName)App: App {
                var sharedModelContainer: ModelContainer = {
                    let schema = Schema([Item.self])
                    let configuration = ModelConfiguration(
                        schema: schema, isStoredInMemoryOnly: false
                    )
                    do {
                        return try ModelContainer(
                            for: schema,
                            configurations: [configuration]
                        )
                    } catch {
                        // 容器打不开（多半是模型迁移问题）
                        // 时回退内存存储让 App 能启动，
                        // 控制台打印原因；那次运行的数据
                        // 不落盘，看到打印要查迁移配置。
                        print("SwiftData 容器创建失败，"
                            + "回退内存存储：\\(error)")
                        let fallback = ModelConfiguration(
                            schema: schema,
                            isStoredInMemoryOnly: true
                        )
                        do {
                            return try ModelContainer(
                                for: schema,
                                configurations: [fallback]
                            )
                        } catch {
                            fatalError(
                                "SwiftData 内存容器也创建失败："
                                    + "\\(error)"
                            )
                        }
                    }
                }()

                var body: some Scene {
                    WindowGroup {
                        ContentView()
                    }
                    .modelContainer(sharedModelContainer)
                }
            }
            """
        case .coreData:
            return """
            import SwiftUI

            @main
            struct \(typeName)App: App {
                let persistenceController =
                    PersistenceController.shared

                var body: some Scene {
                    WindowGroup {
                        ContentView()
                            .environment(
                                \\.managedObjectContext,
                                persistenceController.container
                                    .viewContext
                            )
                    }
                }
            }
            """
        }
    }

    /// 宿主 ContentView（新建项目模板用）：列表 +
    /// 新增/删除，真读真写对应存储。
    public static func contentViewSource(
        kind: MXDataStoreKind,
        displayName: String
    ) -> String {
        switch kind {
        case .swiftData:
            return """
            import SwiftData
            import SwiftUI

            struct ContentView: View {
                @Environment(\\.modelContext)
                private var modelContext
                @Query(
                    sort: \\Item.timestamp, order: .reverse
                )
                private var items: [Item]

                var body: some View {
                    NavigationStack {
                        List {
                            ForEach(items) { item in
                                VStack(
                                    alignment: .leading,
                                    spacing: 2
                                ) {
                                    Text(
                                        item.title.isEmpty
                                            ? "未命名条目"
                                            : item.title
                                    )
                                    Text(
                                        item.timestamp,
                                        format: .dateTime
                                    )
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                }
                            }
                            .onDelete(perform: deleteItems)
                        }
                        .navigationTitle("\(displayName)")
                        .toolbar {
                            ToolbarItem(
                                placement: .navigationBarLeading
                            ) {
                                EditButton()
                            }
                            ToolbarItem {
                                Button(action: addItem) {
                                    Label(
                                        "新增条目",
                                        systemImage: "plus"
                                    )
                                }
                            }
                        }
                        .overlay {
                            if items.isEmpty {
                                Text("还没有条目，点右上角 + 新增")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }

                private func addItem() {
                    withAnimation {
                        modelContext.insert(
                            Item(timestamp: Date())
                        )
                    }
                }

                private func deleteItems(
                    offsets: IndexSet
                ) {
                    withAnimation {
                        for index in offsets {
                            modelContext.delete(items[index])
                        }
                    }
                }
            }

            struct ContentView_Previews: PreviewProvider {
                static var previews: some View {
                    ContentView()
                        .modelContainer(
                            for: Item.self, inMemory: true
                        )
                }
            }
            """
        case .coreData:
            return """
            import CoreData
            import SwiftUI

            struct ContentView: View {
                @Environment(\\.managedObjectContext)
                private var viewContext
                @FetchRequest(
                    sortDescriptors: [
                        NSSortDescriptor(
                            keyPath: \\Item.timestamp,
                            ascending: false
                        ),
                    ],
                    animation: .default
                )
                private var items: FetchedResults<Item>

                var body: some View {
                    NavigationStack {
                        List {
                            ForEach(items) { item in
                                VStack(
                                    alignment: .leading,
                                    spacing: 2
                                ) {
                                    Text(
                                        (item.title ?? "").isEmpty
                                            ? "未命名条目"
                                            : (item.title ?? "")
                                    )
                                    Text(
                                        item.timestamp ?? Date(),
                                        formatter: itemFormatter
                                    )
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                }
                            }
                            .onDelete(perform: deleteItems)
                        }
                        .navigationTitle("\(displayName)")
                        .toolbar {
                            ToolbarItem(
                                placement: .navigationBarLeading
                            ) {
                                EditButton()
                            }
                            ToolbarItem {
                                Button(action: addItem) {
                                    Label(
                                        "新增条目",
                                        systemImage: "plus"
                                    )
                                }
                            }
                        }
                        .overlay {
                            if items.isEmpty {
                                Text("还没有条目，点右上角 + 新增")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }

                private func addItem() {
                    withAnimation {
                        let newItem = Item(context: viewContext)
                        newItem.title = ""
                        newItem.timestamp = Date()
                        saveContext()
                    }
                }

                private func deleteItems(
                    offsets: IndexSet
                ) {
                    withAnimation {
                        offsets.map { items[$0] }
                            .forEach(viewContext.delete)
                        saveContext()
                    }
                }

                private func saveContext() {
                    guard viewContext.hasChanges else { return }
                    do {
                        try viewContext.save()
                    } catch {
                        print("Core Data 保存失败：\\(error)")
                    }
                }
            }

            private let itemFormatter: DateFormatter = {
                let formatter = DateFormatter()
                formatter.dateStyle = .short
                formatter.timeStyle = .medium
                return formatter
            }()

            struct ContentView_Previews: PreviewProvider {
                static var previews: some View {
                    ContentView()
                        .environment(
                            \\.managedObjectContext,
                            PersistenceController.preview
                                .container.viewContext
                        )
                }
            }
            """
        }
    }
}
