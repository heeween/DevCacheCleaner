import Foundation
import XCTest
@testable import DevCacheCore

final class CleanupWorkflowTests: XCTestCase {
    private func fixture(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("DevCacheCleanerTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    private func write(_ text: String, at path: String, under root: URL) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    private func item(_ name: String, kind: CleanupKind = .playwright, usage: CleanupUsage = .unknown,
                      dependencies: [CleanupDependency] = []) -> CleanupTarget {
        CleanupTarget(url: URL(fileURLWithPath: "/test/" + name), title: name, kind: kind,
                      bytes: 100, detail: "", usage: usage, dependencies: dependencies,
                      canRemove: true, identity: nil, rule: .playwright(revision: name))
    }

    func testKnownDependencyRequiresAnActualSwitch() throws {
        try fixture { root in
            let project = CleanupProject(root: root, tools: [.playwright])
            let target = item("1243", usage: .inUse, dependencies: [
                CleanupDependency("guide", project: root, tool: .playwright, requiredVersion: "1.63.0")
            ])
            XCTAssertNotNil(CleanupPlan(targets: [target], changes: []).steps.first?.blockedReason)
            let sameBrowser = ProjectToolChange(project: project, destination:
                .init(tool: .playwright, version: "1.63.1", location: root, browserRevision: "1243"))
            XCTAssertNotNil(CleanupPlan(targets: [target], changes: [sameBrowser]).steps.last?.blockedReason)
            let differentBrowser = ProjectToolChange(project: project, destination:
                .init(tool: .playwright, version: "1.62.0", location: root, browserRevision: "1234"))
            let plan = CleanupPlan(targets: [target], changes: [differentBrowser])
            XCTAssertEqual(plan.steps.last?.requires, [differentBrowser.id])
            XCTAssertNil(plan.steps.last?.blockedReason)
        }
    }

    func testPlanProtectsDestinationEvenWithoutAnExistingDependency() throws {
        try fixture { root in
            let project = CleanupProject(root: root, tools: [.playwright])
            let change = ProjectToolChange(project: project, destination:
                .init(tool: .playwright, version: "1.62.0", location: root, browserRevision: "1234"))
            let plan = CleanupPlan(targets: [item("1234"), item("1243")], changes: [change])
            XCTAssertNotNil(plan.steps.first { $0.id == "/test/1234" }?.blockedReason)
            XCTAssertNil(plan.steps.first { $0.id == "/test/1243" }?.blockedReason)
        }
    }

    func testFailureSkipsDependentsAndContinuesIndependentSteps() {
        let tool = item("tool", usage: .inUse, dependencies: [.init("prerequisite", removalTargetID: "/test/prerequisite")])
        let independent = item("independent")
        let prerequisite = item("prerequisite")
        let executor = CleanupExecutor { action in
            if action.path == prerequisite.id { throw CleanupFailure("Failed prerequisite") }
            return "Worked"
        }
        let results = executor.apply(CleanupPlan(targets: [tool, independent, prerequisite], changes: []))
        let byID = Dictionary(uniqueKeysWithValues: results.map { ($0.id, $0) })
        XCTAssertEqual(byID[prerequisite.id]?.outcome, .failed)
        XCTAssertEqual(byID[tool.id]?.outcome, .skipped)
        XCTAssertEqual(byID[independent.id]?.outcome, .succeeded)
        XCTAssertEqual(byID[independent.id]?.movedBytes, 100)
        XCTAssertEqual(byID[independent.id]?.deletedBytes, 0)
    }

    func testPermanentDeletionRequiresExactConfirmationAndLeavesOtherTrashItems() throws {
        try fixture { root in
            try write("selected", at: ".Trash/selected.txt", under: root)
            try write("keep", at: ".Trash/other.txt", under: root)
            let scanner = CleanupScanner(home: root, roots: [], includeSystemLocations: false)
            let target = try XCTUnwrap(scanner.scan().targets.first { $0.title == "selected.txt" })
            let operation = CleanupOperations(home: root)
            let plan = CleanupPlan(targets: [target], changes: [])
            XCTAssertEqual(operation.applyReviewed(plan, using: scanner).first?.outcome, .skipped)
            XCTAssertTrue(FileManager.default.fileExists(atPath: target.id))
            XCTAssertEqual(operation.applyReviewed(plan, using: scanner, confirmedPermanentlyDeleting: [target.id]).first?.outcome, .succeeded)
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.id))
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(".Trash/other.txt").path))
        }
    }

    func testAChangedTrashItemIsNotDeleted() throws {
        try fixture { root in
            try write("first", at: ".Trash/item", under: root)
            let scanner = CleanupScanner(home: root, roots: [], includeSystemLocations: false)
            let target = try XCTUnwrap(scanner.scan().targets.first { $0.title == "item" })
            try FileManager.default.moveItem(at: target.url, to: root.appendingPathComponent("original"))
            try write("replacement", at: ".Trash/item", under: root)
            let result = CleanupOperations(home: root).applyReviewed(
                CleanupPlan(targets: [target], changes: []), using: scanner,
                confirmedPermanentlyDeleting: [target.id]
            )
            XCTAssertEqual(result.first?.outcome, .skipped)
            XCTAssertEqual(try String(contentsOf: target.url, encoding: .utf8), "replacement")
        }
    }

    func testScanFindsSDKVersionsAndProjectAndAVDDependencies() throws {
        try fixture { root in
            try write("Pkg.Revision=28.2.13676358\n", at: "Library/Android/sdk/ndk/28.2.13676358/source.properties", under: root)
            try write("Pkg.Revision=27.0.12077973\n", at: "Library/Android/sdk/ndk/27.0.12077973/source.properties", under: root)
            try write("image", at: "Library/Android/sdk/system-images/android-34/google_apis/arm64-v8a/system.img", under: root)
            try write("target=android-34\n", at: ".android/avd/Phone.ini", under: root)
            try write("image.sysdir.1=system-images/android-34/google_apis/arm64-v8a/\n",
                      at: ".android/avd/Phone.avd/config.ini", under: root)
            try write("include(\":app\")\n", at: "Projects/MyApp/settings.gradle.kts", under: root)
            try write("plugins { id(\"com.android.application\") }\nandroid {\n    ndkVersion = \"28.2.13676358\"\n}\n",
                      at: "Projects/MyApp/app/build.gradle.kts", under: root)
            let scanner = CleanupScanner(home: root, roots: [root], includeSystemLocations: false)
            let scan = scanner.scan()
            let current = try XCTUnwrap(scan.targets.first { $0.title == "NDK 28.2.13676358" })
            let old = try XCTUnwrap(scan.targets.first { $0.title == "NDK 27.0.12077973" })
            let image = try XCTUnwrap(scan.targets.first { $0.title.hasPrefix("android-34") })
            XCTAssertEqual(current.usage, .inUse)
            XCTAssertEqual(current.dependencies.first?.project?.lastPathComponent, "app")
            XCTAssertEqual(old.usage, .unused)
            XCTAssertEqual(image.dependencies.first?.removalTargetID, root.appendingPathComponent(".android/avd/Phone.ini").path)
            XCTAssertEqual(scan.versions.filter { $0.tool == .ndk }.count, 2)
        }
    }

    func testFlutterChangeVerifiesAndRestoresThePreviousConfigurationOnFailure() throws {
        try fixture { root in
            let projectRoot = root.appendingPathComponent("project")
            let sdk = root.appendingPathComponent("3.44.1")
            try write("name: fixture\n", at: "project/pubspec.yaml", under: root)
            let local = "project/android/local.properties"
            try write("flutter.sdk=/old/flutter\nsdk.dir=/keep/sdk\n", at: local, under: root)
            let flutter = "3.44.1/bin/flutter"
            let executable = sdk.appendingPathComponent("bin/flutter")
            try write("#!/bin/sh\nprintf '%s\\n' '{\"frameworkVersion\":\"wrong\"}'\n",
                      at: flutter, under: root)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
            let project = CleanupProject(root: projectRoot, tools: [.flutter])
            let version = ProjectToolVersion(tool: .flutter, version: "3.44.1", location: sdk)
            XCTAssertThrowsError(try ProjectToolEditor().apply(.init(project: project, destination: version)))
            XCTAssertFalse(FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent(".fvmrc").path))
            XCTAssertEqual(CleanupFiles.properties(root.appendingPathComponent(local))["flutter.sdk"], "/old/flutter")
            try write("#!/bin/sh\nprintf '%s\\n' '{\"frameworkVersion\":\"3.44.1\"}'\n",
                      at: flutter, under: root)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
            _ = try ProjectToolEditor().apply(.init(project: project, destination: version))
            XCTAssertEqual(CleanupFiles.properties(root.appendingPathComponent(local))["flutter.sdk"], sdk.path)
            XCTAssertEqual(CleanupFiles.properties(root.appendingPathComponent(local))["sdk.dir"], "/keep/sdk")
            XCTAssertEqual(CleanupFiles.json(projectRoot.appendingPathComponent(".fvmrc"))?["flutter"] as? String, "3.44.1")
        }
    }

    func testChromeIndexReadsOriginAndRejectsPartitionedOrConflictingKeys() throws {
        try fixture { root in
            let index = root.appendingPathComponent("index.txt")
            func field(_ number: UInt8, _ value: String) -> Data {
                let bytes = Data(value.utf8)
                return Data([number << 3 | 2, UInt8(bytes.count)]) + bytes
            }
            try (field(1, "https://wrong.example") + field(2, "https://site.example/") +
                 field(3, "https://site.example/")).write(to: index)
            XCTAssertEqual(CleanupFiles.chromeOrigin(root), "https://site.example")
            try (field(2, "https://site.example/") + field(3, "https://site.example/^0https://other.example")).write(to: index)
            XCTAssertNil(CleanupFiles.chromeOrigin(root))
            try (field(2, "https://site.example/") + field(3, "https://other.example/")).write(to: index)
            XCTAssertNil(CleanupFiles.chromeOrigin(root))
        }
    }

    func testVSCodeRegistrationsOverrideAnObsoleteMarker() throws {
        try fixture { root in
            try write("{}", at: ".vscode/extensions/example.extension-1.0.0/package.json", under: root)
            try write("{}", at: ".vscode/extensions/example.extension-2.0.0/package.json", under: root)
            try write("{\"example.extension-1.0.0\":true}",
                      at: ".vscode/extensions/.obsolete", under: root)
            try write("[{\"relativeLocation\":\"example.extension-2.0.0\"}]",
                      at: ".vscode/extensions/extensions.json", under: root)
            try write("[{\"relativeLocation\":\"example.extension-1.0.0\"}]",
                      at: "Library/Application Support/Code/User/profiles/example/extensions.json", under: root)
            let inventory = CleanupScanner(home: root, roots: [], includeSystemLocations: false).scan()
            let obsolete = try XCTUnwrap(inventory.targets.first { $0.title == "example.extension-1.0.0" })
            XCTAssertEqual(obsolete.usage, .inUse)
            XCTAssertNotNil(CleanupPlan(targets: [obsolete], changes: []).steps.first?.blockedReason)
        }
    }
}
