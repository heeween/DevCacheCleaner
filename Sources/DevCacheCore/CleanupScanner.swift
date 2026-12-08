import Foundation

public struct CleanupScanner: Sendable {
    public let home: URL
    public let roots: [URL]
    private let includeSystemLocations: Bool

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, roots: [URL]? = nil,
                includeSystemLocations: Bool = true) {
        self.includeSystemLocations = includeSystemLocations
        self.home = home.standardizedFileURL
        if let roots {
            self.roots = roots
        } else {
            let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsLocalKey, .volumeIsInternalKey]) ?? []
            self.roots = [URL(fileURLWithPath: "/")] + mounted.filter {
                $0.path.hasPrefix("/Volumes/") && (try? $0.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
            }
        }
    }

    public func scan() -> CleanupInventory {
        var discovery = ProjectDiscovery(home: home)
        discovery.discover(roots)
        if Task.isCancelled { return CleanupInventory() }
        var inventory = inventory(discovery: &discovery)
        inventory.projects = discovery.projects.values.sorted { $0.root.path < $1.root.path }
        inventory.versions = discovery.versions.sorted {
            if $0.tool != $1.tool { return $0.tool.rawValue < $1.tool.rawValue }
            return $0.version.compare($1.version, options: .numeric) == .orderedDescending
        }
        inventory.scannedRoots = roots.map(\.path)
        inventory.gapCount = discovery.gapCount
        inventory.gaps = discovery.gaps
        inventory.targets.sort { $0.bytes == $1.bytes ? $0.title < $1.title : $0.bytes > $1.bytes }
        return inventory
    }

    private func inventory(discovery: inout ProjectDiscovery) -> CleanupInventory {
        var result = CleanupInventory()
        result.targets += appTargets()
        result.targets += supportTargets()
        result.targets += helperTargets()
        if includeSystemLocations { result.targets += historicalBackgroundItems() }
        result.targets += virtualDeviceTargets()
        result.targets += chromeTargets()
        result.targets += vsCodeTargets()
        result.targets += playwrightTargets(discovery: &discovery)
        result.targets += androidTargets(discovery: &discovery)
        result.targets += children(home.appendingPathComponent(".Trash"), category: .trash, rule: .trash,
                                   detail: "This item is already in Trash. Permanent deletion cannot be undone.")
        for sdk in CleanupFiles.children(home.appendingPathComponent("fvm/versions")) {
            if CleanupFiles.validFlutter(sdk) {
                discovery.versions.insert(ProjectToolVersion(tool: .flutter, version: sdk.lastPathComponent, location: sdk))
            }
        }
        var jdkRoots = [home.appendingPathComponent("Library/Java/JavaVirtualMachines")]
        if includeSystemLocations { jdkRoots.append(URL(fileURLWithPath: "/Library/Java/JavaVirtualMachines")) }
        for root in jdkRoots {
            for bundle in CleanupFiles.children(root) {
                let java = bundle.appendingPathComponent("Contents/Home")
                guard let version = CleanupFiles.javaVersion(java) else { continue }
                discovery.versions.insert(ProjectToolVersion(tool: .java, version: version, location: java))
            }
        }
        return result
    }

    private func target(_ url: URL, _ title: String, _ kind: CleanupKind, _ detail: String,
                        usage: CleanupUsage = .unknown, dependencies: [CleanupDependency] = [],
                        canRemove: Bool = true, rule: CleanupRule) -> CleanupTarget? {
        let url = url.standardizedFileURL
        let allowSymlink: Bool
        if case .knownSymlink = rule { allowSymlink = true } else { allowSymlink = false }
        guard let identity = CleanupFileIdentity(url, allowSymlink: allowSymlink) else { return nil }
        return CleanupTarget(url: url, title: title, kind: kind, bytes: CleanupFiles.allocatedBytes(url),
                             detail: detail, usage: dependencies.isEmpty ? usage : .inUse,
                             dependencies: dependencies, canRemove: canRemove, identity: identity, rule: rule)
    }

    private func children(_ root: URL, category: CleanupKind, rule: CleanupRule, detail: String) -> [CleanupTarget] {
        CleanupFiles.children(root).compactMap {
            target($0, $0.lastPathComponent, category, detail, rule: rule)
        }
    }

    private func appTargets() -> [CleanupTarget] {
        appLocations().flatMap(CleanupFiles.children).compactMap { url in
            guard url.pathExtension == "app",
                  let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
                  let executable = info["CFBundleExecutable"] as? String,
                  !executable.contains("/") else { return nil }
            let name = (info["CFBundleDisplayName"] as? String) ?? url.deletingPathExtension().lastPathComponent
            let identifier = info["CFBundleIdentifier"] as? String
            return target(url, name, .application,
                          "Moves only the app bundle. Select its local data or helpers separately if you want to remove them.",
                          canRemove: url.lastPathComponent != "DevCacheCleaner.app" && (identifier != Bundle.main.bundleIdentifier || identifier == nil),
                          rule: .app(process: url.appendingPathComponent("Contents/MacOS/" + executable).path))
        }
    }

    private func appLocations() -> [URL] {
        (includeSystemLocations ? [URL(fileURLWithPath: "/Applications")] : []) + [home.appendingPathComponent("Applications")]
    }

    private func ownerDependency(_ names: [String]) -> [CleanupDependency] {
        for root in appLocations() {
            for name in names {
                let bundle = root.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: bundle.path) {
                    return [CleanupDependency(name, removalTargetID: bundle.path)]
                }
            }
        }
        return []
    }

    private func supportTargets() -> [CleanupTarget] {
        let catalogs: [(name: String, apps: [String], paths: [String])] = [
            ("Cursor", ["Cursor.app"], [
                "Library/Application Support/Cursor", "Library/Caches/Cursor",
                "Library/Caches/com.todesktop.230313mzl4w4u92", "Library/Preferences/com.todesktop.230313mzl4w4u92.plist",
                "Library/HTTPStorages/com.todesktop.230313mzl4w4u92",
                "Library/HTTPStorages/com.todesktop.230313mzl4w4u92.binarycookies", ".local/share/cursor-agent", ".cursor"
            ]),
            ("Antigravity", ["Antigravity.app"], [
                "Library/Application Support/Antigravity", "Library/Caches/com.google.antigravity",
                "Library/Caches/com.google.antigravity.ShipIt", "Library/Preferences/com.google.antigravity.plist",
                "Library/HTTPStorages/com.google.antigravity", ".gemini/antigravity", ".gemini/antigravity-browser-profile",
                ".antigravity", "Start Antigravity (CDP 9000).command"
            ]),
            ("Steam", ["Steam.app"], [
                "Library/Application Support/Steam", "Library/Caches/Steam", "Library/Caches/com.valvesoftware.steam.helper",
                "Library/HTTPStorages/com.valvesoftware.steam.helper"
            ]),
            ("Battle.net", ["Battle.net.app"], ["Library/Application Support/Battle.net", "Library/Application Support/Blizzard"]),
            ("Zoom", ["zoom.us.app", "Zoom Workplace.app"], ["Library/Application Support/zoom.us", "Library/Application Support/ZoomUpdater"]),
            ("Sunlogin", ["SunloginClient.app", "AweSun.app"], ["Library/Application Support/Sunlogin"]),
            ("aTrust", ["aTrust.app"], ["Library/Application Support/aTrust", "Library/Application Support/aTrustTray"]),
            ("Baidu Netdisk", ["BaiduNetdisk_mac.app"], ["Library/Application Support/baidunetdisk", "Library/Application Support/com.baidu.BaiduNetdisk-mac"]),
            ("ClashX Pro", ["ClashX Pro.app", "ClashXPro.app"], ["Library/Application Support/com.west2online.ClashXPro"])
        ]
        var generated = catalogs.flatMap { entry -> [CleanupTarget] in
            let dependencies = ownerDependency(entry.apps)
            return entry.paths.compactMap { path in
                let url = home.appendingPathComponent(path)
                var detail = "Local data for \(entry.name). This may include settings, history, or downloads."
                if entry.name == "Steam" { detail = "May include Steam games and local saves stored in the Steam library." }
                return target(url, "\(entry.name) · \(url.lastPathComponent)", .applicationData, detail,
                              dependencies: dependencies, rule: .appData(process: entry.name))
            }
        }
        let cursorCLI = home.appendingPathComponent(".local/bin/cursor-agent")
        if let item = target(cursorCLI, "Cursor command-line launcher", .applicationData,
                             "Moves the Cursor launcher itself.", dependencies: ownerDependency(["Cursor.app"]),
                             rule: .knownSymlink) {
            generated.append(item)
        }
        let steam = home.appendingPathComponent("Library/Application Support/Steam")
        let lists = [steam.appendingPathComponent("steamapps/libraryfolders.vdf"),
                     steam.appendingPathComponent("config/libraryfolders.vdf")]
        var externalSteamApps = Set<URL>()
        for list in lists {
            guard let contents = CleanupFiles.text(list) else { continue }
            let paths = CleanupFiles.matchGroups(#"(?m)^\s*"path"\s+"([^"]+)""#, in: contents)
            for path in paths.compactMap(\.last) where path.hasPrefix("/") {
                let url = URL(fileURLWithPath: path).appendingPathComponent("steamapps").standardizedFileURL
                if !url.path.hasPrefix(steam.path + "/"), url.path.hasPrefix(home.path + "/") || url.path.hasPrefix("/Volumes/"),
                   url.resolvingSymlinksInPath().path == url.path,
                   CleanupFiles.children(url).contains(where: { $0.lastPathComponent.hasPrefix("appmanifest_") && $0.pathExtension == "acf" }) {
                    externalSteamApps.insert(url)
                }
            }
        }
        for url in externalSteamApps {
            if let item = target(url, "Steam games · " + url.deletingLastPathComponent().lastPathComponent,
                                 .applicationData, "Games and related files in a Steam-registered library.",
                                 dependencies: ownerDependency(["Steam.app"]), rule: .appData(process: "Steam")) {
                generated.append(item)
            }
        }
        let managedPaths = Set(generated.map(\.id))
        let root = home.appendingPathComponent("Library/Application Support")
        return generated + CleanupFiles.children(root).filter { !managedPaths.contains($0.path) }.compactMap { url in
            target(url, url.lastPathComponent, .applicationData,
                   "Application data for this account. Unrecognized folders are shown for inspection.",
                   canRemove: false, rule: .ordinary)
        }
    }

    private func helperTargets() -> [CleanupTarget] {
        let userRoot = home.appendingPathComponent("Library/LaunchAgents")
        let systemRoots = includeSystemLocations
            ? [URL(fileURLWithPath: "/Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchDaemons")] : []
        var targets: [CleanupTarget] = []
        for directory in [userRoot] + systemRoots {
            for url in CleanupFiles.children(directory) {
                guard url.pathExtension == "plist", let plist = NSDictionary(contentsOf: url),
                      let label = plist["Label"] as? String, CleanupFiles.validLabel(label) else { continue }
                let program = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first
                let matchingApp = program.flatMap(CleanupFiles.appBundlePath)
                let bundle = matchingApp ?? CleanupFiles.helperOwner(label)
                let dependencies = bundle.map { ownerDependency([$0]) } ?? []
                let allowed = CleanupFiles.supportedHelper(label)
                let system = directory != userRoot
                let context = "Launch job \(label)." + (system && allowed ? " macOS may ask for an administrator password." : "")
                if let item = target(url, label, .background, context, dependencies: dependencies,
                                     canRemove: allowed, rule: .helper(label: label, system: system)) {
                    targets.append(item)
                }
                if allowed, let program, CleanupFiles.supportedPrivilegedHelper(program),
                   !targets.contains(where: { $0.id == program }) {
                    let executable = URL(fileURLWithPath: program)
                    let needed = CleanupDependency(label, removalTargetID: url.path)
                    if let item = target(executable, executable.lastPathComponent, .background,
                                         "Helper executable. Remove its startup file first.",
                                         dependencies: [needed], rule: .helper(label: label, system: true)) {
                        targets.append(item)
                    }
                }
            }
        }
        guard includeSystemLocations else { return targets }
        let fixed: [(String, [String])] = [
            ("/Library/Audio/Plug-Ins/HAL/OrayVirtualAudioDevice.driver", ["SunloginClient.app", "AweSun.app"]),
            ("/Library/sangfor/SDP/aTrust.app", ["aTrust.app"]),
            ("/Library/Application Support/aTrust", ["aTrust.app"])
        ]
        for (path, apps) in fixed {
            let url = URL(fileURLWithPath: path)
            let linked = targets.filter { item in
                if path.contains("aTrust") { return item.title.hasPrefix("com.sangfor.") && item.url.pathExtension == "plist" }
                return item.title.hasPrefix("com.oray.sunlogin.") && item.url.pathExtension == "plist"
            }.map { CleanupDependency($0.title, removalTargetID: $0.id) }
            if let item = target(url, url.lastPathComponent, .background, "May require administrator access and a restart.",
                                 dependencies: ownerDependency(apps) + linked, rule: .helper(label: "", system: true)) {
                targets.append(item)
            }
        }
        for path in ["/Library/PrivilegedHelperTools/us.zoom.ZoomDaemon",
                     "/Library/PrivilegedHelperTools/com.west2online.ClashXPro.ProxyConfigHelper"] {
            guard !targets.contains(where: { $0.id == path }) else { continue }
            let url = URL(fileURLWithPath: path)
            if let item = target(url, url.lastPathComponent, .background, "Leftover helper executable.",
                                 rule: .helper(label: url.lastPathComponent, system: true)) { targets.append(item) }
        }
        return targets
    }

    private func historicalBackgroundItems() -> [CleanupTarget] {
        guard let output = try? CleanupCommand.run("/usr/bin/sfltool", ["dumpbtm"], timeout: 8) else { return [] }
        let pattern = #"(?m)^[ \t]*URL: ((?:file://)?/(?:Library/Launch(?:Agents|Daemons)/[^\n]+\.plist|[^\n]+/Library/LaunchAgents/[^\n]+\.plist|[^\n]+/\.Trash/(?:Battle\.net|Steam)\.app))[ \t]*$"#
        var seen = Set<String>()
        return CleanupFiles.matchGroups(pattern, in: output).compactMap { match in
            guard let raw = match.last else { return nil }
            let path = raw.hasPrefix("file://") ? URL(string: raw)?.path : raw
            guard let path, seen.insert(path).inserted, CleanupFileIdentity(URL(fileURLWithPath: path)) == nil else { return nil }
            return CleanupTarget(url: URL(fileURLWithPath: path), title: URL(fileURLWithPath: path).lastPathComponent,
                                 kind: .background, bytes: 0, detail: "macOS still records this startup item, but the referenced file was not found. Restart and recheck Login Items.",
                                 usage: .unknown, dependencies: [], canRemove: false, identity: nil, rule: .ordinary)
        }
    }

    private func virtualDeviceTargets() -> [CleanupTarget] {
        CleanupFiles.children(CleanupFiles.avdRoot(home: home)).compactMap { url in
            guard url.pathExtension == "ini" else { return nil }
            return target(url, "Virtual device registration · " + url.deletingPathExtension().lastPathComponent,
                          .android, "Moves the registration and leaves the virtual device data intact.",
                          rule: .android(package: "avd"))
        }
    }

    private func chromeTargets() -> [CleanupTarget] {
        let root = home.appendingPathComponent("Library/Application Support/Google/Chrome")
        return CleanupFiles.children(root).flatMap { profile in
            let cacheRoot = profile.appendingPathComponent("Service Worker/CacheStorage")
            return CleanupFiles.children(cacheRoot).compactMap { url -> CleanupTarget? in
                guard let origin = CleanupFiles.chromeOrigin(url) else { return nil }
                return target(url, "\(origin) · \(profile.lastPathComponent)", .chrome,
                              "Clears local Cache Storage for this site. Sync any offline work and close the Chrome profile first. Offline resources will need to download again.",
                              usage: .unused, rule: .chrome(origin: origin))
            }
        }
    }

    private func vsCodeTargets() -> [CleanupTarget] {
        [".vscode/extensions", ".vscode-insiders/extensions"].flatMap { relative in
            let root = home.appendingPathComponent(relative)
            let obsolete = CleanupFiles.json(root.appendingPathComponent(".obsolete")) ?? [:]
            let active = CleanupFiles.vsCodeActive(root, home: home)
            return CleanupFiles.children(root).compactMap { url -> CleanupTarget? in
                let name = url.lastPathComponent
                guard name != "extensions.json", CleanupFiles.json(url.appendingPathComponent("package.json")) != nil else { return nil }
                let dependencies = active.contains(name) ? [CleanupDependency("VS Code extension registry")] : []
                let marked = obsolete[name] as? Bool == true && !active.isEmpty
                return target(url, name, .vscode,
                              marked ? "VS Code marked this version obsolete." : "VS Code has not verified this version is obsolete.",
                              usage: marked ? .unused : .unknown, dependencies: dependencies, rule: .vscode)
            }
        }
    }

    private func playwrightTargets(discovery: inout ProjectDiscovery) -> [CleanupTarget] {
        let root = home.appendingPathComponent("Library/Caches/ms-playwright")
        let links = root.appendingPathComponent(".links")
        for link in CleanupFiles.children(links) {
            guard let path = CleanupFiles.text(link, maximum: 4096)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  path.hasPrefix("/") else { continue }
            let core = URL(fileURLWithPath: path)
            guard !CleanupFiles.browserRevisions(core).isEmpty else { continue }
            if discovery.browserUsers.values.contains(where: { $0.contains(where: { dependency in
                guard let project = dependency.project else { return false }
                return core.path.hasPrefix(project.path + "/node_modules/")
            }) }) { continue }
            discovery.registerBrowser(core, name: path)
        }
        let python = home.appendingPathComponent("Library/Python")
        for versionDir in CleanupFiles.children(python) {
            let packages = versionDir.appendingPathComponent("lib/python/site-packages")
            let core = packages.appendingPathComponent("playwright/driver/package")
            if !CleanupFiles.browserRevisions(core).isEmpty { discovery.registerBrowser(core, name: "Python \(versionDir.lastPathComponent) Playwright") }
        }
        let browsers = CleanupFiles.children(root).compactMap { url -> CleanupTarget? in
            let name = url.lastPathComponent
            guard let revision = CleanupFiles.playwrightRevision(name) else { return nil }
            let users = (discovery.browserUsers[revision] ?? []).sorted { $0.name < $1.name }
            return target(url, name, .playwright, "Playwright browser binary. A matching package can download it again.",
                          usage: discovery.unresolvedPlaywright || discovery.gapCount > 0 ? .unknown : .unused,
                          dependencies: users, rule: .playwright(revision: revision))
        }
        return browsers + children(home.appendingPathComponent("Library/Caches/ms-playwright-go"),
                                   category: .playwright, rule: .ordinary, detail: "Playwright for Go driver. Reinstall the matching driver if a Go tool needs it.")
    }

    private func androidTargets(discovery: inout ProjectDiscovery) -> [CleanupTarget] {
        let fallback = home.appendingPathComponent("Library/Android/sdk")
        let configured = ["ANDROID_HOME", "ANDROID_SDK_ROOT"].compactMap { ProcessInfo.processInfo.environment[$0] }
            .filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0).standardizedFileURL }
        let sdkRoots = Set(configured + [fallback]).union(discovery.androidSDKRoots)
        let avdDependencies = CleanupFiles.avdReferences(home: home)
        return sdkRoots.flatMap { sdk -> [CleanupTarget] in
            var items: [CleanupTarget] = []
            for url in CleanupFiles.children(sdk.appendingPathComponent("ndk")) {
                let version = url.lastPathComponent
                guard CleanupFiles.validNDKVersion(version) else { continue }
                let revision = CleanupFiles.properties(url.appendingPathComponent("source.properties"))["Pkg.Revision"]
                if revision == version {
                    discovery.versions.insert(ProjectToolVersion(tool: .ndk, version: version, location: url))
                }
                let dependencies = (discovery.ndkUsers[version] ?? []).sorted { $0.name < $1.name }
                if let item = target(url, "NDK \(version)", .android,
                                     revision == nil ? "No package metadata was found. This could be an incomplete installation." : "Android native compiler and tools.",
                                     usage: discovery.unresolvedNDK || discovery.gapCount > 0 ? .unknown : .unused,
                                     dependencies: dependencies, rule: .android(package: "ndk;\(version)")) { items.append(item) }
            }
            let images = sdk.appendingPathComponent("system-images")
            for api in CleanupFiles.children(images) {
                for vendor in CleanupFiles.children(api) {
                    for arch in CleanupFiles.children(vendor) {
                        let relative = "system-images/\(api.lastPathComponent)/\(vendor.lastPathComponent)/\(arch.lastPathComponent)"
                        let package = relative.replacingOccurrences(of: "/", with: ";")
                        let deps = avdDependencies[relative] ?? []
                        if let item = target(arch, "\(api.lastPathComponent) · \(vendor.lastPathComponent) · \(arch.lastPathComponent)",
                                             .android, "Android emulator system image. Virtual device data is stored separately.",
                                             usage: .unknown, dependencies: deps, rule: .android(package: package)) { items.append(item) }
                    }
                }
            }
            let emulator = sdk.appendingPathComponent("emulator")
            if let item = target(emulator, "Android Emulator", .android,
                                 "Emulator program. Removing it preserves configured virtual devices.",
                                 usage: .unknown, rule: .android(package: "emulator")) { items.append(item) }
            return items
        }
    }
}

