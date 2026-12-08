import AppKit
import DevCacheCore
import SwiftUI

@MainActor
final class CleanupWorkflowModel: ObservableObject {
    @Published var inventory: CleanupInventory?
    @Published var selected: Set<String> = []
    @Published var changes: [ProjectToolChange] = []
    @Published var report: [CleanupStepResult] = []
    @Published var plan: CleanupPlan?
    @Published var scanning = false
    @Published var applying = false
    @Published var needsScan = false

    private var scanTask: Task<CleanupInventory, Never>?

    var selectionCount: Int { selected.count + changes.count }

    func scan() {
        guard !scanning, !applying else { return }
        scanning = true
        let task = Task.detached(priority: .utility) { CleanupScanner().scan() }
        scanTask = task
        Task {
            let value = await task.value
            if !task.isCancelled {
                inventory = value
                selected = []
                changes = []
                needsScan = false
            }
            scanning = false
            scanTask = nil
        }
    }

    func cancelScan() { scanTask?.cancel() }

    func add(_ change: ProjectToolChange) {
        changes.removeAll { $0.id == change.id }
        changes.append(change)
    }

    func review() {
        guard let inventory, !needsScan else { return }
        plan = CleanupPlan(targets: inventory.targets.filter { selected.contains($0.id) }, changes: changes)
    }

    func apply(_ reviewed: CleanupPlan, confirmedPermanent: Set<String>) {
        guard !applying else { return }
        plan = nil
        applying = true
        Task {
            report = await Task.detached(priority: .userInitiated) {
                CleanupOperations().applyReviewed(reviewed, using: CleanupScanner(),
                                                  confirmedPermanentlyDeleting: confirmedPermanent)
            }.value
            applying = false
            needsScan = true
        }
    }
}

struct CleanupWorkflowView: View {
    @EnvironmentObject private var model: CleanupWorkflowModel
    @State private var category: CleanupKind?
    @State private var search = ""
    @State private var showTools = false
    @State private var showCoverage = false
    @State private var showReport = false

    private var filteredTargets: [CleanupTarget] {
        (model.inventory?.targets ?? []).filter { target in
            (category == nil || target.kind == category) &&
                (search.isEmpty || target.title.localizedCaseInsensitiveContains(search) ||
                 target.url.path.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Full Cleanup").font(.largeTitle.bold())
                    Text("Find installed versions, check what uses them, and review changes together.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.scanning {
                    Button("Cancel scan") { model.cancelScan() }
                } else {
                    Button { model.scan() } label: {
                        Label(model.inventory == nil ? "Scan Mac" : "Rescan Mac", systemImage: "magnifyingglass")
                    }
                    .disabled(model.applying)
                }
                Button(model.selectionCount == 1 ? "Review 1 action" : "Review \(model.selectionCount) actions") { model.review() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.selectionCount == 0 || model.scanning || model.applying || model.needsScan)
            }
            if model.scanning || model.applying {
                ProgressView(model.scanning
                             ? "Scanning local volumes for projects and installed tools…"
                             : "Rechecking dependencies and applying the reviewed plan…")
            }
            if model.inventory != nil {
                HStack {
                    Picker("Category", selection: $category) {
                        Text("All categories").tag(CleanupKind?.none)
                        ForEach(CleanupKind.allCases, id: \.self) { kind in
                            Text(kind.rawValue).tag(Optional(kind))
                        }
                    }
                    .frame(maxWidth: 290)
                    TextField("Filter items by name or path", text: $search)
                    Button("Scan coverage") { showCoverage = true }
                    Button("Change project tool") { showTools = true }
                        .disabled(model.scanning || model.applying || model.needsScan)
                }
                if model.needsScan {
                    Label("Rescan before creating another plan.", systemImage: "arrow.clockwise")
                        .foregroundStyle(.secondary)
                }
                if !model.changes.isEmpty {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(model.changes) { change in
                                Button {
                                    model.changes.removeAll { $0.id == change.id }
                                } label: {
                                    Label("\(change.project.root.lastPathComponent) · \(change.title)",
                                          systemImage: "xmark.circle")
                                }
                                .disabled(model.applying)
                                .help(change.project.root.path)
                            }
                        }
                    }
                }
                List(filteredTargets) { target in
                    CleanupTargetRow(target: target, selected: selection(for: target))
                        .disabled(model.applying || model.scanning || model.needsScan)
                }
                .listStyle(.inset)
            } else if !model.scanning {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Start with a scan").font(.title2.bold())
                    Text("Scans use local configuration and app metadata. The review screen lists permission gaps and actions that would change files.")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical)
                Spacer()
            }
            if !model.report.isEmpty {
                Button("View cleanup report") { showReport = true }
            }
        }
        .padding(24)
        .sheet(isPresented: Binding(get: { model.plan != nil }, set: { if !$0 { model.plan = nil } })) {
            if let plan = model.plan {
                CleanupReviewView(plan: plan) { permanent in model.apply(plan, confirmedPermanent: permanent) }
            }
        }
        .sheet(isPresented: $showTools) {
            if let inventory = model.inventory {
                CleanupToolPicker(inventory: inventory, onAdd: model.add)
            }
        }
        .sheet(isPresented: $showCoverage) {
            if let inventory = model.inventory { CleanupCoverageView(inventory: inventory) }
        }
        .sheet(isPresented: $showReport) { CleanupReportView(results: model.report) }
        .onChange(of: model.applying) { applying in
            if !applying && !model.report.isEmpty { showReport = true }
        }
    }

    private func selection(for target: CleanupTarget) -> Binding<Bool> {
        Binding(get: { model.selected.contains(target.id) }, set: { selected in
            if selected { model.selected.insert(target.id) } else { model.selected.remove(target.id) }
        })
    }
}

