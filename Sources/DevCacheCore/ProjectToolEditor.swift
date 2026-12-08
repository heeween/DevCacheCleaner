import Foundation

struct ProjectToolEditor {
    private let fm = FileManager.default

    static func configuration(for project: CleanupProject, tool: ProjectTool) -> [URL] {
        let root = project.root
        switch tool {
        case .flutter:
            return [root.appendingPathComponent(".fvmrc"), root.appendingPathComponent("android/local.properties")]
        case .ndk:
            return ["build.gradle.kts", "build.gradle"].map { root.appendingPathComponent($0) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
        case .java:
            return ["gradle.properties", ".gradle/config.properties", ".idea/gradle.xml"].map { root.appendingPathComponent($0) }
        case .playwright:
            return ["package.json", "pnpm-lock.yaml"].map { root.appendingPathComponent($0) }
        }
    }

    func apply(_ change: ProjectToolChange) throws -> String {
        let root = change.project.root
        let version = change.destination
        guard change.project.tools.contains(version.tool), root.resolvingSymlinksInPath().path == root.path,
              !change.configurationFiles.isEmpty else { throw CleanupFailure("The project or tool change is unsupported.") }
        let files = change.configurationFiles
        let current = try Snapshot.capture(files, root: root)
        guard current == change.reviewedFiles else {
            throw CleanupFailure("Project files changed since this action was added. Add it again and review its changes.")
        }
        do {
            switch version.tool {
            case .flutter: try flutter(change)
            case .ndk: try ndk(change)
            case .java: try java(change)
            case .playwright: try playwright(change)
            }
        } catch {
            do {
                try Snapshot.restore(current, at: files)
                if version.tool == .playwright, let pnpm = CleanupCommand.find("pnpm"),
                   (try? CleanupCommand.run(pnpm, ["install", "--frozen-lockfile", "--ignore-scripts", "--offline"],
                                            directory: root, timeout: 90)) == nil {
                    throw CleanupFailure("Configuration was restored, but the prior local packages could not be restored. Run the project's frozen install.")
                }
            } catch let restoreError {
                throw CleanupFailure("\(error.localizedDescription) \(restoreError.localizedDescription)")
            }
            throw CleanupFailure("\(error.localizedDescription) The previous project configuration was restored.")
        }
        return "\(version.tool.rawValue) \(version.version) selected and verified."
    }

    private func flutter(_ change: ProjectToolChange) throws {
        let root = change.project.root
        let version = change.destination
        guard CleanupFiles.validFlutter(version.location), version.location.lastPathComponent == version.version,
              fm.fileExists(atPath: root.appendingPathComponent("pubspec.yaml").path) else {
            throw CleanupFailure("Flutter SDK or project is missing.")
        }
        let config = root.appendingPathComponent(".fvmrc")
        var values = CleanupFiles.json(config) ?? [:]
        if fm.fileExists(atPath: config.path) && CleanupFiles.json(config) == nil {
            throw CleanupFailure("The existing FVM configuration could not be read.")
        }
        if (values["flavors"] as? [String: Any])?.isEmpty == false {
            throw CleanupFailure("This FVM project has flavor-specific versions. Select a project without flavor overrides.")
        }
        values["flutter"] = version.version
        let data = try JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys])
        try (data + Data([0x0a])).write(to: config, options: .atomic)
        let local = root.appendingPathComponent("android/local.properties")
        try writeProperty("flutter.sdk", value: version.location.path, to: local)
        let output = try CleanupCommand.run(version.location.appendingPathComponent("bin/flutter").path,
                                            ["--version", "--machine"], directory: root, timeout: 120)
        guard let metadata = (try? JSONSerialization.jsonObject(with: Data(output.utf8))) as? [String: Any],
              metadata["frameworkVersion"] as? String == version.version,
              CleanupFiles.properties(local)["flutter.sdk"] == version.location.path,
              CleanupFiles.json(config)?["flutter"] as? String == version.version else {
            throw CleanupFailure("Flutter did not report the reviewed version.")
        }
    }

    private func ndk(_ change: ProjectToolChange) throws {
        let version = change.destination
        let module = change.project.root
        let root = CleanupFiles.gradleRoot(from: module)
        guard CleanupFiles.validNDKVersion(version.version),
              CleanupFiles.properties(version.location.appendingPathComponent("source.properties"))["Pkg.Revision"] == version.version,
              change.configurationFiles.count == 1, let file = change.configurationFiles.first,
              let source = CleanupFiles.text(file) else {
            throw CleanupFailure("A single editable NDK declaration and a complete installed NDK are required.")
        }
        let sdk = version.location.deletingLastPathComponent().deletingLastPathComponent()
        let local = CleanupFiles.properties(root.appendingPathComponent("local.properties"))
        let env = ProcessInfo.processInfo.environment
        let configured = local["sdk.dir"] ?? env["ANDROID_HOME"] ?? env["ANDROID_SDK_ROOT"] ??
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Android/sdk").path
        guard URL(fileURLWithPath: configured).resolvingSymlinksInPath().path == sdk.resolvingSymlinksInPath().path,
              local["ndk.dir"] == nil else {
            throw CleanupFailure("The selected NDK is outside this project's configured SDK, or this project uses ndk.dir.")
        }
        let expression = #"(?m)^([ \t]*ndkVersion[ \t]*(?:=[ \t]*)?)(?:["'][0-9.]+["']|flutter\.ndkVersion)([ \t]*(?://[^\n]*)?)$"#
        let regex = try NSRegularExpression(pattern: expression)
        let sourceRange = NSRange(source.startIndex..., in: source)
        guard regex.numberOfMatches(in: source, range: sourceRange) == 1 else {
            throw CleanupFailure("The build file does not have one supported ndkVersion declaration.")
        }
        let changed = regex.stringByReplacingMatches(in: source, range: sourceRange,
                                                     withTemplate: "$1\"" + version.version + "\"$2")
        try changed.write(to: file, atomically: true, encoding: .utf8)
        try verifyGradle(root: root, module: module, expectedNDK: version.version)
    }

    private func java(_ change: ProjectToolChange) throws {
        let root = change.project.root
        let version = change.destination
        guard CleanupFiles.javaVersion(version.location) == version.version else {
            throw CleanupFailure("The selected JDK is not installed.")
        }
        let criteria = root.appendingPathComponent("gradle/gradle-daemon-jvm.properties")
        guard !fm.fileExists(atPath: criteria.path) else {
            throw CleanupFailure("This project already uses Gradle daemon JVM criteria. This version of the editor cannot safely rewrite them.")
        }
        let local = root.appendingPathComponent(".gradle/config.properties")
        try writeProperty("java.home", value: version.location.path, to: local)
        try writeProperty("org.gradle.java.home", value: version.location.path,
                          to: root.appendingPathComponent("gradle.properties"))
        let idea = root.appendingPathComponent(".idea/gradle.xml")
        if fm.fileExists(atPath: idea.path) {
            guard let source = CleanupFiles.text(idea) else { throw CleanupFailure("Could not read Android Studio's Gradle settings.") }
            let pattern = #"(<option\s+name="gradleJvm"\s+value=")[^"]+(")"#
            let regex = try NSRegularExpression(pattern: pattern)
            let range = NSRange(source.startIndex..., in: source)
            if regex.numberOfMatches(in: source, range: range) > 0 {
                let updated = regex.stringByReplacingMatches(in: source, range: range,
                                                             withTemplate: #"$1#GRADLE_LOCAL_JAVA_HOME$2"#)
                try updated.write(to: idea, atomically: true, encoding: .utf8)
            }
        }
        try verifyJava(root: root, java: version.location)
    }

    private func verifyJava(root: URL, java: URL) throws {
        let wrapper = root.appendingPathComponent("gradlew")
        guard fm.isExecutableFile(atPath: wrapper.path), wrapper.resolvingSymlinksInPath().path == wrapper.path,
              CleanupFiles.properties(root.appendingPathComponent("gradle.properties"))["org.gradle.java.home"] == java.path,
              CleanupFiles.properties(root.appendingPathComponent(".gradle/config.properties"))["java.home"] == java.path else {
            throw CleanupFailure("The Gradle wrapper or project JDK settings could not be verified.")
        }
        var environment = CleanupCommand.commandEnvironment()
        environment["JAVA_HOME"] = java.path
        let output = try CleanupCommand.run(wrapper.path, ["--version"], directory: root,
                                            environment: environment, timeout: 100)
        if let daemon = output.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("Daemon JVM:") }) {
            let reported = daemon.dropFirst("Daemon JVM:".count).components(separatedBy: " (").first?
                .trimmingCharacters(in: .whitespaces) ?? ""
            guard reported.hasPrefix("/"),
                  URL(fileURLWithPath: reported).resolvingSymlinksInPath().path == java.resolvingSymlinksInPath().path else {
                throw CleanupFailure("Gradle reported a different daemon JDK.")
            }
            return
        }
        try verifyGradle(root: root, expectedJava: java)
    }

    private func playwright(_ change: ProjectToolChange) throws {
        let root = change.project.root
        let version = change.destination
        let manifest = root.appendingPathComponent("package.json")
        guard version.version.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) != nil,
              let browserRevision = version.browserRevision,
              let pnpm = CleanupCommand.find("pnpm"),
              let package = CleanupFiles.json(manifest),
              (package["packageManager"] as? String)?.hasPrefix("pnpm@") == true,
              let dependencies = package["devDependencies"] as? [String: Any],
              let prior = dependencies["playwright"] as? String,
              let source = CleanupFiles.text(manifest) else {
            throw CleanupFailure("A pnpm project with a direct Playwright dev dependency and a known browser revision is required.")
        }
        var ancestor = root
        while ancestor.path != "/" {
            if fm.fileExists(atPath: ancestor.appendingPathComponent("pnpm-workspace.yaml").path) {
                throw CleanupFailure("This project is part of a pnpm workspace. Shared lockfiles are outside the project-only scope.")
            }
            ancestor = ancestor.deletingLastPathComponent()
        }
        let expression = #"("playwright"\s*:\s*")"# + NSRegularExpression.escapedPattern(for: prior) + #"""#
        let regex = try NSRegularExpression(pattern: expression)
        let range = NSRange(source.startIndex..., in: source)
        let matches = regex.matches(in: source, range: range)
        guard matches.count == 1, let match = matches.first,
              let matchRange = Range(match.range, in: source),
              let prefix = Range(match.range(at: 1), in: source) else {
            throw CleanupFailure("Could not locate one exact Playwright dependency to edit.")
        }
        var updated = source
        updated.replaceSubrange(matchRange, with: String(source[prefix]) + version.version + "\"")
        try updated.write(to: manifest, atomically: true, encoding: .utf8)
        _ = try CleanupCommand.run(pnpm, ["install", "--lockfile-only", "--ignore-scripts"], directory: root, timeout: 120)
        _ = try CleanupCommand.run(pnpm, ["install", "--frozen-lockfile", "--ignore-scripts"], directory: root, timeout: 120)
        let entry = root.appendingPathComponent("node_modules/playwright/package.json")
        let installed = root.appendingPathComponent("node_modules/playwright").resolvingSymlinksInPath()
            .deletingLastPathComponent().appendingPathComponent("playwright-core").resolvingSymlinksInPath()
        guard CleanupFiles.json(entry)?["version"] as? String == version.version,
              CleanupFiles.browserRevisions(installed)["chromium"] == browserRevision,
              let node = CleanupCommand.find("node") else { throw CleanupFailure("Installed Playwright did not match the reviewed version.") }
        let probe = """
        const { chromium } = require('playwright');
        if (!chromium.executablePath().split(require('path').sep).includes('chromium-' + process.argv[1])) process.exit(2);
        (async () => {
          const browser = await chromium.launch({ headless: true, timeout: 10000 });
          try { const page = await browser.newPage(); await page.setContent('<title>Version check</title>'); }
          finally { await browser.close(); }
        })().catch(() => process.exit(3));
        """
        do {
            _ = try CleanupCommand.run(node, ["-e", probe, browserRevision], directory: root, timeout: 20)
        } catch {
            throw CleanupFailure("The selected Chromium revision did not launch. Check that its matching browser cache is installed.")
        }
    }

    private func verifyGradle(root: URL, module: URL? = nil,
                              expectedNDK: String? = nil, expectedJava: URL? = nil) throws {
        let wrapper = root.appendingPathComponent("gradlew")
        guard fm.isExecutableFile(atPath: wrapper.path), wrapper.resolvingSymlinksInPath().path == wrapper.path else {
            throw CleanupFailure("The project's Gradle wrapper could not be found.")
        }
        let script = """
        gradle.projectsEvaluated {
            def wanted = System.getProperty('devcache.module')
            if (wanted != null) {
                def selected = new File(wanted).canonicalPath
                def module = gradle.rootProject.allprojects.find { it.projectDir.canonicalPath == selected }
                def android = module?.extensions?.findByName('android')
                if (android == null || android.ndkVersion != System.getProperty('devcache.ndk')) {
                    throw new GradleException('NDK version verification failed')
                }
            }
            def wantedJava = System.getProperty('devcache.java')
            if (wantedJava != null && new File(System.getProperty('java.home')).canonicalPath != new File(wantedJava).canonicalPath) {
                throw new GradleException('Gradle JDK verification failed')
            }
            println('DEVCACHE_TOOL_VERIFIED')
        }
        """
        let probe = fm.temporaryDirectory.appendingPathComponent("DevCacheVerification-" + UUID().uuidString + ".gradle")
        try script.write(to: probe, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: probe) }
        var args = ["--init-script", probe.path, "--console=plain", "help"]
        var env = CleanupCommand.commandEnvironment()
        let config = CleanupFiles.properties(root.appendingPathComponent("gradle.properties"))
        let java = expectedJava?.path ?? config["org.gradle.java.home"] ??
            (try? CleanupCommand.run("/usr/libexec/java_home", ["-v", "17"], timeout: 4))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        if let java, !java.isEmpty { env["JAVA_HOME"] = java }
        if let expectedJava { args.append("-Ddevcache.java=" + expectedJava.resolvingSymlinksInPath().path) }
        if let module, let expectedNDK {
            args += ["-Ddevcache.module=" + module.path, "-Ddevcache.ndk=" + expectedNDK]
        }
        let output = try CleanupCommand.run(wrapper.path, args, directory: root, environment: env, timeout: 180)
        guard output.split(whereSeparator: \.isNewline).contains("DEVCACHE_TOOL_VERIFIED") else {
            throw CleanupFailure("Gradle did not verify the selected tool version.")
        }
    }

    private func writeProperty(_ name: String, value: String, to path: URL) throws {
        guard !value.contains("\n"), !value.contains("\r"), !value.contains("\\") else {
            throw CleanupFailure("The selected tool path cannot be written as a property.")
        }
        let prior = CleanupFiles.text(path) ?? ""
        let expression = #"(?m)^[ \t]*"# + NSRegularExpression.escapedPattern(for: name) + #"[ \t]*=.*$"#
        let regex = try NSRegularExpression(pattern: expression)
        let range = NSRange(prior.startIndex..., in: prior)
        let matches = regex.matches(in: prior, range: range)
        guard matches.count <= 1 else { throw CleanupFailure("The project has duplicate \(name) settings.") }
        let line = name + "=" + value
        var updated = prior
        if let match = matches.first, let subrange = Range(match.range, in: prior) {
            updated.replaceSubrange(subrange, with: line)
        } else {
            updated += (updated.isEmpty || updated.hasSuffix("\n") ? "" : "\n") + line + "\n"
        }
        try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try updated.write(to: path, atomically: true, encoding: .utf8)
    }
}

enum Snapshot {
    enum File: Equatable, Sendable {
        case absent
        case present(Data)
    }

    static func capture(_ urls: [URL], root: URL) throws -> [File] {
        try urls.map { url in
            guard url.path.hasPrefix(root.path + "/"), url.resolvingSymlinksInPath().path == url.path else {
                throw CleanupFailure("A project file points outside the reviewed path.")
            }
            guard FileManager.default.fileExists(atPath: url.path) else { return .absent }
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attrs[.type] as? FileAttributeType == .typeRegular,
                  let size = attrs[.size] as? NSNumber, size.uint64Value <= 16 * 1024 * 1024 else {
                throw CleanupFailure("A project configuration file is unreadable or too large.")
            }
            return .present(try Data(contentsOf: url))
        }
    }

    static func restore(_ files: [File], at urls: [URL]) throws {
        for (file, url) in zip(files, urls) {
            guard url.resolvingSymlinksInPath().path == url.path else {
                throw CleanupFailure("A file changed paths during verification. Review it before restoring.")
            }
            switch file {
            case .absent:
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            case .present(let data):
                if (try? Data(contentsOf: url)) != data { try data.write(to: url, options: .atomic) }
            }
        }
    }
}