extension CleanupFiles {
    static func validFlutter(_ url: URL) -> Bool {
        url.lastPathComponent.range(of: #"^\d+\.\d+\.\d+(?:[-+.][A-Za-z0-9.-]+)?$"#, options: .regularExpression) != nil &&
        FileManager.default.isExecutableFile(atPath: url.appendingPathComponent("bin/flutter").path)
    }

    static func javaVersion(_ root: URL) -> String? {
        guard FileManager.default.isExecutableFile(atPath: root.appendingPathComponent("bin/java").path) else { return nil }
        let version = properties(root.appendingPathComponent("release"))["JAVA_VERSION"]
        return version?.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }

    static func validNDKVersion(_ value: String) -> Bool {
        value.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil
    }

    static func validLabel(_ value: String) -> Bool {
        value.range(of: #"^[a-zA-Z0-9_.-]+$"#, options: .regularExpression) != nil
    }

    static func appBundlePath(_ path: String) -> String? {
        URL(fileURLWithPath: path).pathComponents.first { $0.hasSuffix(".app") }
    }

    static func supportedHelper(_ label: String) -> Bool {
        let exact: Set<String> = ["netdisk_service", "com.valvesoftware.steamclean", "us.zoom.ZoomDaemon",
                                  "us.zoom.updater", "us.zoom.updater.login.check",
                                  "com.west2online.ClashXPro.ProxyConfigHelper",
                                  "com.sangfor.aTrustDaemon", "com.sangfor.aTrustTunnel", "com.sangfor.aTrustTunnelWatchDog",
                                  "com.sangfor.aTrustUninstallMonitor", "com.sangfor.limit.maxfiles",
                                  "com.oray.sunlogin.helper", "com.oray.sunlogin.service",
                                  "com.oray.sunlogin.desktopagent", "com.oray.sunlogin.client.startup"]
        return exact.contains(label)
    }

    static func helperOwner(_ label: String) -> String? {
        if label == "netdisk_service" { return "BaiduNetdisk_mac.app" }
        if label.hasPrefix("com.valvesoftware.") { return "Steam.app" }
        if label.hasPrefix("us.zoom.") { return "zoom.us.app" }
        if label.hasPrefix("com.oray.sunlogin.") { return "SunloginClient.app" }
        if label.hasPrefix("com.west2online.") { return "ClashXPro.app" }
        return nil
    }

    static func supportedPrivilegedHelper(_ path: String) -> Bool {
        ["/Library/PrivilegedHelperTools/us.zoom.ZoomDaemon",
         "/Library/PrivilegedHelperTools/com.west2online.ClashXPro.ProxyConfigHelper"].contains(path)
    }

    static func vsCodeActive(_ extensions: URL, home: URL) -> Set<String> {
        let insider = extensions.deletingLastPathComponent().lastPathComponent.contains("insiders")
        let app = insider ? "Code - Insiders" : "Code"
        let userData = home.appendingPathComponent("Library/Application Support/" + app + "/User")
        let profiles = children(userData.appendingPathComponent("profiles"))
        let manifests = ([extensions, userData] + profiles).map { $0.appendingPathComponent("extensions.json") }
        var paths = Set<String>()
        for manifest in manifests {
            guard let raw = text(manifest),
                  let array = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [[String: Any]] else { continue }
            for entry in array {
                if let relative = entry["relativeLocation"] as? String { paths.insert(relative) }
                if let location = entry["location"] as? [String: Any], let path = location["path"] as? String {
                    paths.insert(URL(fileURLWithPath: path).lastPathComponent)
                }
            }
        }
        return paths
    }

    static func playwrightRevision(_ name: String) -> String? {
        matchGroups(#"^(?:chromium|chromium_headless_shell)-([0-9]+)$"#, in: name).first?.last
    }

    static func avdRoot(home: URL) -> URL {
        let env = ProcessInfo.processInfo.environment
        if let explicit = env["ANDROID_AVD_HOME"], explicit.hasPrefix("/") {
            return URL(fileURLWithPath: explicit).standardizedFileURL
        }
        if let user = env["ANDROID_USER_HOME"], user.hasPrefix("/") {
            return URL(fileURLWithPath: user).appendingPathComponent("avd").standardizedFileURL
        }
        return home.appendingPathComponent(".android/avd")
    }

    static func avdReferences(home: URL) -> [String: [CleanupDependency]] {
        let root = avdRoot(home: home)
        var result: [String: [CleanupDependency]] = [:]
        for url in children(root) where url.pathExtension == "ini" {
            let info = properties(url)
            let path = info["path"].map { URL(fileURLWithPath: $0) } ??
                root.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".avd")
            let config = properties(path.appendingPathComponent("config.ini"))
            for (key, value) in config where key.hasPrefix("image.sysdir.") {
                let image = value.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let parts = image.components(separatedBy: "system-images/")
                let relative = "system-images/" + (parts.last ?? image)
                result[relative, default: []].append(CleanupDependency("Android virtual device \(url.deletingPathExtension().lastPathComponent)",
                                                                                        removalTargetID: url.path))
            }
        }
        return result
    }
}