private struct CleanupTargetRow: View {
    let target: CleanupTarget
    @Binding var selected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle("Select \(target.title)", isOn: $selected)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .disabled(!target.canRemove)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(target.title).fontWeight(.semibold)
                Text(target.url.path).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                Text(target.detail).font(.caption)
                ForEach(target.dependencies, id: \.self) { dependency in
                    Label(dependency.name, systemImage: "link").font(.caption)
                }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 4) {
                Text(CacheFormatter.formatSize(target.bytes)).monospacedDigit()
                Text(target.kind.rawValue).font(.caption).foregroundStyle(.secondary)
                Text(target.canRemove ? target.usage.rawValue : "Inspection only")
                    .font(.caption)
                    .foregroundStyle(target.usage == .unused ? Color.secondary : Color.orange)
            }
            Button { NSWorkspace.shared.activateFileViewerSelecting([target.url]) } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.borderless)
            .help("Reveal in Finder")
        }
        .padding(.vertical, 6)
    }
}

private struct CleanupReviewView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var confirmPermanent = false
    let plan: CleanupPlan
    let onApply: (Set<String>) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review cleanup plan").font(.title.bold())
            Text("Changes run after approval. Steps with failed dependencies will be skipped.")
                .foregroundStyle(.secondary)
            List(plan.steps) { step in
                VStack(alignment: .leading, spacing: 4) {
                    Text(step.action.title).fontWeight(.semibold)
                    Text(step.action.path).font(.caption.monospaced()).textSelection(.enabled)
                    if let reason = step.blockedReason {
                        Label(reason, systemImage: "lock").foregroundStyle(.orange)
                    }
                    ForEach(step.requires.sorted(), id: \.self) { id in
                        if let dependency = plan.steps.first(where: { $0.id == id }) {
                            Text("After: \(dependency.action.title)").foregroundStyle(.secondary)
                        }
                    }
                    detail(for: step.action)
                }
                .font(.callout)
                .padding(.vertical, 5)
            }
            HStack {
                Button("Back") { dismiss() }
                Spacer()
                Button(plan.permanentSteps.isEmpty ? "Apply plan" : "Review permanent deletion") {
                    if plan.permanentSteps.isEmpty { onApply([]) } else { confirmPermanent = true }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!plan.steps.contains { $0.blockedReason == nil })
            }
        }
        .padding(22)
        .frame(minWidth: 720, minHeight: 490)
        .alert("Permanently delete selected Trash items?", isPresented: $confirmPermanent) {
            Button("Back to review", role: .cancel) {}
            Button("Apply without deleting", role: .none) { onApply([]) }
            Button("Confirm permanent deletion", role: .destructive) { onApply(Set(plan.permanentSteps.map(\.id))) }
        } message: {
            Text("\(plan.permanentSteps.count) Trash item(s), about \(CacheFormatter.formatSize(plan.permanentSteps.reduce(0) { $0 + estimatedBytes($1.action) })). This cannot be undone.")
        }
    }

    private func estimatedBytes(_ action: CleanupAction) -> UInt64 {
        if case .permanentlyDelete(let target) = action { return target.bytes }
        return 0
    }

    @ViewBuilder private func detail(for action: CleanupAction) -> some View {
        switch action {
        case .moveToTrash(let target), .permanentlyDelete(let target):
            Text(target.detail)
            ForEach(target.dependencies, id: \.self) { Text("Uses this item: \($0.name)").foregroundStyle(.secondary) }
            Text(target.usage.rawValue).foregroundStyle(.secondary)
        case .changeTool(let change):
            Text("Selected installation: \(change.destination.location.path)")
            ForEach(change.configurationFiles, id: \.path) { Text("Updates: \($0.path)").foregroundStyle(.secondary) }
            Text("Verification can run the selected project's package manager or Gradle wrapper.")
                .foregroundStyle(.secondary)
        }
    }
}

