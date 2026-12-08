import Foundation

struct ProjectDiscovery {
    var projects: [String: CleanupProject] = [:]
    var versions = Set<ProjectToolVersion>()
    var ndkUsers: [String: Set<CleanupDependency>] = [:]
    var browserUsers: [String: Set<CleanupDependency>] = [:]
    var androidSDKRoots = Set<URL>()
    var unresolvedNDK = false
    var unresolvedPlaywright = false
    var gaps: [String] = []
    var gapCount = 0
    let home: URL
    let fm = FileManager.default

    mutating func report(_ url: URL) {
        gapCount += 1
        if gaps.count < 40 { gaps.append(url.path) }
    }

    mutating func discover(_ roots: [URL]) {
        let skipNames: Set<String> = [
            ".git", ".svn", ".hg", "node_modules", ".pnpm", ".npm", ".Trash",
            ".build", ".gradle", ".dart_tool", ".pub-cache", ".m2", ".cache", ".venv", "venv", "__pycache__",
            "Pods", "DerivedData", ".Spotlight-V100", ".fseventsd", "Backups.backupdb"
        ]
        let runtimeDirectories = ["Library", "fvm/versions", "fvm/cache.git", ".fvm/versions", ".nvm/versions",
                                  ".rbenv/versions", ".cargo/registry", "go/pkg/mod"]
        let skipPaths = Set(["/System", "/dev", "/Volumes", "/private/var", "/Network",
                             "/opt/homebrew/Cellar", "/opt/homebrew/Caskroom", "/usr/local/Cellar"]
            + runtimeDirectories.map { home.appendingPathComponent($0).path })
        for root in roots {
            if Task.isCancelled { return }
            var errors: [URL] = []
            var errorCount = 0
            guard let enumerator = fm.enumerator(
                at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey],
                options: [], errorHandler: { url, _ in
                    errorCount += 1
                    if errors.count < 40 { errors.append(url) }
                    return true
                }
            ) else { report(root); continue }
            for case let file as URL in enumerator {
                if Task.isCancelled { return }
                guard let info = try? file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]) else {
                    report(file)
                    continue
                }
                if info.isSymbolicLink == true { enumerator.skipDescendants(); continue }
                if info.isDirectory == true {
                    if skipNames.contains(file.lastPathComponent) || skipPaths.contains(file.path) ||
                        info.isPackage == true || file.lastPathComponent.hasSuffix(".app") {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                switch file.lastPathComponent {
                case "package.json": readPlaywrightProject(file)
                case "build.gradle", "build.gradle.kts": readGradle(file)
                case "pubspec.yaml": readFlutter(file)
                default: break
                }
            }
            gapCount += errorCount
            gaps.append(contentsOf: errors.prefix(max(0, 40 - gaps.count)).map(\.path))
        }
    }

    mutating func addProject(_ root: URL, tool: ProjectTool) {
        let root = root.standardizedFileURL
        var project = projects[root.path] ?? CleanupProject(root: root, tools: [])
        project.tools.insert(tool)
        projects[root.path] = project
    }

    private mutating func readPlaywrightProject(_ file: URL) {
        guard let manifest = CleanupFiles.json(file) else { return }
        let libraries = ["playwright", "@playwright/test", "playwright-core"]
        let groups = ["dependencies", "devDependencies", "optionalDependencies"]
        guard groups.contains(where: { group in
            let deps = manifest[group] as? [String: Any] ?? [:]
            return libraries.contains { deps[$0] != nil }
        }) else { return }
        let root = file.deletingLastPathComponent()
        if let deps = manifest["devDependencies"] as? [String: Any], deps["playwright"] != nil,
           (manifest["packageManager"] as? String)?.hasPrefix("pnpm@") == true {
            addProject(root, tool: .playwright)
        }
        var descriptors = Set<URL>()
        let modules = root.appendingPathComponent("node_modules")
        descriptors.insert(modules.appendingPathComponent("playwright-core").resolvingSymlinksInPath())
        for name in libraries {
            let base = modules.appendingPathComponent(name).resolvingSymlinksInPath()
            descriptors.insert(base.appendingPathComponent("node_modules/playwright-core").resolvingSymlinksInPath())
            descriptors.insert(base.deletingLastPathComponent().appendingPathComponent("playwright-core").resolvingSymlinksInPath())
            if name == "@playwright/test" {
                let package = base.deletingLastPathComponent().deletingLastPathComponent()
                    .appendingPathComponent("playwright").resolvingSymlinksInPath()
                descriptors.insert(package.deletingLastPathComponent().appendingPathComponent("playwright-core").resolvingSymlinksInPath())
            }
        }
        let editable = projects[root.path]?.tools.contains(.playwright) == true &&
            groups.reduce(0) { count, group in
                let deps = manifest[group] as? [String: Any] ?? [:]
                return count + libraries.filter { deps[$0] != nil }.count
            } == 1
        var located = false
        for core in descriptors where CleanupFiles.json(core.appendingPathComponent("browsers.json")) != nil {
            located = true
            registerBrowser(core, name: root.path, project: editable ? root : nil)
        }
        if !located { unresolvedPlaywright = true }
    }

    mutating func registerBrowser(_ core: URL, name: String, project: URL? = nil, version: String? = nil) {
        let version = version ?? (CleanupFiles.json(core.appendingPathComponent("package.json"))?["version"] as? String)
        let revisions = CleanupFiles.browserRevisions(core)
        guard !revisions.isEmpty else { return }
        for revision in Set(revisions.values) {
            browserUsers[revision, default: []].insert(CleanupDependency(
                name, project: project, tool: project == nil ? nil : .playwright, requiredVersion: version
            ))
        }
        if let version, let revision = revisions["chromium"] {
            let value = ProjectToolVersion(tool: .playwright, version: version, location: core,
                                           browserRevision: revision)
            versions.insert(value)
        }
    }

    private mutating func readFlutter(_ file: URL) {
        let root = file.deletingLastPathComponent()
        guard CleanupFiles.text(file)?.range(of: #"(?m)^\s+sdk:\s*flutter\s*$"#, options: .regularExpression) != nil,
              fm.fileExists(atPath: root.appendingPathComponent("android").path) else { return }
        addProject(root, tool: .flutter)
    }

    private mutating func readGradle(_ file: URL) {
        guard let text = CleanupFiles.text(file) else { report(file); return }
        guard text.range(of: #"com\.android\.(application|library|dynamic-feature|test)|\bndkVersion\b"#,
                         options: .regularExpression) != nil else { return }
        let module = file.deletingLastPathComponent()
        let root = CleanupFiles.gradleRoot(from: module)
        let properties = CleanupFiles.properties(root.appendingPathComponent("local.properties"))
        if let path = properties["sdk.dir"], path.hasPrefix("/") {
            let sdk = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            if fm.fileExists(atPath: sdk.appendingPathComponent("platform-tools/source.properties").path) ||
                fm.fileExists(atPath: sdk.appendingPathComponent("cmdline-tools/latest/bin/sdkmanager").path) {
                androidSDKRoots.insert(sdk)
            }
        }
        addProject(root, tool: .java)
        let matches = CleanupFiles.matchGroups(CleanupFiles.ndkLiteral, in: text)
        if matches.count == 1, let version = matches.first?.last {
            addProject(module, tool: .ndk)
            ndkUsers[version, default: []].insert(CleanupDependency(
                module.path, project: module, tool: .ndk, requiredVersion: version
            ))
        } else if text.range(of: #"\bndkVersion\s*=\s*flutter\.ndkVersion\b"#, options: .regularExpression) != nil {
            addProject(module, tool: .ndk)
            if let sdk = properties["flutter.sdk"], let version = CleanupFiles.flutterNDK(URL(fileURLWithPath: sdk)) {
                ndkUsers[version, default: []].insert(CleanupDependency(
                    module.path, project: module, tool: .ndk, requiredVersion: version
                ))
            } else { unresolvedNDK = true }
        } else {
            if let path = properties["ndk.dir"], !path.isEmpty {
                let version = URL(fileURLWithPath: path).lastPathComponent
                ndkUsers[version, default: []].insert(CleanupDependency(module.path, requiredVersion: version))
            } else { unresolvedNDK = true }
        }
    }
}

