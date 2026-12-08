import Foundation

public struct CleanupOperations: Sendable {
    public let home: URL
    private var fm: FileManager { .default }

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home.standardizedFileURL
    }

    /// Refresh dependency evidence before acting. A path that changed identity cannot be
    /// substituted for the item the user reviewed.
    public func applyReviewed(_ plan: CleanupPlan, using scanner: CleanupScanner,
                              confirmedPermanentlyDeleting: Set<String> = []) -> [CleanupStepResult] {
        let fresh = scanner.scan()
        let indexed = Dictionary(fresh.targets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var reviewed: [CleanupTarget] = []
        var changes: [ProjectToolChange] = []
        var invalid = Set<String>()
        for step in plan.steps {
            switch step.action {
            case .changeTool(let change):
                changes.append(change)
            case .moveToTrash(let target), .permanentlyDelete(let target):
                if let current = indexed[target.id], current.identity == target.identity,
                   current.kind == target.kind && current.title == target.title,
                   target.kind != .trash || current.bytes == target.bytes {
                    reviewed.append(current)
                } else {
                    invalid.insert(target.id)
                    reviewed.append(target)
                }
            }
        }
        let newPlan = CleanupPlan(targets: reviewed, changes: changes)
        let original = Dictionary(uniqueKeysWithValues: plan.steps.map { ($0.id, $0) })
        let checked = CleanupPlan(steps: newPlan.steps.map { step in
            let before = original[step.id]
            var reason = step.blockedReason ?? before?.blockedReason
            if invalid.contains(step.id) { reason = "This item changed after review. Scan and review it again." }
            if !step.requires.isSubset(of: before?.requires ?? []) {
                reason = "New dependencies appeared after review. Scan and review them again."
            }
            return CleanupStep(id: step.id, action: step.action, requires: step.requires,
                               blockedReason: reason)
        })
        return CleanupExecutor(perform: { try perform($0) }).apply(checked, confirmedPermanentlyDeleting: confirmedPermanentlyDeleting)
    }

    func perform(_ action: CleanupAction) throws -> String {
        switch action {
        case .changeTool(let change): return try ProjectToolEditor().apply(change)
        case .moveToTrash(let target):
            guard target.canRemove && target.kind != .trash else {
                throw CleanupFailure("This item cannot be moved to Trash.")
            }
            try validate(target)
            switch target.rule {
            case .helper(let label, let system):
                try removeHelper(target, label: label, system: system)
            default:
                do {
                    try fm.trashItem(at: target.url, resultingItemURL: nil)
                } catch {
                    if case .app = target.rule, target.url.deletingLastPathComponent().path == "/Applications" {
                        try adminTrash(target.url, beforeMove: [])
                    } else { throw error }
                }
            }
            guard CleanupFileIdentity(target.url, allowSymlink: true) == nil else { throw CleanupFailure("The item is still present.") }
            return "Moved to Trash. The space becomes reclaimable when this item is permanently deleted."
        case .permanentlyDelete(let target):
            guard target.kind == .trash,
                  target.url.deletingLastPathComponent().path == home.appendingPathComponent(".Trash").path else {
                throw CleanupFailure("Only a selected item directly in your Trash can be permanently deleted.")
            }
            try validate(target)
            do {
                try fm.removeItem(at: target.url)
            } catch let error as NSError {
                guard error.domain == NSCocoaErrorDomain, error.code == CocoaError.fileWriteNoPermission.rawValue,
                      target.url.lastPathComponent.hasPrefix("DevCacheCleaner "),
                      CleanupFileIdentity(target.url) == target.identity else { throw error }
                try adminDeleteTrashItem(target.url)
            }
            guard CleanupFileIdentity(target.url, allowSymlink: true) == nil else { throw CleanupFailure("The Trash item is still present.") }
            return "Permanently deleted. Size is based on the scan."
        }
    }

    private func validate(_ target: CleanupTarget) throws {
        let isLauncher: Bool
        if case .knownSymlink = target.rule {
            isLauncher = target.url.path == home.appendingPathComponent(".local/bin/cursor-agent").path &&
                target.url.deletingLastPathComponent().resolvingSymlinksInPath().path == target.url.deletingLastPathComponent().path
        } else { isLauncher = false }
        guard let identity = target.identity, CleanupFileIdentity(target.url, allowSymlink: isLauncher) == identity,
              isLauncher || target.url.resolvingSymlinksInPath().path == target.url.path else {
            throw CleanupFailure("The file moved, changed, or points through a symbolic link. Scan again.")
        }
        let processes = try CleanupCommand.run("/bin/ps", ["-axo", "comm="])
            .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        func requireClosed(_ name: String, _ predicate: (String) -> Bool) throws {
            if processes.contains(where: predicate) { throw CleanupFailure("Quit \(name) and try again.") }
        }
        switch target.rule {
        case .chrome(let origin):
            try verifyChromeIsClosed()
            guard CleanupFiles.chromeOrigin(target.url) == origin else {
                throw CleanupFailure("The Chrome cache owner changed. Scan again.")
            }
        case .vscode:
            try requireClosed("VS Code") {
                $0.contains("/Visual Studio Code") && $0.contains(".app/Contents/") && !$0.hasSuffix("/chrome_crashpad_handler")
            }
            guard !CleanupFiles.vsCodeActive(target.url.deletingLastPathComponent(), home: home).contains(target.url.lastPathComponent) else {
                throw CleanupFailure("VS Code currently has this version registered.")
            }
        case .playwright:
            try requireClosed("the Playwright browser") { $0.hasPrefix(target.url.path + "/") }
            let links = home.appendingPathComponent("Library/Caches/ms-playwright/.links")
            if case .playwright(let revision) = target.rule {
                for file in CleanupFiles.children(links) {
                    guard let path = CleanupFiles.text(file, maximum: 4096)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          path.hasPrefix("/") else { continue }
                    if CleanupFiles.browserRevisions(URL(fileURLWithPath: path)).values.contains(revision) {
                        throw CleanupFailure("A current Playwright installation still registers this revision.")
                    }
                }
            }
        case .android(let package):
            if package == "emulator" || package == "avd" || package.hasPrefix("system-images;") {
                try requireClosed("the Android Emulator") {
                    $0.contains("/emulator/") || $0.contains("qemu-system-")
                }
            }
            if package.hasPrefix("system-images;"),
               !(CleanupFiles.avdReferences(home: home)[package.replacingOccurrences(of: ";", with: "/")] ?? []).isEmpty {
                throw CleanupFailure("A configured Android virtual device still uses this image.")
            }
            if package.hasPrefix("ndk;") {
                try requireClosed("the Android build using this NDK") { $0.hasPrefix(target.url.path + "/") }
            }
        case .app(let executable):
            try requireClosed(target.title) { $0 == executable }
        case .appData(let name):
            let term = name.lowercased().replacingOccurrences(of: " ", with: "")
            try requireClosed(name) {
                $0.lowercased().replacingOccurrences(of: " ", with: "").contains("/" + term)
            }
        case .ordinary, .helper, .trash, .knownSymlink: break
        }
    }

    private func verifyChromeIsClosed() throws {
        let root = home.appendingPathComponent("Library/Application Support/Google/Chrome")
        let processList = try CleanupCommand.run("/bin/ps", ["-axo", "pid=,comm="])
        for line in processList.split(whereSeparator: \.isNewline) where line.hasSuffix("/Google Chrome.app/Contents/MacOS/Google Chrome") {
            guard let pid = line.split(whereSeparator: \.isWhitespace).first else { continue }
            guard let invocation = try? CleanupCommand.run("/bin/ps", ["-p", String(pid), "-o", "args="]) else {
                continue
            }
            if !invocation.contains("--user-data-dir") || invocation.contains(root.path) {
                throw CleanupFailure("Quit the Chrome window using this profile and try again.")
            }
        }
    }

    private func removeHelper(_ target: CleanupTarget, label: String, system: Bool) throws {
        var jobs: [String] = []
        if target.url.pathExtension == "plist" {
            let current = NSDictionary(contentsOf: target.url)?["Label"] as? String
            guard current == label, CleanupFiles.supportedHelper(label) else {
                throw CleanupFailure("The startup job has changed or is unsupported.")
            }
            if target.url.path.hasPrefix("/Library/LaunchDaemons/") {
                jobs = ["system/" + label]
            } else {
                jobs = ["gui/\(getuid())/" + label, "user/\(getuid())/" + label]
            }
        }
        if system {
            let commandLines = jobs.map { job in
                let value = CleanupCommand.shellQuote(job)
                return "if /bin/launchctl print \(value) >/dev/null 2>&1; then /bin/launchctl bootout \(value) || exit 1; fi"
            }
            try adminTrash(target.url, beforeMove: commandLines)
        } else {
            for job in jobs {
                if (try? CleanupCommand.run("/bin/launchctl", ["print", job])) != nil {
                    _ = try CleanupCommand.run("/bin/launchctl", ["bootout", job])
                }
            }
            try fm.trashItem(at: target.url, resultingItemURL: nil)
        }
    }

    private func adminDeleteTrashItem(_ source: URL) throws {
        let path = CleanupCommand.shellQuote(source.path)
        let identity = try CleanupCommand.run("/usr/bin/stat", ["-f", "%d:%i", source.path])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let command = """
        [ ! -L \(path) ] && [ "$(/usr/bin/stat -f '%d:%i' \(path))" = \(CleanupCommand.shellQuote(identity)) ] || exit 1
        /bin/rm -R -- \(path)
        """
        try authorizedCommand(command, prompt: "DevCacheCleaner needs administrator access to permanently delete the selected Trash item.")
    }

    private func authorizedCommand(_ command: String, prompt: String) throws {
        let script = """
        on run argv
            do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges
        end run
        """
        _ = try CleanupCommand.run("/usr/bin/osascript", ["-e", script, command, prompt], timeout: 150)
    }

    private func adminTrash(_ source: URL, beforeMove: [String]) throws {
        let trash = home.appendingPathComponent(".Trash")
        guard let attrs = try? fm.attributesOfItem(atPath: trash.path),
              attrs[.type] as? FileAttributeType == .typeDirectory,
              trash.resolvingSymlinksInPath().path == trash.path,
              source.resolvingSymlinksInPath().path == source.path else {
            throw CleanupFailure("The source or your Trash cannot be verified.")
        }
        let directory = trash.appendingPathComponent("DevCacheCleaner " + UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        let quotedSource = CleanupCommand.shellQuote(source.path)
        let quotedDestination = CleanupCommand.shellQuote(directory.appendingPathComponent(source.lastPathComponent).path)
        let sourceID = try CleanupCommand.run("/usr/bin/stat", ["-f", "%d:%i", source.path])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let directoryID = try CleanupCommand.run("/usr/bin/stat", ["-f", "%d:%i", directory.path])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let quotedDirectory = CleanupCommand.shellQuote(directory.path)
        let check = """
        [ -e \(quotedSource) ] && [ ! -L \(quotedSource) ] &&
        [ "$(/usr/bin/stat -f '%d:%i' \(quotedSource))" = \(CleanupCommand.shellQuote(sourceID)) ] &&
        [ "$(/usr/bin/stat -f '%d:%i' \(quotedDirectory))" = \(CleanupCommand.shellQuote(directoryID)) ] || exit 1
        """
        let command = ([check] + beforeMove + ["/bin/mv -n \(quotedSource) \(quotedDestination)"]).joined(separator: "\n")
        do {
            try authorizedCommand(command, prompt: "DevCacheCleaner needs administrator access for this reviewed cleanup item.")
        } catch {
            if (try? fm.contentsOfDirectory(atPath: directory.path))?.isEmpty == true {
                try? fm.removeItem(at: directory)
            }
            throw CleanupFailure("Administrator cleanup did not complete. The system may still have the item.")
        }
    }
}

enum CleanupCommand {
    static func shellQuote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func run(_ executable: String, _ arguments: [String], directory: URL? = nil,
                    environment: [String: String]? = nil, timeout: TimeInterval = 45) throws -> String {
        let process = Process()
        let finished = DispatchSemaphore(value: 0)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("devcache-output-" + UUID().uuidString)
        guard FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CleanupFailure("Could not open a command output file.")
        }
        defer { try? FileManager.default.removeItem(at: output) }
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = environment ?? commandEnvironment()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + 2)
            throw CleanupFailure("\(URL(fileURLWithPath: executable).lastPathComponent) timed out.")
        }
        guard process.terminationStatus == 0 else {
            throw CleanupFailure("\(URL(fileURLWithPath: executable).lastPathComponent) exited with status \(process.terminationStatus).")
        }
        return CleanupFiles.text(output, maximum: 4 * 1024 * 1024) ?? ""
    }

    static func commandEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let additional = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        env["PATH"] = ([env["PATH"] ?? ""] + additional).filter { !$0.isEmpty }.joined(separator: ":")
        return env
    }

    static func find(_ executable: String) -> String? {
        (commandEnvironment()["PATH"] ?? "").split(separator: ":").compactMap { directory -> String? in
            let path = URL(fileURLWithPath: String(directory)).appendingPathComponent(executable).path
            return FileManager.default.isExecutableFile(atPath: path) ? path : nil
        }.first
    }
}