private struct CleanupToolPicker: View {
    @Environment(\.dismiss) private var dismiss
    let inventory: CleanupInventory
    let onAdd: (ProjectToolChange) -> Void
    @State private var query = ""
    @State private var selectedProject: String?
    @State private var tool: ProjectTool?
    @State private var version: String?

    private var project: CleanupProject? { inventory.projects.first { $0.id == selectedProject } }
    private var versions: [ProjectToolVersion] {
        var seen = Set<String>()
        return inventory.versions.filter {
            guard $0.tool == tool else { return false }
            let key = tool == .playwright ? $0.version : $0.id
            return seen.insert(key).inserted
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Change a project tool").font(.title.bold())
            TextField("Filter discovered project paths", text: $query)
            List(selection: $selectedProject) {
                ForEach(inventory.projects.filter { query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) }) { project in
                    Text(project.root.path).font(.caption.monospaced()).tag(project.id)
                }
            }
            HStack {
                Picker("Tool", selection: $tool) {
                    Text("Select a tool").tag(ProjectTool?.none)
                    ForEach(ProjectTool.allCases.filter { project?.tools.contains($0) == true }, id: \.self) {
                        Text($0.rawValue).tag(Optional($0))
                    }
                }
                Picker("Version", selection: $version) {
                    Text("Select a detected version").tag(String?.none)
                    ForEach(versions) { version in
                        Text(version.version + (version.browserRevision.map { " · Chromium " + $0 } ?? " · " + version.location.path))
                            .tag(Optional(version.id))
                    }
                }
            }
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Add to plan") {
                    if let project, let selected = versions.first(where: { $0.id == version }) {
                        onAdd(ProjectToolChange(project: project, destination: selected))
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(project == nil || version == nil)
            }
        }
        .padding(22)
        .frame(minWidth: 745, minHeight: 500)
        .onChange(of: selectedProject) { _ in tool = nil; version = nil }
        .onChange(of: tool) { _ in version = nil }
    }
}

private struct CleanupCoverageView: View {
    @Environment(\.dismiss) private var dismiss
    let inventory: CleanupInventory

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Scan coverage").font(.title.bold())
            Text("\(inventory.projects.count) editable project locations. \(inventory.gapCount) access or read gaps.")
            Text("The scan checks mounted local volumes. It skips operating-system areas, app bundles, dependency folders, and the current user's Library during project discovery. App data and SDKs have their own scans.")
                .font(.callout).foregroundStyle(.secondary)
            List {
                Section("Roots scanned") {
                    ForEach(inventory.scannedRoots, id: \.self) { Text($0) }
                }
                if !inventory.gaps.isEmpty {
                    Section("Unreadable locations (first 40)") {
                        ForEach(Array(Set(inventory.gaps)).sorted(), id: \.self) { Text($0) }
                    }
                }
            }
            Button("Done") { dismiss() }
        }
        .padding(22)
        .frame(minWidth: 660, minHeight: 420)
    }
}

private struct CleanupReportView: View {
    @Environment(\.dismiss) private var dismiss
    let results: [CleanupStepResult]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Cleanup report").font(.title.bold())
            Text("Moved to Trash: \(CacheFormatter.formatSize(results.reduce(0) { $0 + $1.movedBytes }))")
            Text("Permanently deleted (estimated): \(CacheFormatter.formatSize(results.reduce(0) { $0 + $1.deletedBytes }))")
            List(results) { result in
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(result.outcome.rawValue) · \(result.title)").fontWeight(.semibold)
                    Text(result.detail).foregroundStyle(.secondary)
                }
            }
            Button("Done") { dismiss() }
        }
        .padding(22)
        .frame(minWidth: 690, minHeight: 420)
    }
}