enum CleanupFiles {
    static let ndkLiteral = #"(?m)^\s*ndkVersion[ \t]*(?:=[ \t]*)?["']([0-9]+(?:\.[0-9]+){2})["'][ \t]*(?://[^\n]*)?$"#

    static func text(_ file: URL, maximum: Int = 2 * 1024 * 1024) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maximum + 1), data.count <= maximum else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func json(_ file: URL) -> [String: Any]? {
        guard let content = text(file) else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(content.utf8))) as? [String: Any]
    }

    static func properties(_ url: URL) -> [String: String] {
        let pairs = (text(url) ?? "").split(whereSeparator: \.isNewline).compactMap { line -> (String, String)? in
            guard !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else { return nil }
            return (line[..<equals].trimmingCharacters(in: .whitespaces),
                    line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces))
        }
        return Dictionary(pairs, uniquingKeysWith: { _, last in last })
    }

    static func matchGroups(_ pattern: String, in text: String) -> [[String]] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (0..<match.numberOfRanges).map { i in
                Range(match.range(at: i), in: text).map { String(text[$0]) } ?? ""
            }
        }
    }

    static func gradleRoot(from module: URL) -> URL {
        var root = module
        for _ in 0..<8 {
            if ["settings.gradle", "settings.gradle.kts"].contains(where: {
                FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path)
            }) { return root }
            let parent = root.deletingLastPathComponent()
            if parent == root { break }
            root = parent
        }
        return module
    }

    static func flutterNDK(_ sdk: URL) -> String? {
        let extensionPath = "packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt"
        guard let text = text(sdk.appendingPathComponent(extensionPath)) else { return nil }
        return matchGroups(#"\bndkVersion\s*:\s*String\s*=\s*["']([0-9.]+)["']"#, in: text).first?.last
    }

    static func browserRevisions(_ core: URL) -> [String: String] {
        let objects = json(core.appendingPathComponent("browsers.json"))?["browsers"] as? [[String: Any]] ?? []
        return Dictionary(objects.compactMap { browser -> (String, String)? in
            guard let name = browser["name"] as? String, name.hasPrefix("chromium"),
                  let revision = browser["revision"] as? String else { return nil }
            return (name, revision)
        }, uniquingKeysWith: { first, _ in first })
    }

    static func children(_ url: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [
            .isDirectoryKey, .isSymbolicLinkKey
        ], options: [.skipsHiddenFiles])) ?? []).map(\.standardizedFileURL)
    }

    static func allocatedBytes(_ url: URL) -> UInt64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileAllocatedSizeKey, .totalFileAllocatedSizeKey]
        func bytes(_ file: URL) -> UInt64 {
            guard let value = try? file.resourceValues(forKeys: keys),
                  value.isSymbolicLink != true, value.isRegularFile == true else { return 0 }
            return UInt64(max(0, value.totalFileAllocatedSize ?? value.fileAllocatedSize ?? 0))
        }
        let fm = FileManager.default
        guard let files = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return bytes(url) }
        var total = bytes(url)
        for case let file as URL in files {
            if Task.isCancelled { return total }
            total += bytes(file)
        }
        return total
    }

    /// Reads only the top-level origin and storage-key fields in Chromium's CacheStorageIndex.
    static func chromeOrigin(_ folder: URL) -> String? {
        let url = folder.appendingPathComponent("index.txt")
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 2_097_153), data.count <= 2_097_152 else { return nil }
        let bytes = [UInt8](data)
        var cursor = 0
        var origins = Set<String>()
        func varint() -> UInt64? {
            var value: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                guard cursor < bytes.count else { return nil }
                let byte = bytes[cursor]
                cursor += 1
                if shift == 63 && byte > 1 { return nil }
                value |= UInt64(byte & 0x7f) << shift
                if byte < 128 { return value }
            }
            return nil
        }
        while cursor < bytes.count {
            guard let field = varint(), field > 0 else { return nil }
            let count: Int
            let wire = field & 7
            switch wire {
            case 0:
                guard varint() != nil else { return nil }
                continue
            case 1: count = 8
            case 2:
                guard let length = varint(), length <= UInt64(bytes.count - cursor) else { return nil }
                count = Int(length)
            case 5: count = 4
            default: return nil
            }
            guard count <= bytes.count - cursor else { return nil }
            if wire == 2 && [2, 3].contains(field >> 3) {
                guard let value = String(bytes: bytes[cursor..<(cursor + count)], encoding: .utf8),
                      !value.contains("^"),
                      let components = URLComponents(string: value),
                      let scheme = components.scheme, ["http", "https"].contains(scheme),
                      let host = components.host, components.user == nil, components.password == nil,
                      components.query == nil, components.fragment == nil,
                      ["", "/"].contains(components.path) else { return nil }
                origins.insert("\(scheme)://\(host)\(components.port.map { ":\($0)" } ?? "")")
            }
            cursor += count
        }
        return origins.count == 1 ? origins.first : nil
    }
}
