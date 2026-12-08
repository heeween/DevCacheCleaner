import Foundation

public enum CleanupKind: String, CaseIterable, Sendable {
    case applicationData = "Application Support"
    case application = "Apps"
    case background = "Background helpers"
    case chrome = "Chrome site caches"
    case vscode = "VS Code extensions"
    case playwright = "Playwright browsers"
    case android = "Android SDK packages"
    case trash = "Trash"
}

public enum CleanupUsage: String, Sendable {
    case unused = "No dependency found"
    case unknown = "Usage unknown"
    case inUse = "In use"
}

public enum ProjectTool: String, CaseIterable, Sendable {
    case flutter = "Flutter"
    case ndk = "Android NDK"
    case java = "Gradle JDK"
    case playwright = "Playwright"
}

public struct ProjectToolVersion: Identifiable, Hashable, Sendable {
    public let tool: ProjectTool
    public let version: String
    public let location: URL
    public let browserRevision: String?
    public var id: String { tool.rawValue + ":" + location.path + ":" + version }

    public init(tool: ProjectTool, version: String, location: URL, browserRevision: String? = nil) {
        self.tool = tool
        self.version = version
        self.location = location
        self.browserRevision = browserRevision
    }
}

public struct CleanupProject: Identifiable, Sendable {
    public let root: URL
    public var tools: Set<ProjectTool>
    public var id: String { root.path }

    public init(root: URL, tools: Set<ProjectTool>) {
        self.root = root
        self.tools = tools
    }
}

public struct CleanupDependency: Hashable, Sendable {
    public let name: String
    public let project: URL?
    public let tool: ProjectTool?
    public let requiredVersion: String?
    public let removalTargetID: String?

    public init(_ name: String, project: URL? = nil, tool: ProjectTool? = nil,
                requiredVersion: String? = nil, removalTargetID: String? = nil) {
        self.name = name
        self.project = project
        self.tool = tool
        self.requiredVersion = requiredVersion
        self.removalTargetID = removalTargetID
    }
}

public struct CleanupTarget: Identifiable, Sendable {
    public let url: URL
    public let title: String
    public let kind: CleanupKind
    public let bytes: UInt64
    public let detail: String
    public let usage: CleanupUsage
    public let dependencies: [CleanupDependency]
    public let canRemove: Bool
    public let identity: CleanupFileIdentity?
    let rule: CleanupRule

    public var id: String { url.path }

    init(url: URL, title: String, kind: CleanupKind, bytes: UInt64, detail: String,
         usage: CleanupUsage, dependencies: [CleanupDependency], canRemove: Bool,
         identity: CleanupFileIdentity?, rule: CleanupRule) {
        self.url = url
        self.title = title
        self.kind = kind
        self.bytes = bytes
        self.detail = detail
        self.usage = usage
        self.dependencies = dependencies
        self.canRemove = canRemove
        self.identity = identity
        self.rule = rule
    }
}

enum CleanupRule: Sendable {
    case ordinary
    case knownSymlink
    case chrome(origin: String)
    case vscode
    case playwright(revision: String)
    case android(package: String)
    case app(process: String)
    case appData(process: String)
    case helper(label: String, system: Bool)
    case trash
}

public struct CleanupFileIdentity: Equatable, Sendable {
    private let device: UInt64
    private let inode: UInt64

    init?(_ url: URL, fileManager: FileManager = .default, allowSymlink: Bool = false) {
        guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
              allowSymlink || attrs[.type] as? FileAttributeType != .typeSymbolicLink,
              let device = attrs[.systemNumber] as? NSNumber,
              let inode = attrs[.systemFileNumber] as? NSNumber else { return nil }
        self.device = device.uint64Value
        self.inode = inode.uint64Value
    }
}

public struct CleanupInventory: Sendable {
    public var targets: [CleanupTarget] = []
    public var projects: [CleanupProject] = []
    public var versions: [ProjectToolVersion] = []
    public var scannedRoots: [String] = []
    public var gaps: [String] = []
    public var gapCount = 0
    public init() {}
}

public struct ProjectToolChange: Identifiable, Sendable {
    public let project: CleanupProject
    public let destination: ProjectToolVersion
    public let configurationFiles: [URL]
    let reviewedFiles: [Snapshot.File]?
    public var id: String { destination.tool.rawValue + ":" + project.id }

    public init(project: CleanupProject, destination: ProjectToolVersion) {
        self.project = project
        self.destination = destination
        self.configurationFiles = ProjectToolEditor.configuration(for: project, tool: destination.tool)
        self.reviewedFiles = try? Snapshot.capture(configurationFiles, root: project.root)
    }

    public var title: String { "\(destination.tool.rawValue) → \(destination.version)" }
}

public enum CleanupAction: Sendable {
    case moveToTrash(CleanupTarget)
    case permanentlyDelete(CleanupTarget)
    case changeTool(ProjectToolChange)

    public var title: String {
        switch self {
        case .moveToTrash(let target): return "Move to Trash: \(target.title)"
        case .permanentlyDelete(let target): return "Permanently delete: \(target.title)"
        case .changeTool(let change): return change.title
        }
    }

    public var path: String {
        switch self {
        case .moveToTrash(let target), .permanentlyDelete(let target): return target.url.path
        case .changeTool(let change): return change.project.root.path
        }
    }

    public var isPermanent: Bool {
        if case .permanentlyDelete = self { return true }
        return false
    }
}

public struct CleanupStep: Identifiable, Sendable {
    public let id: String
    public let action: CleanupAction
    public let requires: Set<String>
    public let blockedReason: String?
}

