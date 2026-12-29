import XCTest
@testable import MiniXcode

/// 代码片段库的功能测试：内置目录完整性、搜索筛选、校验、
/// 用户片段存储（CRUD/收藏/最近/落盘重读）、插入重缩进与
/// 占位符跳转、.codesnippet 与 Xcode 格式往返、补全接入、
/// 命令登记。纯逻辑直接喂数据，存储用临时目录真落盘。
final class SnippetLibraryTests: XCTestCase {

    private func makeStore() -> (MXSnippetStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "MiniXcodeTests-\(UUID().uuidString)",
                isDirectory: true
            )
        let store = MXSnippetStore(
            storageURL: directory.appendingPathComponent(
                "user-snippets.json"
            )
        )
        return (store, directory)
    }

    // MARK: - 内置目录

    func testBuiltInCatalogIntegrity() {
        let builtIns = MXCodeSnippetCatalog.builtIns
        XCTAssertEqual(builtIns.count, 44)
        // id 与触发词（不区分大小写）都唯一。
        XCTAssertEqual(
            Set(builtIns.map(\.id)).count, builtIns.count
        )
        let triggers = builtIns.map { $0.trigger.lowercased() }
        XCTAssertEqual(Set(triggers).count, triggers.count)
        for snippet in builtIns {
            XCTAssertFalse(snippet.isUserDefined, snippet.id)
            XCTAssertFalse(snippet.titleZH.isEmpty, snippet.id)
            XCTAssertFalse(snippet.titleEN.isEmpty, snippet.id)
            XCTAssertFalse(snippet.summaryZH.isEmpty, snippet.id)
            XCTAssertFalse(snippet.summaryEN.isEmpty, snippet.id)
            XCTAssertFalse(snippet.body.isEmpty, snippet.id)
            XCTAssertTrue(
                MXSnippetValidator.isValidTrigger(snippet.trigger),
                snippet.id
            )
            XCTAssertNil(
                MXSnippetValidator.placeholderProblem(
                    in: snippet.body
                ),
                snippet.id
            )
            // 正文零缩进基准：首行不带前导空白。
            XCTAssertFalse(
                snippet.body.hasPrefix(" "), snippet.id
            )
            XCTAssertFalse(
                snippet.body.hasPrefix("\t"), snippet.id
            )
        }
        // 除「我的片段」外每个分类都有内置片段。
        for category in MXSnippetCategory.allCases
        where category != .custom {
            XCTAssertTrue(
                builtIns.contains { $0.category == category },
                "\(category)"
            )
        }
        XCTAssertFalse(
            builtIns.contains { $0.category == .custom }
        )
        // 此前补全里写死的 11 个触发词一个不少、老习惯不断。
        for trigger in [
            "func", "struct", "if", "guard", "for", "switch",
            "VStack", "HStack", "Button", "Text", "#Preview",
        ] {
            XCTAssertTrue(
                builtIns.contains { $0.trigger == trigger },
                trigger
            )
        }
    }

    func testPlaceholderNames() {
        let snippet = MXCodeSnippetCatalog.builtIns.first {
            $0.trigger == "func"
        }
        XCTAssertEqual(
            snippet?.placeholderNames, ["name", "params", "body"]
        )
        let weakSelf = MXCodeSnippetCatalog.builtIns.first {
            $0.trigger == "weakself"
        }
        XCTAssertEqual(weakSelf?.placeholderNames, [])
    }

    // MARK: - 搜索与筛选

    func testSearchRankingAndTokens() {
        let all = MXCodeSnippetCatalog.builtIns
        // 触发词精确命中排第一。
        let guardResults = MXSnippetSearch.search(
            snippets: all, query: "guard"
        )
        XCTAssertEqual(guardResults.first?.trigger, "guard")
        XCTAssertTrue(
            guardResults.contains { $0.trigger == "guardlet" }
        )
        // 中文标题/关键词可搜。
        let loop = MXSnippetSearch.search(
            snippets: all, query: "循环"
        )
        XCTAssertTrue(loop.contains { $0.trigger == "for" })
        XCTAssertTrue(loop.contains { $0.trigger == "while" })
        // 多词 AND：两词都要命中。
        let both = MXSnippetSearch.search(
            snippets: all, query: "swiftui 按钮"
        )
        XCTAssertEqual(both.map(\.trigger), ["Button"])
        // 正文可搜。
        let body = MXSnippetSearch.search(
            snippets: all, query: "URLSession"
        )
        XCTAssertEqual(body.map(\.trigger), ["fetch"])
        // 无命中为空，不凑数。
        XCTAssertTrue(MXSnippetSearch.search(
            snippets: all, query: "不存在的词xyz"
        ).isEmpty)
        // 空查询保持目录顺序。
        XCTAssertEqual(
            MXSnippetSearch.search(snippets: all, query: "  ")
                .map(\.id),
            all.map(\.id)
        )
    }

    func testSearchFiltersAndGrouping() {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let mine = try! store.add(
            title: "我的日志", trigger: "mylog",
            body: "print(\"<#tag#>\")"
        )
        let builtIn = MXCodeSnippetCatalog.builtIns[0]
        store.toggleFavorite(id: mine.id)
        store.recordUse(id: builtIn.id)
        store.recordUse(id: mine.id)

        let favorites = MXSnippetSearch.search(
            snippets: store.allSnippets, query: "",
            filter: .favorites, favoriteIDs: store.favoriteIDs
        )
        XCTAssertEqual(favorites.map(\.id), [mine.id])
        // 最近按使用顺序（后用的在前）。
        let recent = MXSnippetSearch.search(
            snippets: store.allSnippets, query: "",
            filter: .recent, recentIDs: store.recentIDs
        )
        XCTAssertEqual(recent.map(\.id), [mine.id, builtIn.id])
        let mineOnly = MXSnippetSearch.search(
            snippets: store.allSnippets, query: "", filter: .mine
        )
        XCTAssertEqual(mineOnly.map(\.id), [mine.id])
        let builtInOnly = MXSnippetSearch.search(
            snippets: store.allSnippets, query: "",
            filter: .builtIn
        )
        XCTAssertEqual(
            builtInOnly.count, MXCodeSnippetCatalog.builtIns.count
        )
        // 分类过滤。
        let swiftUI = MXSnippetSearch.search(
            snippets: store.allSnippets, query: "",
            category: .swiftUI
        )
        XCTAssertTrue(
            swiftUI.allSatisfy { $0.category == .swiftUI }
        )
        XCTAssertFalse(swiftUI.isEmpty)
        // 分组：我的片段置顶、空组不出现、总数不丢。
        let groups = MXSnippetSearch.grouped(store.allSnippets)
        XCTAssertEqual(groups.first?.category, .custom)
        XCTAssertEqual(
            groups.flatMap(\.snippets).count,
            store.allSnippets.count
        )
        XCTAssertTrue(groups.allSatisfy { !$0.snippets.isEmpty })
    }

    // MARK: - 校验

    func testTriggerValidation() {
        XCTAssertTrue(MXSnippetValidator.isValidTrigger(""))
        XCTAssertTrue(MXSnippetValidator.isValidTrigger("func"))
        XCTAssertTrue(MXSnippetValidator.isValidTrigger("my_func2"))
        XCTAssertTrue(MXSnippetValidator.isValidTrigger("#Preview"))
        XCTAssertFalse(MXSnippetValidator.isValidTrigger("2func"))
        XCTAssertFalse(MXSnippetValidator.isValidTrigger("my func"))
        XCTAssertFalse(MXSnippetValidator.isValidTrigger("func()"))
        XCTAssertFalse(MXSnippetValidator.isValidTrigger("#"))
        XCTAssertFalse(MXSnippetValidator.isValidTrigger("函数"))
    }

    func testPlaceholderProblemDetection() {
        XCTAssertNil(MXSnippetValidator.placeholderProblem(
            in: "func <#name#>() {}"
        ))
        XCTAssertNil(MXSnippetValidator.placeholderProblem(
            in: "没有占位符"
        ))
        XCTAssertNotNil(MXSnippetValidator.placeholderProblem(
            in: "func <#name() {}"
        ))
        XCTAssertNotNil(MXSnippetValidator.placeholderProblem(
            in: "func name#> {}"
        ))
        XCTAssertNotNil(MXSnippetValidator.placeholderProblem(
            in: "func <##>() {}"
        ))
        XCTAssertNotNil(MXSnippetValidator.placeholderProblem(
            in: "func <#a\nb#>() {}"
        ))
        XCTAssertNotNil(MXSnippetValidator.placeholderProblem(
            in: "func <#a <#b#> #>() {}"
        ))
    }

    func testStoreValidationErrors() {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertThrowsError(try store.add(
            title: "  ", body: "print(1)"
        )) {
            XCTAssertEqual(
                $0 as? MXSnippetValidationError, .emptyTitle
            )
        }
        XCTAssertThrowsError(try store.add(
            title: "空正文", body: "  \n "
        )) {
            XCTAssertEqual(
                $0 as? MXSnippetValidationError, .emptyBody
            )
        }
        XCTAssertThrowsError(try store.add(
            title: "坏触发词", trigger: "bad trigger",
            body: "print(1)"
        )) {
            XCTAssertEqual(
                $0 as? MXSnippetValidationError,
                .invalidTrigger("bad trigger")
            )
        }
        // 与内置触发词冲突（不区分大小写）拦下。
        XCTAssertThrowsError(try store.add(
            title: "抢 func", trigger: "FUNC", body: "print(1)"
        )) {
            XCTAssertEqual(
                $0 as? MXSnippetValidationError,
                .duplicateTrigger("FUNC")
            )
        }
        XCTAssertThrowsError(try store.add(
            title: "坏占位", body: "let x = <#value"
        )) {
            guard case .malformedPlaceholder =
                $0 as? MXSnippetValidationError else {
                return XCTFail("应为 malformedPlaceholder，实际 \($0)")
            }
        }
        // 校验失败不入库。
        XCTAssertTrue(store.userSnippets.isEmpty)
    }

    // MARK: - 存储 CRUD / 收藏 / 最近 / 持久化

    func testStoreCRUDDuplicateAndPersistence() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let added = try store.add(
            title: "我的函数", summary: "说明",
            category: .declarations, scope: .typeMember,
            trigger: "myfunc",
            body: "func <#name#>() {\n    <#body#>\n}"
        )
        XCTAssertTrue(added.isUserDefined)
        XCTAssertEqual(store.userSnippets.count, 1)
        XCTAssertEqual(
            store.allSnippets.first?.id, added.id,
            "用户片段排在内置前面"
        )

        // 编辑：改标题与正文，触发词保持自己的不算冲突。
        var edited = added
        edited.titleZH = "改名后的函数"
        edited.body = "func <#name#>() {}"
        XCTAssertTrue(try store.update(edited))
        XCTAssertEqual(
            store.snippet(id: added.id)?.titleZH, "改名后的函数"
        )
        XCTAssertEqual(
            store.snippet(id: added.id)?.titleEN, "改名后的函数"
        )
        // 内置片段改不了、删不掉。
        let builtIn = MXCodeSnippetCatalog.builtIns[0]
        XCTAssertFalse(try store.update(builtIn))
        XCTAssertFalse(store.delete(id: builtIn.id))

        // 复制内置：触发词自动加后缀避冲突，分类落到我的。
        let funcSnippet = MXCodeSnippetCatalog.builtIns.first {
            $0.trigger == "func"
        }!
        let copy = try store.duplicate(funcSnippet)
        XCTAssertTrue(copy.isUserDefined)
        XCTAssertEqual(copy.category, .custom)
        XCTAssertEqual(copy.trigger, "func2")
        XCTAssertEqual(copy.body, funcSnippet.body)
        XCTAssertTrue(copy.titleZH.hasSuffix("副本"))
        // 再复制一次后缀继续找空位。
        let copy2 = try store.duplicate(funcSnippet)
        XCTAssertEqual(copy2.trigger, "func3")

        // 收藏与最近。
        XCTAssertTrue(store.toggleFavorite(id: added.id))
        XCTAssertTrue(store.toggleFavorite(id: builtIn.id))
        XCTAssertTrue(store.isFavorite(id: added.id))
        XCTAssertTrue(store.toggleFavorite(id: added.id))
        XCTAssertFalse(store.isFavorite(id: added.id))
        XCTAssertFalse(store.toggleFavorite(id: "不存在"))
        store.recordUse(id: added.id)
        store.recordUse(id: builtIn.id)
        store.recordUse(id: added.id)
        XCTAssertEqual(
            store.recentIDs, [added.id, builtIn.id],
            "重复使用移到最前、不产生两条"
        )
        store.recordUse(id: "不存在")
        XCTAssertEqual(store.recentIDs.count, 2)

        // 落盘重读一致。
        let reloaded = MXSnippetStore(storageURL: store.storageURL)
        XCTAssertEqual(reloaded.userSnippets, store.userSnippets)
        XCTAssertEqual(reloaded.favoriteIDs, store.favoriteIDs)
        XCTAssertEqual(reloaded.recentIDs, store.recentIDs)
        XCTAssertNil(reloaded.lastPersistenceError)

        // 删除连带清收藏/最近。
        store.toggleFavorite(id: added.id)
        XCTAssertTrue(store.delete(id: added.id))
        XCTAssertNil(store.snippet(id: added.id))
        XCTAssertFalse(store.favoriteIDs.contains(added.id))
        XCTAssertFalse(store.recentIDs.contains(added.id))
        XCTAssertFalse(store.delete(id: added.id))
    }

    func testStoreRecentCapAndCorruptFile() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        for snippet in MXCodeSnippetCatalog.builtIns {
            store.recordUse(id: snippet.id)
        }
        XCTAssertEqual(
            store.recentIDs.count, MXSnippetStore.maxRecent
        )
        XCTAssertEqual(
            store.recentIDs.first,
            MXCodeSnippetCatalog.builtIns.last?.id
        )

        // 损坏文件：按空启动、不崩、错误留痕，之后能正常写。
        let corruptURL = directory.appendingPathComponent(
            "corrupt.json"
        )
        try Data("不是 JSON".utf8).write(to: corruptURL)
        let corrupt = MXSnippetStore(storageURL: corruptURL)
        XCTAssertTrue(corrupt.userSnippets.isEmpty)
        XCTAssertNotNil(corrupt.lastPersistenceError)
        _ = try corrupt.add(title: "恢复", body: "print(1)")
        let reloaded = MXSnippetStore(storageURL: corruptURL)
        XCTAssertEqual(reloaded.userSnippets.count, 1)
        XCTAssertNil(reloaded.lastPersistenceError)
    }

    // MARK: - 插入与占位符跳转

    func testInsertReindentsAndSelectsPlaceholder() {
        let text = "struct A {\n    \n}\n"
        // 光标在第二行缩进末尾（偏移 15）。
        let insertion = MXSnippetInserter.insert(
            body: "func <#name#>() {\n    <#body#>\n}",
            into: text,
            replacing: NSRange(location: 15, length: 0)
        )
        XCTAssertEqual(
            insertion.text,
            "struct A {\n    func <#name#>() {\n        <#body#>\n    }\n}\n"
        )
        XCTAssertEqual(
            (insertion.text as NSString)
                .substring(with: insertion.selection),
            "<#name#>"
        )
        XCTAssertEqual(insertion.placeholderRanges.count, 2)
        XCTAssertEqual(
            (insertion.text as NSString).substring(
                with: insertion.placeholderRanges[1]
            ),
            "<#body#>"
        )
    }

    func testInsertReplacesSelectionAndClamps() {
        // 替换选区；无占位符时光标落在插入末尾。
        let replaced = MXSnippetInserter.insert(
            body: "print(1)",
            into: "let x = OLD\n",
            replacing: NSRange(location: 8, length: 3)
        )
        XCTAssertEqual(replaced.text, "let x = print(1)\n")
        XCTAssertEqual(
            replaced.selection,
            NSRange(location: 16, length: 0)
        )
        // 选区越界钳制，不崩。
        let clamped = MXSnippetInserter.insert(
            body: "x",
            into: "ab",
            replacing: NSRange(location: 99, length: 99)
        )
        XCTAssertEqual(clamped.text, "abx")
        // 正文尾换行去掉，不多空一行。
        let trimmed = MXSnippetInserter.insert(
            body: "a\nb\n",
            into: "",
            replacing: NSRange(location: 0, length: 0)
        )
        XCTAssertEqual(trimmed.text, "a\nb")
        // 中文与 emoji 偏移按 UTF-16 算，占位符区间对得上。
        let unicode = MXSnippetInserter.insert(
            body: "<#值#>",
            into: "注释🙂 ",
            replacing: NSRange(
                location: ("注释🙂 " as NSString).length, length: 0
            )
        )
        XCTAssertEqual(
            (unicode.text as NSString)
                .substring(with: unicode.selection),
            "<#值#>"
        )
    }

    func testNextPlaceholderNavigation() {
        let text = "func <#name#>(<#params#>) {\n    <#body#>\n}"
        let placeholders = MXSnippetInserter.placeholderRanges(
            in: text
        )
        XCTAssertEqual(placeholders.count, 3)
        // 选区正好是第一个 → 跳第二个。
        XCTAssertEqual(
            MXSnippetInserter.nextPlaceholder(
                in: text, selection: placeholders[0]
            ),
            placeholders[1]
        )
        // 最后一个 → 绕回第一个。
        XCTAssertEqual(
            MXSnippetInserter.nextPlaceholder(
                in: text, selection: placeholders[2]
            ),
            placeholders[0]
        )
        // 光标落在占位符内部 → 先整选它。
        XCTAssertEqual(
            MXSnippetInserter.nextPlaceholder(
                in: text,
                selection: NSRange(
                    location: placeholders[1].location + 2,
                    length: 0
                )
            ),
            placeholders[1]
        )
        // 光标在文首 → 第一个。
        XCTAssertEqual(
            MXSnippetInserter.nextPlaceholder(
                in: text,
                selection: NSRange(location: 0, length: 0)
            ),
            placeholders[0]
        )
        // 没有占位符 → nil。
        XCTAssertNil(MXSnippetInserter.nextPlaceholder(
            in: "let x = 1",
            selection: NSRange(location: 0, length: 0)
        ))
        // 写错的占位符不算。
        XCTAssertTrue(MXSnippetInserter.placeholderRanges(
            in: "let x = <#oops"
        ).isEmpty)
    }

    func testDedentedSelectionBody() {
        XCTAssertEqual(
            MXSnippetInserter.dedented(
                "    func a() {\n        print(1)\n    }"
            ),
            "func a() {\n    print(1)\n}"
        )
        // 空行不参与共同缩进、首尾空行去掉。
        XCTAssertEqual(
            MXSnippetInserter.dedented(
                "\n\tlet x = 1\n\n\tlet y = 2\n"
            ),
            "let x = 1\n\nlet y = 2"
        )
        // 无共同缩进原样保留。
        XCTAssertEqual(
            MXSnippetInserter.dedented("let x = 1\n    let y = 2"),
            "let x = 1\n    let y = 2"
        )
        XCTAssertEqual(MXSnippetInserter.dedented("  \n "), "")
    }

    // MARK: - .codesnippet 往返

    func testCodeSnippetFileRoundTrip() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try store.add(
            title: "我的片段", summary: "说明文字",
            scope: .codeBlock, trigger: "mine",
            body: "print(<#value#>)"
        )
        let data = try MXCodeSnippetFile.data(for: original)
        // 导出的 plist 带 Xcode 的键。
        let dict = try PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        ) as? [String: Any]
        XCTAssertEqual(
            dict?["IDECodeSnippetTitle"] as? String, "我的片段"
        )
        XCTAssertEqual(
            dict?["IDECodeSnippetCompletionPrefix"] as? String,
            "mine"
        )
        XCTAssertEqual(
            dict?["IDECodeSnippetLanguage"] as? String,
            "Xcode.SourceCodeLanguage.Swift"
        )
        XCTAssertEqual(
            dict?["IDECodeSnippetCompletionScopes"] as? [String],
            ["CodeBlock"]
        )
        XCTAssertEqual(
            dict?["IDECodeSnippetVersion"] as? Int, 2
        )
        // 解析回来字段一致（id 是 UUID、原样保留）。
        let parsed = try MXCodeSnippetFile.parse(data: data)
        XCTAssertEqual(parsed.id, original.id)
        XCTAssertEqual(parsed.titleZH, "我的片段")
        XCTAssertEqual(parsed.summaryZH, "说明文字")
        XCTAssertEqual(parsed.trigger, "mine")
        XCTAssertEqual(parsed.scope, .codeBlock)
        XCTAssertEqual(parsed.body, "print(<#value#>)")
        XCTAssertTrue(parsed.isUserDefined)
        XCTAssertEqual(parsed.category, .custom)
        // 文件名清洗路径字符。
        var slash = original
        slash.titleZH = "a/b:c"
        XCTAssertEqual(
            MXCodeSnippetFile.fileName(for: slash),
            "a b c.codesnippet"
        )
    }

    func testCodeSnippetImportOutcomesAndErrors() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        // Xcode 形态的片段（作用域 ClassImplementation）。
        let xcodeDict: [String: Any] = [
            "IDECodeSnippetCompletionPrefix": "xcodeone",
            "IDECodeSnippetCompletionScopes": ["ClassImplementation"],
            "IDECodeSnippetContents": "var <#name#> = <#value#>",
            "IDECodeSnippetIdentifier":
                "12345678-1234-1234-1234-1234567890AB",
            "IDECodeSnippetLanguage":
                "Xcode.SourceCodeLanguage.Swift",
            "IDECodeSnippetSummary": "from Xcode",
            "IDECodeSnippetTitle": "Xcode 片段",
            "IDECodeSnippetUserSnippet": true,
            "IDECodeSnippetVersion": 2,
        ]
        let xcodeData = try PropertyListSerialization.data(
            fromPropertyList: xcodeDict, format: .xml, options: 0
        )
        let outcome = try store.importCodeSnippet(data: xcodeData)
        XCTAssertFalse(outcome.triggerCleared)
        XCTAssertEqual(outcome.snippet.scope, .typeMember)
        XCTAssertEqual(outcome.snippet.trigger, "xcodeone")
        // 同一份再导入：id 撞了换新 id、触发词冲突清空，
        // 片段照常入库并明说。
        let again = try store.importCodeSnippet(data: xcodeData)
        XCTAssertTrue(again.triggerCleared)
        XCTAssertEqual(again.snippet.trigger, "")
        XCTAssertNotEqual(again.snippet.id, outcome.snippet.id)
        XCTAssertEqual(store.userSnippets.count, 2)

        // 非 plist / 无正文 / 非 Swift 语言都如实报错。
        XCTAssertThrowsError(try store.importCodeSnippet(
            data: Data("hello".utf8)
        )) {
            XCTAssertEqual(
                $0 as? MXCodeSnippetFileError,
                .notAPropertyList
            )
        }
        let noBody = try PropertyListSerialization.data(
            fromPropertyList: ["IDECodeSnippetTitle": "x"],
            format: .xml, options: 0
        )
        XCTAssertThrowsError(try store.importCodeSnippet(
            data: noBody
        )) {
            XCTAssertEqual(
                $0 as? MXCodeSnippetFileError, .missingContents
            )
        }
        let objc = try PropertyListSerialization.data(
            fromPropertyList: [
                "IDECodeSnippetContents": "NSLog(@\"hi\");",
                "IDECodeSnippetLanguage":
                    "Xcode.SourceCodeLanguage.Objective-C",
            ],
            format: .xml, options: 0
        )
        XCTAssertThrowsError(try store.importCodeSnippet(
            data: objc
        )) {
            guard case .unsupportedLanguage =
                $0 as? MXCodeSnippetFileError else {
                return XCTFail("应为 unsupportedLanguage，实际 \($0)")
            }
        }
        XCTAssertEqual(
            store.userSnippets.count, 2, "失败导入不入库"
        )
    }

    // MARK: - 补全接入与命令登记

    func testCompletionIncludesUserSnippets() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let mine = try store.add(
            title: "我的日志", trigger: "mylog",
            body: "print(\"[LOG] <#msg#>\")"
        )
        _ = try store.add(
            title: "无触发词", trigger: "", body: "print(0)"
        )
        let items = CompletionEngine.completions(
            for: CompletionContext(
                prefix: "mylo",
                range: NSRange(location: 0, length: 4),
                isMemberAccess: false
            ),
            index: .empty,
            snippets: store.allSnippets
        )
        let item = items.first { $0.kind == .snippet }
        XCTAssertEqual(item?.label, "mylog")
        XCTAssertEqual(item?.snippetID, mine.id)
        XCTAssertEqual(item?.detail, "代码片段 · 我的日志")
        // 补全插入多行片段同样按光标行缩进平移。
        let funcItem = CompletionEngine.completions(
            for: CompletionContext(
                prefix: "fun",
                range: NSRange(location: 4, length: 3),
                isMemberAccess: false
            ),
            index: .empty,
            snippets: store.allSnippets
        ).first { $0.kind == .snippet && $0.label == "func" }
        let applied = CompletionEngine.applying(
            funcItem!, to: "    fun",
            replacing: NSRange(location: 4, length: 3)
        )
        XCTAssertEqual(
            applied.text,
            "    func <#name#>(<#params#>) {\n        <#body#>\n    }"
        )
        XCTAssertEqual(
            (applied.text as NSString)
                .substring(with: applied.selection),
            "<#name#>"
        )
    }

    func testSnippetCommandsRegistered() {
        let library = MXCommandRegistry.command(
            for: .openSnippetLibrary
        )
        XCTAssertEqual(library?.shortcut?.displayText, "⇧⌘L")
        XCTAssertEqual(library?.category, .editing)
        XCTAssertTrue(
            MXCommandID.openSnippetLibrary.isEditorCommand
        )
        XCTAssertTrue(
            MXCommandID.createSnippetFromSelection.isEditorCommand
        )
        XCTAssertTrue(
            MXCommandID.nextSnippetPlaceholder.isEditorCommand
        )
        XCTAssertNotNil(MXCommandRegistry.command(
            for: .createSnippetFromSelection
        ))
        XCTAssertNotNil(MXCommandRegistry.command(
            for: .nextSnippetPlaceholder
        ))
        // 快捷键不与已有命令冲突（登记表自查）。
        XCTAssertTrue(
            MXCommandRegistry.shortcutConflicts().isEmpty
        )
        // 帮助里有片段库文章。
        XCTAssertNotNil(MXHelpGuide.topic(id: "code-snippets"))
    }
}
