import XCTest
@testable import MiniXcode

/// Necessary functional tests only: signing slots, breakpoints/stepping,
/// and project template generation + persistence.
final class ArchiveTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func days(_ value: Int, from date: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: value, to: date)!
    }

    // MARK: Archive slots (xip/aea 槽位)

    func testArchiveSlotsDefaultEmptyAndNotReady() {
        let slots = ArchiveSlotCatalog.defaultSlots()
        XCTAssertEqual(slots.count, ArchiveSlotKind.allCases.count)
        XCTAssertTrue(slots.allSatisfy { $0.state == .empty && !$0.isReady })
        let readiness = ArchiveSlotCatalog.readiness(of: slots)
        XCTAssertFalse(readiness.canCompile)
        XCTAssertFalse(readiness.canSign)
        XCTAssertEqual(
            Set(readiness.missingForCompile),
            Set(ArchiveSlotKind.allCases.filter(\.isRequiredForCompile))
        )
    }

    func testArchiveSlotsAllReadyCanCompileAndSign() {
        var slots = ArchiveSlotCatalog.defaultSlots()
        for kind in ArchiveSlotKind.allCases {
            slots = ArchiveSlotCatalog.applying(
                ArchiveSlot(kind: kind, state: .ready, version: "27.3"),
                to: slots
            )
        }
        let readiness = ArchiveSlotCatalog.readiness(of: slots)
        XCTAssertTrue(readiness.canCompile)
        XCTAssertTrue(readiness.canSign)
        XCTAssertEqual(
            ArchiveSlotCatalog.slot(.sdk, in: slots)?.versionDisplayText,
            "27.3"
        )
    }

    func testArchiveSlotPathSafetyAndFormatDetection() {
        XCTAssertTrue(ArchiveSlot.isSafeRelativePath("iPhoneOS.sdk"))
        XCTAssertTrue(ArchiveSlot.isSafeRelativePath("SDKs/iPhoneOS.sdk"))
        XCTAssertFalse(ArchiveSlot.isSafeRelativePath("../escape"))
        XCTAssertFalse(ArchiveSlot.isSafeRelativePath("/absolute"))
        XCTAssertFalse(ArchiveSlot.isSafeRelativePath(""))
        XCTAssertEqual(ArchiveSourceFormat.fromFileExtension("AEA"), .aea)
        XCTAssertEqual(ArchiveSourceFormat.fromFileExtension("xip"), .xip)
        XCTAssertEqual(ArchiveSourceFormat.fromFileExtension("zip"), .unknown)
    }

    func testArchiveSlotManifestRoundTrip() throws {
        let manifest = ArchiveSlotManifest(
            xcodeVersion: "27.3",
            slots: ArchiveSlotCatalog.applying(
                ArchiveSlot(
                    kind: .sdk,
                    state: .ready,
                    version: "27.3",
                    installedRelativePath: "iPhoneOS.sdk",
                    installedAt: now
                ),
                to: ArchiveSlotCatalog.defaultSlots()
            ),
            updatedAt: now
        )
        let decoded = try ArchiveSlotManifest.decodedJSON(from: manifest.encodedJSON())
        XCTAssertEqual(decoded, manifest)
        XCTAssertFalse(decoded.readiness.canCompile)
    }

    // MARK: Signing slots & 7-day renewal

    func testSigningSlotsStartEmpty() {
        let manager = SigningManager()
        XCTAssertEqual(manager.slots.count, SigningSlotKind.allCases.count)
        XCTAssertTrue(manager.installedSlots.isEmpty)
        XCTAssertEqual(
            manager.slot(for: .certificate).status(now: now, isPaidDeveloper: false),
            .empty
        )
        let assessment = manager.renewalAssessment(now: now)
        XCTAssertEqual(assessment.urgency, .notInstalled)
        XCTAssertFalse(assessment.shouldRemindNow)
    }

    func testFreeProfileExpiresInSevenDaysAndReminds() {
        let manager = SigningManager()
        let result = manager.installSlot(
            kind: .provisioningProfile,
            displayName: "Free Profile",
            issuedAt: now
        )
        guard case .success(let slot) = result else {
            return XCTFail("installSlot should succeed")
        }
        XCTAssertEqual(slot.effectiveExpiry(isPaidDeveloper: false), days(7, from: now))
        XCTAssertEqual(slot.daysRemaining(now: now, isPaidDeveloper: false), 7)

        // Fresh: no reminder. 2 days left: warning. 1 day: critical.
        XCTAssertEqual(manager.renewalAssessment(now: now).urgency, .none)
        XCTAssertFalse(manager.shouldRemind(now: now))
        XCTAssertEqual(manager.renewalAssessment(now: days(5, from: now)).urgency, .warning)
        XCTAssertTrue(manager.shouldRemind(now: days(5, from: now)))
        XCTAssertEqual(manager.renewalAssessment(now: days(6, from: now)).urgency, .critical)

        // Past expiry: expired, and slot status agrees.
        let afterExpiry = days(7, from: now).addingTimeInterval(60)
        XCTAssertEqual(manager.renewalAssessment(now: afterExpiry).urgency, .expired)
        XCTAssertEqual(
            manager.slot(for: .provisioningProfile)
                .status(now: afterExpiry, isPaidDeveloper: false),
            .expired
        )
    }

    func testReminderDatesAreTwoDaysOneDayAndExpiry() {
        let expiry = days(7, from: now)
        let reminders = SigningManager.reminderDates(expiry: expiry, now: now)
        XCTAssertEqual(reminders, [days(5, from: now), days(6, from: now), expiry])
        // Past reminders are dropped.
        XCTAssertEqual(
            SigningManager.reminderDates(expiry: expiry, now: days(6, from: now)),
            [days(6, from: now), expiry]
        )
    }

    func testClearSlotAndSlotPersistenceRoundTrip() throws {
        let manager = SigningManager()
        _ = manager.installSlot(
            kind: .certificate,
            displayName: "Dev Cert",
            issuedAt: now,
            expiresAt: days(7, from: now)
        )
        let data = try manager.encodeSlots()
        let restored = SigningManager()
        try restored.loadSlots(from: data)
        XCTAssertEqual(restored.slot(for: .certificate).displayName, "Dev Cert")
        XCTAssertTrue(restored.slot(for: .certificate).isInstalled)

        restored.clearSlot(kind: .certificate)
        XCTAssertFalse(restored.slot(for: .certificate).isInstalled)
    }

    func testSignInRejectsInvalidInputBeforeContactingApple() async {
        let manager = SigningManager()
        XCTAssertTrue(manager.isRealAppleServiceConnected)
        let server = URL(string: "https://ani.example")!

        let badEmail = await manager.signIn(
            email: "not-an-email", password: "secret",
            anisetteServerURL: server, bundleIdentifier: "com.example.app"
        )
        guard case .failure(.invalidEmail) = badEmail else {
            return XCTFail("invalid email should be rejected, got \(badEmail)")
        }
        XCTAssertFalse(manager.loginState.isSignedIn)

        let emptyPassword = await manager.signIn(
            email: "dev@example.com", password: "",
            anisetteServerURL: server, bundleIdentifier: "com.example.app"
        )
        guard case .failure(.emptyPassword) = emptyPassword else {
            return XCTFail("empty password should be rejected, got \(emptyPassword)")
        }

        let missingBundleID = await manager.signIn(
            email: "dev@example.com", password: "secret",
            anisetteServerURL: server, bundleIdentifier: nil
        )
        guard case .failure(.invalidBundleIdentifier(_)) = missingBundleID else {
            return XCTFail("missing bundle ID should be rejected, got \(missingBundleID)")
        }
        XCTAssertFalse(manager.loginState.isSignedIn)
    }

    // MARK: Breakpoints & stepping state machine

    func testBreakpointToggleAddAndRemove() {
        let engine = DebuggerEngine()
        let added = engine.toggleBreakpoint(filePath: "ContentView.swift", line: 10)
        XCTAssertNotNil(added)
        XCTAssertEqual(engine.breakpoints.count, 1)
        // Adding the same line again does not duplicate.
        _ = engine.addBreakpoint(filePath: "ContentView.swift", line: 10)
        XCTAssertEqual(engine.breakpoints.count, 1)

        let removed = engine.toggleBreakpoint(filePath: "ContentView.swift", line: 10)
        XCTAssertNil(removed)
        XCTAssertTrue(engine.breakpoints.isEmpty)
    }

    func testSteppingStateMachineTransitions() {
        let engine = DebuggerEngine()
        XCTAssertFalse(engine.isRealBackendAttached)
        // Cannot step / pause / resume before starting.
        XCTAssertFalse(engine.stepOver())
        XCTAssertFalse(engine.pause())
        XCTAssertFalse(engine.resume())

        XCTAssertTrue(engine.start(at: SourceLocation(filePath: "ContentView.swift", line: 5)))
        XCTAssertEqual(engine.state, .running)
        XCTAssertFalse(engine.start()) // already running
        XCTAssertFalse(engine.stepOver()) // must pause first

        XCTAssertTrue(engine.pause())
        XCTAssertTrue(engine.state.isPaused)
        XCTAssertTrue(engine.stepOver())
        XCTAssertEqual(engine.currentLocation?.line, 6)
        XCTAssertEqual(engine.state, .paused(.step))

        XCTAssertTrue(engine.resume())
        XCTAssertEqual(engine.state, .running)
        XCTAssertTrue(engine.stop())
        XCTAssertEqual(engine.state, .finished(exitCode: nil))
    }

    func testBreakpointHitPausesAndCounts() {
        let engine = DebuggerEngine()
        engine.addBreakpoint(filePath: "ContentView.swift", line: 7)
        XCTAssertTrue(engine.start(at: SourceLocation(filePath: "ContentView.swift", line: 5)))
        XCTAssertTrue(engine.pause())
        XCTAssertTrue(engine.stepOver()) // -> line 6, plain step pause
        XCTAssertEqual(engine.state, .paused(.step))
        XCTAssertTrue(engine.stepInto()) // -> line 7, breakpoint
        guard case .paused(.breakpoint) = engine.state else {
            return XCTFail("expected breakpoint pause, got \(engine.state)")
        }
        XCTAssertEqual(
            engine.breakpoint(filePath: "ContentView.swift", line: 7)?.hitCount,
            1
        )

        // Disabled breakpoints never pause.
        let other = DebuggerEngine()
        let breakpoint = other.addBreakpoint(filePath: "A.swift", line: 1)
        other.setBreakpointEnabled(id: breakpoint.id, isEnabled: false)
        XCTAssertTrue(other.start())
        XCTAssertFalse(other.registerHit(at: SourceLocation(filePath: "A.swift", line: 1)))
        XCTAssertEqual(other.state, .running)
    }

    func testVariableSnapshotLookupFlattenAndWatch() {
        let engine = DebuggerEngine()
        let child = VariableSnapshot(name: "count", typeName: "Int", valueDescription: "3")
        let parent = VariableSnapshot(
            name: "self",
            typeName: "ContentView",
            valueDescription: "ContentView",
            children: [child]
        )
        engine.setSnapshot(variables: [parent], callStack: [])

        XCTAssertEqual(engine.variable(named: "count")?.valueDescription, "3")
        XCTAssertNil(engine.variable(named: "missing"))

        XCTAssertEqual(engine.flattenedVariables(expandedIDs: []).count, 1)
        let expanded = engine.flattenedVariables(expandedIDs: [parent.id])
        XCTAssertEqual(expanded.count, 2)
        XCTAssertEqual(expanded.last?.depth, 1)

        engine.addWatch(expression: "count")
        engine.addWatch(expression: "nope")
        let results = engine.evaluateWatches()
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results.first?.variable?.valueDescription, "3")
        XCTAssertNil(results.last?.variable)
    }

    // MARK: Template generation & persistence

    func testSwiftUITemplateGeneratesAppAndContentView() {
        let project = ProjectTemplateFactory.makeProject(name: "Demo", now: now)
        XCTAssertEqual(project.minimumOSVersion, "16.0")
        XCTAssertEqual(project.bundleIdentifier, "com.minixcode.demo")

        let appFile = project.file(atPath: "DemoApp.swift")
        XCTAssertNotNil(appFile)
        XCTAssertTrue(appFile?.content.contains("@main") == true)
        XCTAssertTrue(appFile?.content.contains("struct DemoApp: App") == true)

        let contentView = project.file(atPath: "ContentView.swift")
        XCTAssertNotNil(contentView)
        XCTAssertTrue(contentView?.content.contains("struct ContentView: View") == true)
        XCTAssertTrue(contentView?.content.contains("Demo") == true)
    }

    func testTemplateSanitizesProjectNames() {
        XCTAssertEqual(ProjectTemplateFactory.sanitizedTypeName(from: "My Cool App"), "MyCoolApp")
        XCTAssertEqual(ProjectTemplateFactory.sanitizedTypeName(from: "123"), "App123")
        XCTAssertEqual(ProjectTemplateFactory.sanitizedTypeName(from: "  "), "MyApp")

        let project = ProjectTemplateFactory.makeProject(name: "My Cool App", now: now)
        XCTAssertNotNil(project.file(atPath: "MyCoolAppApp.swift"))
        XCTAssertEqual(project.bundleIdentifier, "com.minixcode.mycoolapp")
    }

    func testProjectStorePersistenceRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiniXcodeTests-\(UUID().uuidString)", isDirectory: true)
        let storageURL = directory.appendingPathComponent("projects.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ProjectStore(storageURL: storageURL)
        XCTAssertTrue(store.projects.isEmpty)
        let project = try store.createProject(name: "Demo", now: now)
        XCTAssertEqual(store.selectedProjectID, project.id)

        // A fresh store over the same file sees the project and its files.
        let reloaded = ProjectStore(storageURL: storageURL)
        XCTAssertEqual(reloaded.projects.count, 1)
        XCTAssertEqual(reloaded.projects.first?.name, "Demo")
        XCTAssertNotNil(reloaded.projects.first?.file(atPath: "ContentView.swift"))

        // Editing a file persists too.
        let fileID = try XCTUnwrap(reloaded.projects.first?.file(atPath: "ContentView.swift")?.id)
        try reloaded.updateFileContent(
            projectID: project.id,
            fileID: fileID,
            content: "// edited",
            now: days(1, from: now)
        )
        let reloadedAgain = ProjectStore(storageURL: storageURL)
        XCTAssertEqual(
            reloadedAgain.projects.first?.file(atPath: "ContentView.swift")?.content,
            "// edited"
        )

        try reloadedAgain.deleteProject(id: project.id)
        XCTAssertTrue(ProjectStore(storageURL: storageURL).projects.isEmpty)
    }

    func testProjectStoreRejectsEmptyNameAndDuplicateFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiniXcodeTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProjectStore(
            storageURL: directory.appendingPathComponent("projects.json")
        )
        XCTAssertThrowsError(try store.createProject(name: "   ")) { error in
            XCTAssertEqual(error as? ProjectStoreError, .emptyName)
        }
        let project = try store.createProject(name: "Demo", now: now)
        XCTAssertThrowsError(
            try store.addFile(projectID: project.id, relativePath: "ContentView.swift")
        ) { error in
            XCTAssertEqual(
                error as? ProjectStoreError,
                .duplicatePath("ContentView.swift")
            )
        }
    }

    // MARK: Workspace integration（ProjectStore/Debugger/Signing/槽位打通）

    private func makeWorkspace() -> (WorkspaceStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiniXcodeTests-\(UUID().uuidString)", isDirectory: true)
        let workspace = WorkspaceStore(
            projectStore: ProjectStore(
                storageURL: directory.appendingPathComponent("projects.json")
            ),
            signingManager: SigningManager(),
            debugger: DebuggerEngine(),
            toolchainRoot: directory.appendingPathComponent("Toolchain", isDirectory: true)
        )
        return (workspace, directory)
    }

    func testWorkspaceStartsEmptyWithoutSampleData() {
        let (workspace, directory) = makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertNil(workspace.currentProject)
        XCTAssertTrue(workspace.rootNodes.isEmpty)
        XCTAssertFalse(workspace.toolchainReady)
        XCTAssertEqual(workspace.archiveSlots.count, ArchiveSlotKind.allCases.count)
    }

    func testWorkspaceTreeSaveAndBreakpointShareOneSource() throws {
        let (workspace, directory) = makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertTrue(workspace.createProject(name: "Demo", template: .swiftUIApp))
        XCTAssertEqual(workspace.currentProject?.name, "Demo")
        XCTAssertFalse(workspace.allFiles.isEmpty)

        workspace.addFile(path: "Views/HomeView.swift")
        let home = try XCTUnwrap(
            workspace.allFiles.first { $0.relativePath == "Views/HomeView.swift" }
        )
        XCTAssertEqual(workspace.selectedFile?.relativePath, "Views/HomeView.swift")
        // 文件夹节点由路径组件投影出来。
        XCTAssertTrue(workspace.rootNodes.first?.children.contains {
            $0.isFolder && $0.name == "Views"
        } == true)

        home.content = "// edited in editor"
        XCTAssertTrue(home.isDirty)
        workspace.save(home)
        XCTAssertFalse(home.isDirty)
        XCTAssertEqual(
            workspace.currentProject?.file(atPath: "Views/HomeView.swift")?.content,
            "// edited in editor"
        )

        // 断点只存 DebuggerEngine 一处，树/编辑器读的是同一份。
        workspace.toggleBreakpoint(node: home, line: 3)
        XCTAssertEqual(workspace.breakpointLines(for: home), [3])
        XCTAssertNotNil(
            workspace.debugger.breakpoint(filePath: "Views/HomeView.swift", line: 3)
        )
        workspace.toggleBreakpoint(node: home, line: 3)
        XCTAssertTrue(workspace.breakpointLines(for: home).isEmpty)
    }

    func testSigningMaterialsSyncIntoSigningToolsSlot() {
        let (workspace, directory) = makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        func signingToolsReady() -> Bool {
            ArchiveSlotCatalog.slot(.signingTools, in: workspace.archiveSlots)?.isReady == true
        }
        XCTAssertFalse(signingToolsReady())

        _ = workspace.signingManager.installSlot(
            kind: .certificate, displayName: "Apple Development",
            issuedAt: Date(), expiresAt: days(6, from: Date())
        )
        XCTAssertFalse(signingToolsReady(), "只有证书还不够")
        _ = workspace.signingManager.installSlot(
            kind: .provisioningProfile, displayName: "Demo Profile",
            issuedAt: Date(), expiresAt: days(6, from: Date())
        )
        XCTAssertTrue(signingToolsReady())
        XCTAssertTrue(workspace.signingReady)

        workspace.signingManager.clearSlot(kind: .certificate)
        XCTAssertFalse(signingToolsReady())
    }

    func testImportBogusArchiveFailsInspectWithoutFakingReady() throws {
        let (workspace, directory) = makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true
        )
        let bogus = directory.appendingPathComponent("Xcode.xip")
        try Data("not an archive at all".utf8).write(to: bogus)

        workspace.importArchive(url: bogus)
        let finished = expectation(description: "inspect finishes")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)

        guard case .failed = workspace.archiveState else {
            return XCTFail("假安装包应 inspect 失败，实际 \(workspace.archiveState)")
        }
        XCTAssertNil(workspace.archiveInfo)
        XCTAssertFalse(workspace.toolchainReady)
        XCTAssertTrue(workspace.archiveSlots.allSatisfy { !$0.isReady })
    }
}