public struct CleanupPlan: Sendable {
    public let steps: [CleanupStep]
    public var permanentSteps: [CleanupStep] { steps.filter { $0.action.isPermanent && $0.blockedReason == nil } }

    init(steps: [CleanupStep]) { self.steps = steps }

    public init(targets: [CleanupTarget], changes: [ProjectToolChange]) {
        let changesByID = Dictionary(changes.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let targetsByID = Dictionary(targets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var steps = changesByID.values.sorted { $0.id < $1.id }.map {
            let change = $0
            let gradleRoot = CleanupFiles.gradleRoot(from: change.project.root)
            var required = Set<String>()
            if change.destination.tool == .ndk {
                let javaID = ProjectTool.java.rawValue + ":" + gradleRoot.path
                let flutterID = ProjectTool.flutter.rawValue + ":" + gradleRoot.deletingLastPathComponent().path
                if changesByID[javaID] != nil { required.insert(javaID) }
                if changesByID[flutterID] != nil { required.insert(flutterID) }
            }
            return CleanupStep(id: change.id, action: .changeTool(change), requires: required,
                               blockedReason: change.reviewedFiles == nil ? "Project files could not be verified." : nil)
        }
        for target in targetsByID.values.sorted(by: { $0.id < $1.id }) {
            var dependencies = Set<String>()
            var blocked: String? = target.canRemove ? nil : "This item is available for inspection only."
            if target.usage == .inUse && target.dependencies.isEmpty {
                blocked = "This item is still in use."
            }
            for dependency in target.dependencies {
                if let project = dependency.project, let tool = dependency.tool,
                   let change = changesByID[tool.rawValue + ":" + project.path],
                   change.destination.version != dependency.requiredVersion {
                    if case .playwright(let revision) = target.rule, change.destination.browserRevision == revision {
                        blocked = "The selected Playwright version still uses this browser revision."
                    } else {
                        dependencies.insert(change.id)
                    }
                } else if let id = dependency.removalTargetID, id != target.id, targetsByID[id] != nil {
                    dependencies.insert(id)
                } else {
                    blocked = "Still needed by \(dependency.name)."
                }
            }
            if let installing = changesByID.values.first(where: { change in
                if case .playwright(let revision) = target.rule,
                   change.destination.tool == .playwright && change.destination.browserRevision == revision {
                    return true
                }
                let destination = change.destination.location.path
                return destination == target.id || destination.hasPrefix(target.id + "/")
            }) {
                blocked = "The plan selects this installation for " + installing.project.root.path + "."
            }
            let overlaps = targetsByID.keys.contains { $0 != target.id && $0.hasPrefix(target.id + "/") }
            if overlaps { blocked = "This item contains another selected target. Select only one level." }
            let action: CleanupAction = target.kind == .trash ? .permanentlyDelete(target) : .moveToTrash(target)
            steps.append(CleanupStep(id: target.id, action: action, requires: dependencies, blockedReason: blocked))
        }
        self.steps = steps
    }
}

public enum CleanupOutcome: String, Sendable {
    case succeeded = "Succeeded"
    case failed = "Failed"
    case skipped = "Skipped"
}

public struct CleanupStepResult: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let outcome: CleanupOutcome
    public let detail: String
    public let movedBytes: UInt64
    public let deletedBytes: UInt64
}

public struct CleanupExecutor: Sendable {
    public typealias ActionHandler = @Sendable (CleanupAction) throws -> String
    private let perform: ActionHandler

    public init(perform: @escaping ActionHandler) { self.perform = perform }

    public func apply(_ plan: CleanupPlan, confirmedPermanentlyDeleting: Set<String> = []) -> [CleanupStepResult] {
        var pending = plan.steps
        var outcomes: [String: CleanupStepResult] = [:]
        var ordered: [CleanupStepResult] = []

        func record(_ step: CleanupStep, _ outcome: CleanupOutcome, _ detail: String,
                    moved: UInt64 = 0, deleted: UInt64 = 0) {
            let result = CleanupStepResult(id: step.id, title: step.action.title, outcome: outcome,
                                           detail: detail, movedBytes: moved, deletedBytes: deleted)
            outcomes[step.id] = result
            ordered.append(result)
        }

        while !pending.isEmpty {
            guard let index = pending.firstIndex(where: {
                $0.blockedReason != nil || $0.requires.allSatisfy { outcomes[$0] != nil }
            }) else {
                for step in pending { record(step, .skipped, "A dependency could not be resolved.") }
                break
            }
            let step = pending.remove(at: index)
            if let reason = step.blockedReason {
                record(step, .skipped, reason)
            } else if let dependency = step.requires.sorted().first(where: { outcomes[$0]?.outcome != .succeeded }) {
                record(step, .skipped, "Depends on \(outcomes[dependency]?.title ?? dependency).")
            } else if step.action.isPermanent && !confirmedPermanentlyDeleting.contains(step.id) {
                record(step, .skipped, "Permanent deletion was not confirmed.")
            } else {
                do {
                    let detail = try perform(step.action)
                    switch step.action {
                    case .moveToTrash(let target): record(step, .succeeded, detail, moved: target.bytes)
                    case .permanentlyDelete(let target): record(step, .succeeded, detail, deleted: target.bytes)
                    case .changeTool: record(step, .succeeded, detail)
                    }
                } catch {
                    record(step, .failed, error.localizedDescription)
                }
            }
        }
        return ordered
    }
}

struct CleanupFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
