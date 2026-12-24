import Foundation
import SwiftUI
import AppKit
import CryptoKit

@MainActor
public final class BrewStore: ObservableObject {
    public static let shared = BrewStore()

    @Published public var installedPackages: [BrewPackage] = [] {
        didSet {
            rebuildInstalledLookupCaches()
        }
    }
    @Published public var catalogEntries: [CatalogEntry] = [] {
        didSet {
            rebuildFeaturedShowcaseEntries()
            recomputeSearchResults()
        }
    }
    @Published public var adoptCandidates: [AdoptCandidate] = [] {
        didSet {
            rebuildAdoptLookupCache()
            recomputeAdoptFilterResults()
        }
    }
    @Published public var ignoredAdoptTokens: Set<String> = []
    @Published public var showIgnoredAdoptCandidates: Bool = false {
        didSet {
            recomputeAdoptFilterResults()
        }
    }
    @Published public var localApplicationsSet: Set<String> = []
    @Published public private(set) var filteredCatalogEntries: [CatalogEntry] = []
    @Published public private(set) var featuredEssentialEntries: [CatalogEntry] = []
    @Published public private(set) var featuredDeveloperEntries: [CatalogEntry] = []
    @Published public private(set) var filteredAdoptCandidatesList: [AdoptCandidate] = []

    private var installedPackageMap: [String: BrewPackage] = [:]
    private var managedCaskAppBundles: Set<String> = []
    private var adoptCandidateByToken: [String: AdoptCandidate] = [:]

    @Published public var isBrewInstalled: Bool = (BrewCommandRunner.detectBrewExecutablePath() != nil)
    @Published public var copiedInstallCommand: Bool = false

    // App Management Permission state
    @Published public var hasAppManagementPermission: Bool = true

    @Published public var isLoadingInstalled: Bool = false
    @Published public var isLoadingCatalog: Bool = false
    @Published public var lastRefreshedAt: Date?
    @Published public var errorMessage: String?

    // UI Navigation & Filter State (stored on ObservableObject to avoid CommandLineTools missing SwiftUIMacros plugin for @State)
    @Published public var selectedTab: NavigationTab = .search
    @Published public var isSidebarCollapsed: Bool = false

    @Published public var installedSearchText: String = ""
    @Published public var installedCategory: InstalledFilterCategory = .all
    @Published public var showAllDependencies: Bool = false
    @Published public var onlyThirdPartyTaps: Bool = false
    @Published public var includeGreedyOutdated: Bool = false {
        didSet {
            guard !isInitializingPreferences else { return }
            UserDefaults.standard.set(includeGreedyOutdated, forKey: "BrewGUI.includeGreedyOutdated")
            if includeGreedyOutdated {
                probeOutdatedPackageSizes()
            }
        }
    }
    @Published public var packagePendingUninstall: BrewPackage?

    @Published public var catalogSearchQuery: String = "" {
        didSet {
            recomputeSearchResults()
            recomputeAdoptFilterResults()
        }
    }
    @Published public var catalogTypeFilter: SearchTypeFilter = .all {
        didSet {
            recomputeSearchResults()
            recomputeAdoptFilterResults()
        }
    }
    @Published public var selectedSearchCategory: SearchCategoryPreset = .all {
        didSet {
            recomputeSearchResults()
        }
    }
    @Published public var showAllDefaultCatalogList: Bool = false
    @Published public var isInstalledAdoptBannerDismissed: Bool = false

    // Batch Install state
    @Published public var batchInputText: String = ""
    @Published public var batchItems: [BatchInstallItem] = []
    @Published public var batchExportCopiedMessage: String?
    @Published public var batchDetectedMissingTaps: [String] = []
    @Published public var batchMemoApps: [BatchMemoApp] = []
    @Published public var isBatchMemoExpanded: Bool = false

    // MenuBar & App Preferences (Language, Mirror Source, Silent Launch at Login, Auto Check Updates, Self-Update)
    @Published public var appLanguage: AppLanguage = AppLanguage.current {
        didSet {
            AppLanguage.current = appLanguage
        }
    }
    @Published public var mirrorSource: BrewMirrorSource = .auto {
        didSet {
            guard !isInitializingPreferences else { return }
            UserDefaults.standard.set(mirrorSource.rawValue, forKey: "BrewGUI.mirrorSource")
            Task {
                await applyOrProbeMirrorSource()
            }
        }
    }
    @Published public var resolvedMirror: BrewMirrorSource = .official
    @Published public var mirrorLatenciesMs: [BrewMirrorSource: Int] = [:]
    @Published public var isProbingMirrors: Bool = false

    // Onboarding & Adopt Guide State
    @Published public var homebrewInstallState: HomebrewInstallState = .idle
    @Published public var homebrewInstallLog: String = ""
    @Published public var showTerminalFallbackInGuide: Bool = false
    @Published public var showAdoptGuideSheet: Bool = false

    @Published public var selfUpdateState: AppSelfUpdateState = .idle

    @Published public var launchAtLoginSilent: Bool = false {
        didSet {
            guard !isInitializingPreferences else { return }
            updateLaunchAgentPlist(enabled: launchAtLoginSilent)
        }
    }
    @Published public var autoUpdateInterval: AutoUpdateInterval = .off {
        didSet {
            guard !isInitializingPreferences else { return }
            UserDefaults.standard.set(autoUpdateInterval.rawValue, forKey: "BrewGUI.autoUpdateIntervalHours")
            rescheduleAutoUpdateTimer()
        }
    }

    // Task Queue & Terminal Drawer state
    @Published public var taskQueue: [BrewTaskItem] = []
    @Published public var currentTask: BrewTaskItem?
    @Published public var lastFailedOrSkippedTasks: [BrewTaskItem] = []
    @Published public var activeDownloadInfo: ActiveDownloadInfo?
    @Published public var terminalLog: String = ""
    @Published public var isTerminalDrawerExpanded: Bool = false

    // Package Download Size Probing & Maintenance Cache State
    @Published public var packageSizesByToken: [String: Int64] = [:]
    @Published public var isProbingSizes: Bool = false
    @Published public var maintenanceSubTab: MaintenanceSubTab = .cacheAndOrphans
    @Published public var cachedDownloadFiles: [CachedDownloadFile] = []
    @Published public var orphanFormulae: [String] = []
    @Published public var isScanningOrphans: Bool = false
    @Published public var appLeftovers: [AppLeftoverItem] = []
    @Published public var isScanningLeftovers: Bool = false
    @Published public var hasScannedLeftovers: Bool = false
    @Published public var ignoredLeftoverPaths: Set<String> = []
    @Published public var showIgnoredLeftoversSection: Bool = false
    @Published public var confirmPermanentDeleteLeftovers: Bool = false
    @Published public var brewServices: [BrewServiceItem] = []
    @Published public var isLoadingServices: Bool = false
    @Published public var doctorState: BrewDoctorState = .idle
    @Published public var tappedRepositories: [String] = []
    @Published public var untrustedTapRepositories: Set<String> = []
    @Published public var supportsTapTrust: Bool = false
    @Published public var isLoadingTaps: Bool = false
    @Published public var newTapInput: String = ""
    @Published public var isProcessingQueue: Bool = false

    // v3.0 UX Feedback & Package Detail Inspector State
    @Published public var latestOutcomeFeedback: TaskOutcomeFeedback?
    @Published public var inspectedTarget: InspectedPackageTarget? {
        didSet {
            if let target = inspectedTarget {
                loadInspectedPackageDetail(for: target)
            } else {
                inspectedDetailInfo = nil
                isLoadingPackageDetail = false
            }
        }
    }
    @Published public var inspectedDetailInfo: PackageDetailInfo?
    @Published public var isLoadingPackageDetail: Bool = false

    private var currentTaskOutputSlice: String = ""

    private var packageSizesByFileName: [String: Int64] = [:]
    private var stopAllRequested: Bool = false
    private var skipCurrentRequested: Bool = false
    private var isInitializingPreferences: Bool = true
    private var autoUpdateTimer: Timer?
    private var downloadMonitorTimer: Timer?
    private var lastIncompleteSnapshot: (path: String, bytes: Int64, time: Date)?
    private var lastValidDownloadTime: Date?
    private var smoothedSpeedBytesPerSec: Double = 0
    private var postQueueMaintenanceTask: Task<Void, Never>?
    private var batchParseDebounceTask: Task<Void, Never>?
    private var pendingCatalogRebuildAfterMaintenance: Bool = false

    private init() {
        BrewCommandRunner.rotateLogIfNeeded()
        let startStamp = Self.dateTimeFormatter.string(from: Date())
        let brewPath = BrewCommandRunner.detectBrewExecutablePath() ?? "NOT_FOUND"
        let isSilent = CommandLine.arguments.contains("--silent")
        BrewCommandRunner.appendToDiskLog("\n=== [\(startStamp)] BrewGUI v\(AppConstants.versionString) Started (brew: \(brewPath), silent: \(isSilent)) ===\n")
        loadIgnoredAdoptTokens()
        loadIgnoredLeftoverPaths()
        loadMenuBarPreferences()
        if !CommandLine.arguments.contains("--export-screenshots") && !CommandLine.arguments.contains("--self-test") {
            NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, !self.hasAppManagementPermission else { return }
                    self.recheckAppManagementPermissionSilently()
                }
            }
            Task {
                await applyOrProbeMirrorSource()
                await initialLoad()
                requestAndCheckAppManagementPermission()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                await checkForAppUpdate(userInitiated: false)
            }
        }
    }

    public var outdatedPackages: [BrewPackage] {
        installedPackages.filter { $0.isOutdated || $0.hasBundleVersionMismatch || (includeGreedyOutdated && $0.isGreedyOutdated) }
    }

    public var outdatedCount: Int {
        outdatedPackages.count
    }

    public var greedyOnlyOutdatedCount: Int {
        installedPackages.filter { $0.isGreedyOutdated }.count
    }

    public var thirdPartyInstalledCount: Int {
        installedPackages.filter { pkg in
            guard let tap = pkg.tap, !tap.isEmpty else { return false }
            return showAllDependencies || pkg.isTopLevel
        }.count
    }

    public var activeAdoptCandidates: [AdoptCandidate] {
        adoptCandidates.filter { !$0.isIgnored }
    }

    public var suggestedIgnoreAdoptCandidates: [AdoptCandidate] {
        activeAdoptCandidates.filter { $0.isSuggestedToIgnore }
    }

    public var ignoredAdoptCandidatesList: [AdoptCandidate] {
        adoptCandidates.filter { $0.isIgnored }
    }

    public var totalCachedDownloadsBytes: Int64 {
        cachedDownloadFiles.reduce(0) { $0 + $1.sizeBytes }
    }

    public var totalLeftoversBytes: Int64 {
        appLeftovers.reduce(0) { $0 + $1.sizeBytes }
    }

    public var totalSelectedLeftoversBytes: Int64 {
        appLeftovers.filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    public var selectedLeftoversCount: Int {
        appLeftovers.filter(\.isSelected).count
    }

    public var runningServicesCount: Int {
        brewServices.filter(\.isRunning).count
    }

    public func formattedSize(for token: String) -> String? {
        guard let bytes = packageSizesByToken[token.lowercased()], bytes > 0 else { return nil }
        return AppConstants.formatBytes(bytes)
    }

    public func sizeBytes(for token: String) -> Int64? {
        packageSizesByToken[token.lowercased()]
    }

    // MARK: - App Management Permission (macOS Privacy & Security -> App Management)

    /// Proactively probe /Applications bundle write access so macOS triggers the native "BrewGUI would like to update or delete other applications" prompt on first launch rather than failing mid-brew-operation.
    public func requestAndCheckAppManagementPermission() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: "/Applications") else { return }
        // Pick a non-system third-party .app in /Applications whose Contents directory is owned by the user
        let uid = getuid()
        for item in items where item.hasSuffix(".app") && item != "Safari.app" && item != "BrewGUI.app" {
            let contentsPath = "/Applications/\(item)/Contents"
            guard let attrs = try? fm.attributesOfItem(atPath: contentsPath),
                  let ownerID = attrs[.ownerAccountID] as? NSNumber,
                  ownerID.uint32Value == uid else {
                continue
            }
            // Touching modificationDate or probing a harmless temp file inside a third-party .app bundle triggers the macOS TCC App Management prompt
            let probePath = "\(contentsPath)/.brewgui_permission_probe"
            if fm.createFile(atPath: probePath, contents: Data(), attributes: nil) {
                try? fm.removeItem(atPath: probePath)
                hasAppManagementPermission = true
                BrewCommandRunner.appendToDiskLog("[Permission] App Management permission verified via \(item)\n")
            } else {
                hasAppManagementPermission = false
                BrewCommandRunner.appendToDiskLog("[Permission] App Management permission denied or pending for \(item)\n")
                // Schedule a delayed silent recheck in case macOS TCC was asynchronously validating a newly updated binary signature
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    guard let self, !self.hasAppManagementPermission else { return }
                    self.recheckAppManagementPermissionSilently()
                }
            }
            return
        }
    }

    private func recheckAppManagementPermissionSilently() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: "/Applications") else { return }
        let uid = getuid()
        for item in items where item.hasSuffix(".app") && item != "Safari.app" && item != "BrewGUI.app" {
            let contentsPath = "/Applications/\(item)/Contents"
            guard let attrs = try? fm.attributesOfItem(atPath: contentsPath),
                  let ownerID = attrs[.ownerAccountID] as? NSNumber,
                  ownerID.uint32Value == uid else {
                continue
            }
            let probePath = "\(contentsPath)/.brewgui_permission_probe"
            if fm.createFile(atPath: probePath, contents: Data(), attributes: nil) {
                try? fm.removeItem(atPath: probePath)
                hasAppManagementPermission = true
                BrewCommandRunner.appendToDiskLog("[Permission] App Management permission verified on recheck via \(item)\n")
            }
            return
        }
    }

    public func openSystemAppManagementSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Launch at Login (Silent) & Auto Update Timer

    private var launchAgentPlistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/local.orca.BrewGUI.plist")
    }

    private func loadMenuBarPreferences() {
        isInitializingPreferences = true
        defer { isInitializingPreferences = false }

        launchAtLoginSilent = FileManager.default.fileExists(atPath: launchAgentPlistURL.path)
        includeGreedyOutdated = UserDefaults.standard.bool(forKey: "BrewGUI.includeGreedyOutdated")
        let savedHours = UserDefaults.standard.integer(forKey: "BrewGUI.autoUpdateIntervalHours")
        autoUpdateInterval = AutoUpdateInterval(rawValue: savedHours) ?? .off
        if let savedMirror = UserDefaults.standard.string(forKey: "BrewGUI.mirrorSource"),
           let parsedMirror = BrewMirrorSource(rawValue: savedMirror) {
            mirrorSource = parsedMirror
        } else {
            mirrorSource = .auto
        }
        rescheduleAutoUpdateTimer()
    }

    private func updateLaunchAgentPlist(enabled: Bool) {
        let fm = FileManager.default
        let plistURL = launchAgentPlistURL
        if !enabled {
            try? fm.removeItem(at: plistURL)
            BrewCommandRunner.appendToDiskLog("[Preferences] Disabled LaunchAtLogin (removed \(plistURL.path))\n")
            return
        }

        // Resolve executable path (prefer /Applications/BrewGUI.app if installed there, otherwise current bundle executable)
        let appInApplications = "/Applications/BrewGUI.app/Contents/MacOS/BrewGUI"
        let currentExec = Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments.first ?? appInApplications
        let targetExec = fm.isExecutableFile(atPath: appInApplications) ? appInApplications : currentExec

        let launchAgentsDir = plistURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: launchAgentsDir.path) {
            try? fm.createDirectory(at: launchAgentsDir, withIntermediateDirectories: true)
        }

        let plistDict: [String: Any] = [
            "Label": "local.orca.BrewGUI",
            "ProgramArguments": [targetExec, "--silent"],
            "RunAtLoad": true,
            "ProcessType": "Interactive"
        ]
        do {
            let plistData = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
            try plistData.write(to: plistURL, options: .atomic)
            BrewCommandRunner.appendToDiskLog("[Preferences] Enabled silent LaunchAtLogin -> \(targetExec) --silent\n")
        } catch {
            BrewCommandRunner.appendToDiskLog("[Preferences] Failed to write LaunchAgent plist: \(error.localizedDescription)\n")
        }
    }

    private func rescheduleAutoUpdateTimer() {
        autoUpdateTimer?.invalidate()
        autoUpdateTimer = nil

        guard autoUpdateInterval != .off else { return }
        let intervalSeconds = TimeInterval(autoUpdateInterval.rawValue * 3600)

        // Check every 15 minutes whether elapsed time since last auto-check >= intervalSeconds
        autoUpdateTimer = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkAndRunScheduledAutoUpdate(intervalSeconds: intervalSeconds)
            }
        }
        // Also check once shortly after startup
        checkAndRunScheduledAutoUpdate(intervalSeconds: intervalSeconds)
    }

    private func checkAndRunScheduledAutoUpdate(intervalSeconds: TimeInterval) {
        guard isBrewInstalled, !isProcessingQueue, taskQueue.isEmpty else { return }
        let lastTs = UserDefaults.standard.double(forKey: "BrewGUI.lastAutoUpdateTimestamp")
        let now = Date().timeIntervalSince1970
        if lastTs == 0 {
            UserDefaults.standard.set(now, forKey: "BrewGUI.lastAutoUpdateTimestamp")
            return
        }
        if now - lastTs >= intervalSeconds {
            UserDefaults.standard.set(now, forKey: "BrewGUI.lastAutoUpdateTimestamp")
            let stamp = Self.dateTimeFormatter.string(from: Date())
            BrewCommandRunner.appendToDiskLog("\n[\(stamp)] [AutoUpdate] Triggered scheduled brew update (interval: \(autoUpdateInterval.label))\n")
            Task {
                await checkForAppUpdate(userInitiated: false)
                checkUpdates(expandDrawer: false)
            }
        }
    }

    // MARK: - Mirror Source Probing & Scheduling

    public func applyOrProbeMirrorSource() async {
        if mirrorSource != .auto {
            resolvedMirror = mirrorSource
            await BrewCommandRunner.shared.setActiveMirror(mirrorSource)
            let stamp = Self.dateTimeFormatter.string(from: Date())
            BrewCommandRunner.appendToDiskLog("[\(stamp)] [Mirror] Set explicit mirror source: \(mirrorSource.rawValue)\n")
            return
        }
        await probeAndResolveMirror()
    }

    public func probeAndResolveMirror() async {
        isProbingMirrors = true
        defer { isProbingMirrors = false }

        let candidates: [BrewMirrorSource] = [.ustc, .tuna, .official]
        var measured: [BrewMirrorSource: Int] = [:]

        await withTaskGroup(of: (BrewMirrorSource, Int?).self) { group in
            for src in candidates {
                let urlStr = src.probeURLString
                group.addTask {
                    let ms = await Self.measureLatencyMs(urlString: urlStr)
                    return (src, ms)
                }
            }
            for await (src, ms) in group {
                if let ms {
                    measured[src] = ms
                }
            }
        }

        mirrorLatenciesMs = measured

        let chosen: BrewMirrorSource
        if mirrorSource != .auto {
            chosen = mirrorSource
        } else if let offMs = measured[.official], offMs <= 450,
                  offMs <= (measured[.ustc] ?? Int.max),
                  offMs <= (measured[.tuna] ?? Int.max) {
            chosen = .official
        } else if let ustcMs = measured[.ustc], let tunaMs = measured[.tuna] {
            chosen = (ustcMs <= tunaMs) ? .ustc : .tuna
        } else if measured[.ustc] != nil {
            chosen = .ustc
        } else if measured[.tuna] != nil {
            chosen = .tuna
        } else if measured[.official] != nil {
            chosen = .official
        } else {
            chosen = .ustc
        }

        resolvedMirror = chosen
        await BrewCommandRunner.shared.setActiveMirror(chosen)
        let summary = candidates.map { src in
            if let ms = measured[src] { return "\(src.rawValue)=\(ms)ms" }
            return "\(src.rawValue)=timeout"
        }.joined(separator: ", ")
        let stamp = Self.dateTimeFormatter.string(from: Date())
        BrewCommandRunner.appendToDiskLog("[\(stamp)] [Mirror] Auto-probe resolved to \(chosen.rawValue) (\(summary))\n")
    }

    private static func measureLatencyMs(urlString: String) async -> Int? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.timeoutInterval = 3.0
        let start = DispatchTime.now()
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, (200...399).contains(http.statusCode) {
                let elapsedNs = DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds
                return max(1, Int(elapsedNs / 1_000_000))
            }
        } catch {}
        return nil
    }

    // MARK: - In-App Terminal-Free Homebrew GUI Installer

    public func installHomebrewInApp() {
        guard !homebrewInstallState.isRunning else { return }
        homebrewInstallLog = ""
        homebrewInstallState = .probingMirrors

        Task { @MainActor in
            let appendInstallLog: (String) -> Void = { [weak self = self] chunk in
                guard let self else { return }
                self.homebrewInstallLog.append(chunk)
                BrewCommandRunner.appendToDiskLog(chunk)
            }

            let stamp = Self.dateTimeFormatter.string(from: Date())
            appendInstallLog("\n[\(stamp)] ==> [1/4] \(tr("正在测速并选择最佳 Homebrew 安装源…", "正在測速並選擇最佳 Homebrew 安裝源…", "Probing mirrors for fastest Homebrew installation source…"))\n")
            await probeAndResolveMirror()

            let activeMirror = (mirrorSource == .auto) ? resolvedMirror : mirrorSource
            let latencyNote = mirrorLatenciesMs[activeMirror].map { " (\($0) ms)" } ?? ""
            appendInstallLog("==> \(tr("已选定安装源", "已選定安裝源", "Selected mirror")): \(activeMirror.label)\(latencyNote)\n")

            homebrewInstallState = .authorizing
            appendInstallLog("==> [2/4] \(tr("正在获取官方安装脚本并请求管理员权限…", "正在取得官方安裝腳本並請求管理員權限…", "Fetching installer script and requesting administrator authorization…"))\n")

            let scriptURLs: [String] = {
                switch activeMirror {
                case .ustc, .tuna:
                    return [
                        "https://mirrors.ustc.edu.cn/misc/brew-install.sh",
                        "https://ghfast.top/https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh",
                        "https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh"
                    ]
                case .auto, .official:
                    return [
                        "https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh",
                        "https://ghfast.top/https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh",
                        "https://mirrors.ustc.edu.cn/misc/brew-install.sh"
                    ]
                }
            }()

            var fetchedScript: String? = nil
            for urlStr in scriptURLs {
                guard let url = URL(string: urlStr) else { continue }
                var req = URLRequest(url: url)
                req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                req.timeoutInterval = 12.0
                if let (data, resp) = try? await URLSession.shared.data(for: req),
                   let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                   let text = String(data: data, encoding: .utf8),
                   text.contains("HOMEBREW_PREFIX") {
                    fetchedScript = text
                    appendInstallLog("✓ \(tr("成功获取安装脚本", "成功取得安裝腳本", "Fetched installer script")) (\(urlStr))\n")
                    break
                }
            }

            guard let rawScript = fetchedScript else {
                let errMsg = tr("无法下载 Homebrew 安装脚本，请检查网络连接或切换国内镜像源重试。", "無法下載 Homebrew 安裝腳本，請檢查網路連線或切換國內鏡像源重試。", "Failed to download Homebrew install script. Please check network or switch mirror.")
                homebrewInstallState = .failed(errMsg)
                appendInstallLog("✗ \(errMsg)\n")
                return
            }

            guard let askpassPath = try? await BrewCommandRunner.shared.ensureAskpassScript() else {
                let errMsg = tr("无法准备密码授权组件", "無法準備密碼授權元件", "Failed to prepare authorization helper")
                homebrewInstallState = .failed(errMsg)
                return
            }

            let fm = FileManager.default
            guard let appSupportDir = try? BrewCommandRunner.appSupportDirectory() else {
                let errMsg = tr("无法访问应用私有目录", "無法存取應用私有目錄", "Failed to access app support directory")
                homebrewInstallState = .failed(errMsg)
                return
            }
            let scriptsDir = appSupportDir.appendingPathComponent("scripts", isDirectory: true)
            try? fm.createDirectory(at: scriptsDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let runToken = UUID().uuidString.prefix(8)
            let sudoWrapperPath = scriptsDir.appendingPathComponent("sudo_askpass_\(runToken).sh").path
            let installerScriptPath = scriptsDir.appendingPathComponent("homebrew_install_\(runToken).sh").path
            defer {
                try? fm.removeItem(atPath: installerScriptPath)
                try? fm.removeItem(atPath: sudoWrapperPath)
            }

            do {
                let wrapperContent = """
                #!/bin/sh
                exec /usr/bin/sudo -A "$@"
                """
                try wrapperContent.write(toFile: sudoWrapperPath, atomically: true, encoding: .utf8)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sudoWrapperPath)

                // Pre-verify administrator password via native macOS GUI dialog before running the full script
                var authEnv = ProcessInfo.processInfo.environment
                authEnv["SUDO_ASKPASS"] = askpassPath
                authEnv["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                let authStatus = try await BrewCommandRunner.shared.runExecutableStreaming(
                    executablePath: "/usr/bin/sudo",
                    arguments: ["-A", "-v"],
                    environment: authEnv
                ) { chunk in
                    Task { @MainActor in appendInstallLog(chunk) }
                }

                guard authStatus == 0 else {
                    let cancelMsg = tr("管理员密码授权已取消或密码错误，安装中止。", "管理員密碼授權已取消或密碼錯誤，安裝中止。", "Administrator authentication cancelled or failed.")
                    homebrewInstallState = .failed(cancelMsg)
                    appendInstallLog("✗ \(cancelMsg)\n")
                    return
                }

                appendInstallLog("✓ \(tr("管理员授权通过，开始自动化部署 Homebrew…", "管理員授權通過，開始自動化部署 Homebrew…", "Authorization succeeded. Deploying Homebrew…"))\n")
                homebrewInstallState = .installing(tr("正在下载并部署 /opt/homebrew…", "正在下載並部署 /opt/homebrew…", "Downloading and deploying /opt/homebrew…"))

                // Rewrite /usr/bin/sudo calls in install.sh to our SUDO_ASKPASS wrapper so non-TTY sudo calls never fail
                let patchedScript = rawScript.replacingOccurrences(of: "/usr/bin/sudo", with: sudoWrapperPath)
                try patchedScript.write(toFile: installerScriptPath, atomically: true, encoding: .utf8)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installerScriptPath)

                var installEnv = authEnv
                installEnv["NONINTERACTIVE"] = "1"
                installEnv["CI"] = "1"
                for (k, v) in activeMirror.installEnvironmentVariables {
                    installEnv[k] = v
                }

                appendInstallLog("==> [3/4] \(tr("正在执行免交互安装 (NONINTERACTIVE=1)…", "正在執行免互動安裝 (NONINTERACTIVE=1)…", "Running non-interactive installation (NONINTERACTIVE=1)…"))\n")

                let exitCode = try await BrewCommandRunner.shared.runExecutableStreaming(
                    executablePath: "/bin/bash",
                    arguments: [installerScriptPath],
                    environment: installEnv
                ) { [weak self = self] chunk in
                    Task { @MainActor in
                        appendInstallLog(chunk)
                        if let self, case .installing = self.homebrewInstallState {
                            if let arrowLine = chunk.split(whereSeparator: \.isNewline).last(where: { $0.contains("==>") }) {
                                let cleanStep = String(arrowLine).replacingOccurrences(of: "==>", with: "").trimmingCharacters(in: .whitespaces)
                                if !cleanStep.isEmpty {
                                    self.homebrewInstallState = .installing(cleanStep)
                                }
                            }
                        }
                    }
                }

                try? fm.removeItem(atPath: installerScriptPath)
                try? fm.removeItem(atPath: sudoWrapperPath)

                if let detectedBrew = BrewCommandRunner.detectBrewExecutablePath() {
                    homebrewInstallState = .configuringPath
                    appendInstallLog("\n==> [4/4] \(tr("正在自动配置 ~/.zprofile 环境变量…", "正在自動配置 ~/.zprofile 環境變數…", "Configuring ~/.zprofile PATH environment…"))\n")
                    Self.ensureShellProfileConfigured(brewPath: detectedBrew)
                    appendInstallLog("✓ \(tr("Homebrew 安装与环境配置已全部完成！", "Homebrew 安裝與環境配置已全部完成！", "Homebrew installation and PATH setup completed!"))\n")
                    homebrewInstallState = .succeeded
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    recheckBrewInstallation()
                } else {
                    let failMsg = tr("安装进程已结束 (退出码 \(exitCode))，但未检测到 /opt/homebrew/bin/brew。请查看上方日志或切换镜像源重试。", "安裝行程已結束 (退出碼 \(exitCode))，但未偵測到 /opt/homebrew/bin/brew。請查看上方日誌或切換鏡像源重試。", "Installer exited (code \(exitCode)), but /opt/homebrew/bin/brew was not found. Check log or try another mirror.")
                    homebrewInstallState = .failed(failMsg)
                    appendInstallLog("✗ \(failMsg)\n")
                }
            } catch {
                let errMsg = error.localizedDescription
                homebrewInstallState = .failed(errMsg)
                appendInstallLog("✗ \(errMsg)\n")
            }
        }
    }

    public func cancelHomebrewInstall() {
        Task {
            await BrewCommandRunner.shared.terminateActiveProcess()
            await MainActor.run {
                let msg = tr("已手动停止安装", "已手動停止安裝", "Installation stopped by user")
                self.homebrewInstallState = .failed(msg)
                self.homebrewInstallLog.append("\n⏹ \(msg)\n")
            }
        }
    }

    public static func ensureShellProfileConfigured(brewPath: String) {
        let fm = FileManager.default
        let zprofileURL = fm.homeDirectoryForCurrentUser.appendingPathComponent(".zprofile")
        let evalLine = "eval \"$(\(brewPath) shellenv)\""
        let existing = (try? String(contentsOf: zprofileURL, encoding: .utf8)) ?? ""
        guard !existing.contains("brew shellenv") else { return }
        let addition = (existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n")
            + "# Added by BrewGUI for Homebrew\n"
            + evalLine + "\n"
        let updated = existing + addition
        try? updated.write(to: zprofileURL, atomically: true, encoding: .utf8)
    }

    // MARK: - In-App Self-Update (Checking version.json, SHA256 Verification & Hot-Swap)

    public static func isRemoteVersionNewer(remote: String, local: String) -> Bool {
        let cleanRemote = remote.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "^v", with: "", options: .regularExpression)
        let cleanLocal = local.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "^v", with: "", options: .regularExpression)
        if cleanRemote == cleanLocal { return false }
        return cleanLocal.compare(cleanRemote, options: .numeric) == .orderedAscending
    }

    public func checkForAppUpdate(userInitiated: Bool = false) async {
        switch selfUpdateState {
        case .checking, .downloading, .verifyingAndInstalling:
            return
        default:
            break
        }
        if userInitiated {
            selfUpdateState = .checking
        }

        let candidateURLs = [
            AppConstants.githubVersionJSONURL,
            AppConstants.officialSiteVersionJSONURL
        ]

        var fetchedInfo: RemoteVersionInfo? = nil
        var lastErr: String = ""

        for urlStr in candidateURLs {
            guard let url = URL(string: urlStr) else { continue }
            var req = URLRequest(url: url)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            req.timeoutInterval = 8.0
            req.setValue("BrewGUI/\(AppConstants.versionString)", forHTTPHeaderField: "User-Agent")
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                   let decoded = try? JSONDecoder().decode(RemoteVersionInfo.self, from: data) {
                    fetchedInfo = decoded
                    break
                }
            } catch {
                lastErr = error.localizedDescription
            }
        }

        let stamp = Self.dateTimeFormatter.string(from: Date())
        guard let remote = fetchedInfo else {
            if userInitiated {
                selfUpdateState = .failed(tr("检查更新失败", "檢查更新失敗", "Update check failed"))
                BrewCommandRunner.appendToDiskLog("[\(stamp)] [SelfUpdate] Manual check failed: \(lastErr)\n")
            } else {
                BrewCommandRunner.appendToDiskLog("[\(stamp)] [SelfUpdate] Silent check skipped (unreachable: \(lastErr))\n")
            }
            return
        }

        if Self.isRemoteVersionNewer(remote: remote.version, local: AppConstants.versionString) {
            selfUpdateState = .updateAvailable(remote)
            BrewCommandRunner.appendToDiskLog("[\(stamp)] [SelfUpdate] Update available: v\(remote.version) (current: v\(AppConstants.versionString))\n")
        } else {
            selfUpdateState = .upToDate(remote.version)
            BrewCommandRunner.appendToDiskLog("[\(stamp)] [SelfUpdate] Already up to date (v\(AppConstants.versionString), remote: v\(remote.version))\n")
        }
    }

    public func performAppSelfUpdate(_ remote: RemoteVersionInfo) {
        Task { @MainActor in
            selfUpdateState = .downloading(remote, 0.02)
            let stamp = Self.dateTimeFormatter.string(from: Date())
            appendLog("\n[\(stamp)] [SelfUpdate] \(tr("开始下载 BrewGUI", "開始下載 BrewGUI", "Downloading BrewGUI")) v\(remote.version)…\n")

            let candidateDownloadURLs = [
                remote.download_url,
                AppConstants.githubMirrorPrefix + remote.download_url
            ]

            var downloadedData: Data? = nil
            var lastErrorMsg = ""

            for urlStr in candidateDownloadURLs {
                guard let url = URL(string: urlStr) else { continue }
                var req = URLRequest(url: url)
                req.timeoutInterval = 60.0
                req.setValue("BrewGUI/\(AppConstants.versionString)", forHTTPHeaderField: "User-Agent")
                do {
                    let (bytesStream, resp) = try await URLSession.shared.bytes(for: req)
                    guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                        continue
                    }
                    let expectedLen = max(http.expectedContentLength, 3_000_000)
                    var buffer = Data()
                    buffer.reserveCapacity(Int(expectedLen))
                    var lastReportBytes = 0
                    for try await byte in bytesStream {
                        buffer.append(byte)
                        if buffer.count - lastReportBytes >= 98_304 {
                            lastReportBytes = buffer.count
                            let prog = min(0.98, max(0.05, Double(buffer.count) / Double(expectedLen)))
                            self.selfUpdateState = .downloading(remote, prog)
                        }
                    }
                    if buffer.count > 100_000 {
                        downloadedData = buffer
                        break
                    }
                } catch {
                    lastErrorMsg = error.localizedDescription
                }
            }

            guard let dmgData = downloadedData else {
                let msg = tr("下载更新包失败", "下載更新包失敗", "Failed to download update")
                selfUpdateState = .failed(msg)
                appendLog("[SelfUpdate] ✗ \(msg): \(lastErrorMsg)\n")
                return
            }

            selfUpdateState = .verifyingAndInstalling(remote)

            // Verify SHA256 checksum (mandatory 64-char hex digest — never bypass empty checksum)
            let digest = SHA256.hash(data: dmgData)
            let calculatedSHA256 = digest.map { String(format: "%02x", $0) }.joined().lowercased()
            let expectedSHA256 = remote.sha256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

            let isValidHexSHA256 = expectedSHA256.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
            guard isValidHexSHA256, calculatedSHA256 == expectedSHA256 else {
                let msg = isValidHexSHA256
                    ? tr("SHA256 校验失败，已中止更新", "SHA256 校驗失敗，已中止更新", "SHA256 mismatch, update aborted")
                    : tr("更新清单缺少有效的 SHA256 校验值，已中止更新", "更新清單缺少有效的 SHA256 校驗值，已中止更新", "Missing valid SHA256 checksum in manifest, update aborted")
                selfUpdateState = .failed(msg)
                appendLog("[SelfUpdate] ✗ \(msg) (expected: \(expectedSHA256), actual: \(calculatedSHA256))\n")
                return
            }

            let safeVersion = remote.version.trimmingCharacters(in: .whitespacesAndNewlines)
            guard safeVersion.range(of: "^[0-9A-Za-z._-]+$", options: .regularExpression) != nil else {
                let msg = tr("更新版本号格式异常，已中止更新", "更新版本號格式異常，已中止更新", "Invalid version string, update aborted")
                selfUpdateState = .failed(msg)
                appendLog("[SelfUpdate] ✗ \(msg): \(remote.version)\n")
                return
            }

            appendLog("[SelfUpdate] ✓ SHA256 \(tr("校验通过", "校驗通過", "verified")) (\(calculatedSHA256.prefix(12))…)\n")

            let fm = FileManager.default
            guard let appSupportDir = try? BrewCommandRunner.appSupportDirectory() else {
                let msg = tr("无法访问应用私有目录", "無法存取應用私有目錄", "Failed to access app support directory")
                selfUpdateState = .failed(msg)
                return
            }
            let updatesDir = appSupportDir.appendingPathComponent("updates", isDirectory: true)
            let token = UUID().uuidString.prefix(8)
            let dmgURL = updatesDir.appendingPathComponent("BrewGUI-Update-\(safeVersion)-\(token).dmg")
            let mountDir = updatesDir.appendingPathComponent("mount_\(token)", isDirectory: true).path

            do {
                try fm.createDirectory(at: updatesDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try? fm.removeItem(at: dmgURL)
                try dmgData.write(to: dmgURL, options: .atomic)
                try fm.createDirectory(atPath: mountDir, withIntermediateDirectories: true)

                let attachProc = Process()
                attachProc.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
                attachProc.arguments = ["attach", "-nobrowse", "-readonly", "-mountpoint", mountDir, dmgURL.path]
                try attachProc.run()
                attachProc.waitUntilExit()

                let mountedAppPath = "\(mountDir)/BrewGUI.app"
                guard attachProc.terminationStatus == 0, fm.fileExists(atPath: mountedAppPath) else {
                    if attachProc.terminationStatus == 0 {
                        let detachProc = Process()
                        detachProc.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
                        detachProc.arguments = ["detach", mountDir, "-force"]
                        try? detachProc.run()
                        detachProc.waitUntilExit()
                    }
                    try? fm.removeItem(atPath: mountDir)
                    try? fm.removeItem(at: dmgURL)
                    let msg = tr("挂载更新镜像失败", "掛載更新映像失敗", "Failed to mount update DMG")
                    selfUpdateState = .failed(msg)
                    appendLog("[SelfUpdate] ✗ \(msg)\n")
                    return
                }

                let currentBundleURL = Bundle.main.bundleURL
                let targetAppPath: String = {
                    if currentBundleURL.pathExtension == "app" && !currentBundleURL.path.hasPrefix("/Volumes/") {
                        return currentBundleURL.path
                    }
                    return "/Applications/BrewGUI.app"
                }()

                let currentPID = ProcessInfo.processInfo.processIdentifier
                let updaterScriptPath = updatesDir.appendingPathComponent("apply_update_\(token).sh").path
                let scriptContent = """
                #!/bin/zsh
                TARGET_PID="$1"
                TARGET_APP="$2"
                MOUNTED_APP="$3"
                MOUNT_DIR="$4"
                DMG_PATH="$5"
                for i in {1..20}; do
                    if ! kill -0 "$TARGET_PID" 2>/dev/null; then
                        break
                    fi
                    sleep 0.2
                done
                rm -rf -- "$TARGET_APP"
                cp -R -- "$MOUNTED_APP" "$TARGET_APP"
                /usr/bin/xattr -cr "$TARGET_APP" 2>/dev/null || true
                /usr/bin/hdiutil detach "$MOUNT_DIR" -force >/dev/null 2>&1 || true
                rm -rf -- "$MOUNT_DIR" "$DMG_PATH" "$0" 2>/dev/null || true
                /usr/bin/open "$TARGET_APP"
                """
                try scriptContent.write(toFile: updaterScriptPath, atomically: true, encoding: .utf8)
                try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: updaterScriptPath)

                appendLog("[SelfUpdate] \(tr("正在应用更新并重启 BrewGUI…", "正在套用更新並重啟 BrewGUI…", "Applying update and restarting BrewGUI…"))\n")

                let launcher = Process()
                launcher.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
                launcher.arguments = ["/bin/zsh", updaterScriptPath, "\(currentPID)", targetAppPath, mountedAppPath, mountDir, dmgURL.path]
                launcher.standardOutput = FileHandle.nullDevice
                launcher.standardError = FileHandle.nullDevice
                try launcher.run()

                try? await Task.sleep(nanoseconds: 250_000_000)
                NSApplication.shared.terminate(nil)
            } catch {
                selfUpdateState = .failed(error.localizedDescription)
                appendLog("[SelfUpdate] ✗ Error: \(error.localizedDescription)\n")
            }
        }
    }

    // MARK: - Export Installed Packages as Commands

    /// Generates install commands for top-level installed packages (leaves + casks)
    public func exportInstalledCommands(twoLines: Bool) -> String {
        let formulae = installedPackages
            .filter { $0.type == .formula && $0.isTopLevel }
            .map { pkg -> String in
                if let tap = pkg.tap, !tap.isEmpty { return "\(tap)/\(pkg.name)" }
                return pkg.name
            }
            .sorted()
        let casks = installedPackages
            .filter { $0.type == .cask && !$0.isAppBundleMissingOnDisk }
            .map { pkg -> String in
                if let tap = pkg.tap, !tap.isEmpty { return "\(tap)/\(pkg.name)" }
                return pkg.name
            }
            .sorted()

        if twoLines {
            var lines: [String] = []
            if !formulae.isEmpty {
                lines.append("brew install " + formulae.joined(separator: " "))
            }
            if !casks.isEmpty {
                lines.append("brew install --cask " + casks.joined(separator: " "))
            }
            return lines.joined(separator: "\n")
        } else {
            let all = formulae + casks
            guard !all.isEmpty else { return "" }
            return "brew install " + all.joined(separator: " ")
        }
    }

    /// Generates standard Homebrew Bundle `Brewfile` text (`tap`, `brew`, `cask`) for top-level installed packages
    public func exportInstalledBrewfile() -> String {
        var tapSet = Set<String>()
        for repo in tappedRepositories {
            let lower = repo.lowercased()
            if lower != "homebrew/core" && lower != "homebrew/cask" {
                tapSet.insert(repo)
            }
        }
        for pkg in installedPackages {
            if let tap = pkg.tap, !tap.isEmpty {
                let lower = tap.lowercased()
                if lower != "homebrew/core" && lower != "homebrew/cask" {
                    tapSet.insert(tap)
                }
            }
        }
        let taps = tapSet.sorted()

        let formulae = installedPackages
            .filter { $0.type == .formula && $0.isTopLevel }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let casks = installedPackages
            .filter { $0.type == .cask && !$0.isAppBundleMissingOnDisk }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        var lines: [String] = [
            "# Brewfile generated by BrewGUI v\(AppConstants.versionString)"
        ]
        if !taps.isEmpty {
            for t in taps {
                lines.append("tap \"\(t)\"")
            }
            lines.append("")
        }
        if !formulae.isEmpty {
            lines.append("# Formulae")
            for f in formulae {
                let fullName = (f.tap != nil && !f.tap!.isEmpty) ? "\(f.tap!)/\(f.name)" : f.name
                lines.append("brew \"\(fullName)\"")
            }
            lines.append("")
        }
        if !casks.isEmpty {
            lines.append("# Casks")
            for c in casks {
                let fullToken = (c.tap != nil && !c.tap!.isEmpty) ? "\(c.tap!)/\(c.name)" : c.name
                lines.append("cask \"\(fullToken)\"")
            }
        }

        // v3.2: Append non-invasive commented migration supplement for unmanaged /Applications apps
        let supplement = scanUnmanagedApplicationsForMigrationSupplement()
        if !supplement.casks.isEmpty || !supplement.appStoreApps.isEmpty || !supplement.standaloneApps.isEmpty {
            lines.append("")
            lines.append("# ==========================================")
            lines.append("# " + tr(
                "换机防漏补充清单（以下均为注释，不影响 brew bundle 标准执行；BrewGUI 导入时可按需勾选补装）",
                "換機防漏補充清單（以下均為註解，不影響 brew bundle 標準執行；BrewGUI 匯入時可按需勾選補裝）",
                "Migration Supplement (commented out so standard `brew bundle` stays unaffected; BrewGUI lets you opt-in on import)"
            ))
            lines.append("# ==========================================")

            if !supplement.casks.isEmpty {
                lines.append("# " + tr(
                    "[未纳管但可通过 Homebrew 补装]",
                    "[未納管但可透過 Homebrew 補裝]",
                    "[Unmanaged apps available via Homebrew Cask]"
                ))
                for item in supplement.casks {
                    let fullToken = (item.tap != nil && !item.tap!.isEmpty) ? "\(item.tap!)/\(item.token)" : item.token
                    lines.append("# cask \"\(fullToken)\" # \(item.note)")
                }
            }

            if !supplement.appStoreApps.isEmpty {
                if !supplement.casks.isEmpty { lines.append("") }
                lines.append("# " + tr(
                    "[Mac App Store 商店应用（换机后请于 App Store「已购项目」恢复）]",
                    "[Mac App Store 商店應用（換機後請於 App Store「已購項目」恢復）]",
                    "[Mac App Store apps (restore from App Store Purchased on new Mac)]"
                ))
                for appName in supplement.appStoreApps {
                    lines.append("# [App Store] \(appName)")
                }
            }

            if !supplement.standaloneApps.isEmpty {
                if !supplement.casks.isEmpty || !supplement.appStoreApps.isEmpty { lines.append("") }
                lines.append("# " + tr(
                    "[独立第三方软件备忘（Homebrew 未收录，换机时请手动下载）]",
                    "[獨立第三方軟體備忘（Homebrew 未收錄，換機時請手動下載）]",
                    "[Standalone apps not indexed in Homebrew (reinstall manually)]"
                ))
                for appName in supplement.standaloneApps {
                    lines.append("# [独立软件] \(appName)")
                }
            }
        }

        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    private struct MigrationSupplementResult {
        struct SuggestedCask {
            let token: String
            let tap: String?
            let note: String
        }
        let casks: [SuggestedCask]
        let appStoreApps: [String]
        let standaloneApps: [String]
    }

    private static func normalizeAppMatchKey(_ raw: String) -> String {
        var base = raw
        if base.lowercased().hasSuffix(".app") {
            base = String(base.dropLast(4))
        }
        return base.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    /// Scans `/Applications` and `~/Applications` for apps not currently managed by Homebrew,
    /// categorizing them into: Homebrew-installable unmanaged apps (.pkg or unadopted), Mac App Store apps, and standalone apps.
    private func scanUnmanagedApplicationsForMigrationSupplement() -> MigrationSupplementResult {
        let fm = FileManager.default
        let appDirs = ["/Applications", fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        let installedCaskTokens = Set(installedPackages.filter { $0.type == .cask }.map { $0.name.lowercased() })

        // Pre-build lookup tables from catalog Casks (preferring non-variant tokens over @beta/@nightly)
        var caskByExactAppBundle: [String: CatalogEntry] = [:]
        var caskByNormalizedKey: [String: CatalogEntry] = [:]

        func preferEntry(_ candidate: CatalogEntry, over existing: CatalogEntry?) -> Bool {
            guard let existing else { return true }
            let candIsVariant = candidate.name.contains("@")
            let existIsVariant = existing.name.contains("@")
            if existIsVariant && !candIsVariant { return true }
            if !existIsVariant && candIsVariant { return false }
            let candIsThirdParty = candidate.tap != nil
            let existIsThirdParty = existing.tap != nil
            if existIsThirdParty && !candIsThirdParty { return true }
            return false
        }

        for entry in catalogEntries where entry.type == .cask && !entry.isDisabled {
            for bundle in entry.appBundles {
                let key = bundle.lowercased()
                if preferEntry(entry, over: caskByExactAppBundle[key]) {
                    caskByExactAppBundle[key] = entry
                }
            }
            let nameKey = Self.normalizeAppMatchKey(entry.name)
            if nameKey.count >= 3 && preferEntry(entry, over: caskByNormalizedKey[nameKey]) {
                caskByNormalizedKey[nameKey] = entry
            }
            let displayKey = Self.normalizeAppMatchKey(entry.displayName)
            if displayKey.count >= 3 && preferEntry(entry, over: caskByNormalizedKey[displayKey]) {
                caskByNormalizedKey[displayKey] = entry
            }
        }

        var seenAppNames = Set<String>()
        var suggestedCaskTokensSeen = Set<String>()
        var suggestedCasks: [MigrationSupplementResult.SuggestedCask] = []
        var appStoreApps: [String] = []
        var standaloneApps: [String] = []

        for dir in appDirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
                guard item.hasSuffix(".app"), !item.hasPrefix(".") else { continue }
                let lowerItem = item.lowercased()
                guard !seenAppNames.contains(lowerItem) else { continue }
                seenAppNames.insert(lowerItem)

                // Already managed by Homebrew
                if managedCaskAppBundles.contains(item) { continue }

                let appPath = (dir as NSString).appendingPathComponent(item)
                let isIOSWrapped = fm.fileExists(atPath: (appPath as NSString).appendingPathComponent("WrappedBundle"))
                let masReceipt = (appPath as NSString).appendingPathComponent("Contents/_MASReceipt/receipt")
                let iosReceipt = (appPath as NSString).appendingPathComponent("WrappedBundle/_MASReceipt/receipt")
                let isAppStore = isIOSWrapped || fm.fileExists(atPath: masReceipt) || fm.fileExists(atPath: iosReceipt)

                if isAppStore {
                    appStoreApps.append(item)
                    continue
                }

                // Skip built-in Apple system apps without App Store receipts (e.g. Safari.app)
                let plistPath = (appPath as NSString).appendingPathComponent("Contents/Info.plist")
                if let plistData = fm.contents(atPath: plistPath),
                   let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
                   let bundleId = plist["CFBundleIdentifier"] as? String,
                   bundleId.hasPrefix("com.apple.") {
                    continue
                }

                // 1. Exact .app bundle match (unadopted / ignored-adopt standard Cask)
                if let entry = caskByExactAppBundle[lowerItem] {
                    if installedCaskTokens.contains(entry.nameLower) { continue }
                    if !suggestedCaskTokensSeen.contains(entry.nameLower) {
                        suggestedCaskTokensSeen.insert(entry.nameLower)
                        let note = tr(
                            "本机已装 \(item) (未接管)",
                            "本機已裝 \(item) (未接管)",
                            "Installed locally: \(item) (unadopted)"
                        )
                        suggestedCasks.append(.init(token: entry.name, tap: entry.tap, note: note))
                    }
                    continue
                }

                // 2. Normalized name match (typically .pkg-installed Casks such as Adguard.app -> adguard)
                let normKey = Self.normalizeAppMatchKey(item)
                if normKey.count >= 3, let entry = caskByNormalizedKey[normKey] {
                    if installedCaskTokens.contains(entry.nameLower) { continue }
                    if !suggestedCaskTokensSeen.contains(entry.nameLower) {
                        suggestedCaskTokensSeen.insert(entry.nameLower)
                        let note = tr(
                            "本机已装 \(item) (.pkg / 未纳管)",
                            "本機已裝 \(item) (.pkg / 未納管)",
                            "Installed locally: \(item) (.pkg / unmanaged)"
                        )
                        suggestedCasks.append(.init(token: entry.name, tap: entry.tap, note: note))
                    }
                    continue
                }

                // 3. Standalone app not indexed in Homebrew
                standaloneApps.append(item)
            }
        }

        return MigrationSupplementResult(
            casks: suggestedCasks.sorted { $0.token.localizedStandardCompare($1.token) == .orderedAscending },
            appStoreApps: appStoreApps.sorted { $0.localizedStandardCompare($1) == .orderedAscending },
            standaloneApps: standaloneApps.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        )
    }

    public func saveBrewfileWithPanel() {
        let content = exportInstalledBrewfile()

        let panel = NSSavePanel()
        panel.title = tr("保存 Brewfile", "儲存 Brewfile", "Save Brewfile")
        panel.nameFieldStringValue = "Brewfile"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            try? content.write(to: url, atomically: true, encoding: .utf8)
            if batchInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                batchInputText = content
                parseBatchInput()
            }
            batchExportCopiedMessage = tr("已保存 Brewfile 至 \(url.lastPathComponent)", "已儲存 Brewfile 至 \(url.lastPathComponent)", "Saved Brewfile to \(url.lastPathComponent)")
        }
    }

    public func importBrewfileWithPanel() {
        let panel = NSOpenPanel()
        panel.title = tr("导入 Brewfile 或包清单", "匯入 Brewfile 或套件清單", "Import Brewfile or Package List")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url,
           let content = try? String(contentsOf: url, encoding: .utf8) {
            batchInputText = content
            batchExportCopiedMessage = tr("已导入 \(url.lastPathComponent)", "已匯入 \(url.lastPathComponent)", "Imported \(url.lastPathComponent)")
            parseBatchInput()
        }
    }

    // MARK: - Ignored Adopt Persistence

    private var ignoredAdoptFileURL: URL? {
        try? BrewCommandRunner.appSupportDirectory().appendingPathComponent("ignored_adopt.json")
    }

    private var ignoredLeftoversFileURL: URL? {
        try? BrewCommandRunner.appSupportDirectory().appendingPathComponent("ignored_leftovers.json")
    }

    private func loadIgnoredLeftoverPaths() {
        guard let url = ignoredLeftoversFileURL,
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([String].self, from: data) else {
            return
        }
        self.ignoredLeftoverPaths = Set(list)
    }

    private func saveIgnoredLeftoverPaths() {
        guard let url = ignoredLeftoversFileURL else { return }
        if let data = try? JSONEncoder().encode(Array(ignoredLeftoverPaths).sorted()) {
            try? data.write(to: url, options: .atomic)
        }
    }

    public func ignoreLeftover(_ item: AppLeftoverItem) {
        ignoredLeftoverPaths.insert(item.displayPath)
        saveIgnoredLeftoverPaths()
        appLeftovers.removeAll { $0.displayPath == item.displayPath }
    }

    public func unignoreLeftover(path: String) {
        ignoredLeftoverPaths.remove(path)
        saveIgnoredLeftoverPaths()
        if hasScannedLeftovers {
            Task { await scanAppLeftovers() }
        }
    }

    public func clearIgnoredLeftovers() {
        ignoredLeftoverPaths.removeAll()
        saveIgnoredLeftoverPaths()
        if hasScannedLeftovers {
            Task { await scanAppLeftovers() }
        }
    }

    private func loadIgnoredAdoptTokens() {
        guard let url = ignoredAdoptFileURL,
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([String].self, from: data) else {
            return
        }
        ignoredAdoptTokens = Set(list)
    }

    private func saveIgnoredAdoptTokens() {
        guard let url = ignoredAdoptFileURL,
              let data = try? JSONEncoder().encode(Array(ignoredAdoptTokens).sorted()) else {
            return
        }
        try? data.write(to: url, options: .atomic)
    }

    public func toggleIgnoreAdoptCandidate(caskToken: String) {
        if ignoredAdoptTokens.contains(caskToken) {
            ignoredAdoptTokens.remove(caskToken)
        } else {
            ignoredAdoptTokens.insert(caskToken)
        }
        saveIgnoredAdoptTokens()
        recomputeAdoptCandidates()
    }

    public func ignoreAllSuggestedAdoptCandidates() {
        let tokensToIgnore = suggestedIgnoreAdoptCandidates.map(\.caskToken)
        guard !tokensToIgnore.isEmpty else { return }
        for tok in tokensToIgnore {
            ignoredAdoptTokens.insert(tok)
        }
        saveIgnoredAdoptTokens()
        recomputeAdoptCandidates()
    }

    // MARK: - Brew Detection & Initial Load

    public func recheckBrewInstallation() {
        let detected = BrewCommandRunner.detectBrewExecutablePath()
        isBrewInstalled = (detected != nil)
        let stamp = Self.dateTimeFormatter.string(from: Date())
        BrewCommandRunner.appendToDiskLog("[\(stamp)] [CheckBrew] isBrewInstalled=\(isBrewInstalled), path=\(detected ?? "nil")\n")
        if isBrewInstalled {
            Task {
                await initialLoad()
            }
        }
    }

    public func initialLoad() async {
        let detected = BrewCommandRunner.detectBrewExecutablePath()
        isBrewInstalled = (detected != nil)
        guard isBrewInstalled else {
            return
        }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.refreshInstalled() }
            group.addTask { await self.refreshCatalog(forceRebuild: false) }
            group.addTask { await self.scanOrphanFormulae() }
            group.addTask { await self.refreshServices() }
            group.addTask { await self.refreshTaps() }
        }
        scanCachedDownloads()
        recomputeAdoptCandidates()
        probeOutdatedPackageSizes()
        if !batchInputText.isEmpty {
            parseBatchInput()
        }
    }

    // MARK: - Refresh Installed & Leaves

    public func refreshInstalled() async {
        isLoadingInstalled = true
        errorMessage = nil
        defer { isLoadingInstalled = false }

        do {
            async let infoResult = BrewCommandRunner.shared.runCapture(arguments: ["info", "--json=v2", "--installed"])
            async let leavesResult = BrewCommandRunner.shared.runCapture(arguments: ["leaves"])

            let (infoOut, infoErr, infoExit) = try await infoResult
            let (leavesOut, _, _) = try await leavesResult

            guard infoExit == 0 else {
                errorMessage = "获取已安装列表失败: \(infoErr)"
                return
            }

            let leavesText = String(data: leavesOut, encoding: .utf8) ?? ""
            let leavesSet = Set(
                leavesText
                    .split(whereSeparator: \.isNewline)
                    .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            )

            let decoded = try JSONDecoder().decode(BrewInstalledResponse.self, from: infoOut)
            var packages: [BrewPackage] = []
            packages.reserveCapacity(decoded.formulae.count + decoded.casks.count)

            for f in decoded.formulae {
                let installedEntry = f.installed.last
                let installedVer = installedEntry?.version ?? ""
                var latestVer = f.versions.stable ?? installedVer
                if let rev = f.revision, rev > 0, !latestVer.hasSuffix("_\(rev)") {
                    latestVer = "\(latestVer)_\(rev)"
                }
                let isLeaf = leavesSet.contains(f.name) || (f.full_name != nil && leavesSet.contains(f.full_name!)) || (installedEntry?.installed_on_request == true && leavesSet.isEmpty)
                let formulaTap = (f.tap != nil && f.tap != "homebrew/core") ? f.tap : nil

                packages.append(
                    BrewPackage(
                        name: f.name,
                        displayName: f.name,
                        type: .formula,
                        desc: f.desc ?? "",
                        homepage: f.homepage ?? "",
                        installedVersion: installedVer,
                        actualBundleVersion: nil,
                        latestVersion: latestVer,
                        isOutdated: f.outdated ?? false,
                        isPinned: f.pinned ?? false,
                        isTopLevel: isLeaf,
                        appBundles: [],
                        tap: formulaTap
                    )
                )
            }

            for c in decoded.casks {
                let displayName = c.name?.first ?? c.token
                let installedVer = c.installed ?? ""
                let latestVer = c.version ?? installedVer
                var appBundles: [String] = []

                if let artifacts = c.artifacts {
                    for dict in artifacts {
                        if let appAny = dict["app"]?.value as? [Any] {
                            for item in appAny {
                                if let s = item as? String {
                                    let bundle = (s as NSString).lastPathComponent
                                    if bundle.hasSuffix(".app") {
                                        appBundles.append(bundle)
                                    }
                                }
                            }
                        }
                    }
                }

                // Read actual on-disk Info.plist version from /Applications/<App>.app to detect `--adopt` version mismatch, missing app bundle, or Gatekeeper quarantine
                var actualBundleVer: String? = nil
                var anyBundleFoundOnDisk = false
                var firstResolvedPath: String? = nil
                var anyHasQuarantine = false
                for bundle in appBundles {
                    let sysPath = "/Applications/\(bundle)"
                    let userPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/\(bundle)").path
                    let resolvedPath: String? = FileManager.default.fileExists(atPath: sysPath)
                        ? sysPath
                        : (FileManager.default.fileExists(atPath: userPath) ? userPath : nil)
                    if let appPath = resolvedPath {
                        anyBundleFoundOnDisk = true
                        if firstResolvedPath == nil {
                            firstResolvedPath = appPath
                        }
                        if !anyHasQuarantine && Self.hasQuarantineAttribute(atPath: appPath) {
                            anyHasQuarantine = true
                        }
                        if actualBundleVer == nil {
                            let plistPath = (appPath as NSString).appendingPathComponent("Contents/Info.plist")
                            if let dict = NSDictionary(contentsOfFile: plistPath) {
                                actualBundleVer = (dict["CFBundleShortVersionString"] as? String) ?? (dict["CFBundleVersion"] as? String)
                            }
                        }
                    }
                }
                let isMissingOnDisk = !appBundles.isEmpty && !anyBundleFoundOnDisk
                let caskTap = (c.tap != nil && c.tap != "homebrew/cask") ? c.tap : nil

                packages.append(
                    BrewPackage(
                        name: c.token,
                        displayName: displayName,
                        type: .cask,
                        desc: c.desc ?? "",
                        homepage: c.homepage ?? "",
                        installedVersion: installedVer,
                        actualBundleVersion: actualBundleVer,
                        latestVersion: latestVer,
                        isOutdated: c.outdated ?? false,
                        isPinned: false,
                        isTopLevel: true,
                        appBundles: appBundles,
                        downloadURL: c.url,
                        tap: caskTap,
                        autoUpdates: c.auto_updates ?? false,
                        isAppBundleMissingOnDisk: isMissingOnDisk,
                        resolvedAppPath: firstResolvedPath,
                        hasQuarantine: anyHasQuarantine
                    )
                )
            }

            packages.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            self.installedPackages = packages
            self.lastRefreshedAt = Date()
            self.scanLocalApplications()
            self.scanCachedDownloads()
            self.recomputeAdoptCandidates()
            self.probeOutdatedPackageSizes()
            if !batchInputText.isEmpty {
                parseBatchInput()
            }
        } catch {
            errorMessage = "解析 Homebrew 状态失败: \(error.localizedDescription)"
        }
    }

    // MARK: - Refresh Catalog & Scan /Applications

    public func refreshCatalog(forceRebuild: Bool) async {
        isLoadingCatalog = true
        defer { isLoadingCatalog = false }

        do {
            var entries = try await BrewCatalogService.shared.loadCatalog(forceRebuild: forceRebuild)
            if entries.isEmpty {
                // On a freshly installed Homebrew setup, trigger a lightweight API fetch so ~/Library/Caches/Homebrew/api is populated
                _ = try? await BrewCommandRunner.shared.runCapture(arguments: ["search", "brew"], allowAutoUpdate: true)
                entries = try await BrewCatalogService.shared.loadCatalog(forceRebuild: true)
            }
            self.catalogEntries = entries
            self.scanLocalApplications()
            self.recomputeAdoptCandidates()
            self.probeOutdatedPackageSizes()
            if !batchInputText.isEmpty {
                parseBatchInput()
            }
        } catch {
            appendLog("[警告] 加载本地全量索引失败: \(error.localizedDescription)\n")
        }
    }

    public func scanLocalApplications() {
        let fm = FileManager.default
        let appDirs = ["/Applications", fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        var found: Set<String> = []

        for dir in appDirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".app") {
                found.insert(item)
            }
        }
        self.localApplicationsSet = found
    }

    public func recomputeAdoptCandidates() {
        let fm = FileManager.default
        let installedCaskTokens = Set(installedPackages.filter { $0.type == .cask }.map { $0.name })
        let managedAppBundles = managedCaskAppBundles

        var candidatesByApp: [String: CatalogEntry] = [:]

        for entry in catalogEntries where entry.type == .cask && !entry.isDisabled {
            guard !installedCaskTokens.contains(entry.name) else { continue }
            for appBundle in entry.appBundles {
                guard localApplicationsSet.contains(appBundle),
                      !managedAppBundles.contains(appBundle) else { continue }

                if let existing = candidatesByApp[appBundle] {
                    let existingIsVariant = existing.name.contains("@")
                    let currentIsVariant = entry.name.contains("@")
                    if existingIsVariant && !currentIsVariant {
                        candidatesByApp[appBundle] = entry
                    }
                } else {
                    candidatesByApp[appBundle] = entry
                }
            }
        }

        var list: [AdoptCandidate] = []
        for (appBundle, entry) in candidatesByApp {
            let appPath = fm.fileExists(atPath: "/Applications/\(appBundle)")
                ? "/Applications/\(appBundle)"
                : (fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/\(appBundle)").path)

            // Detect iOS-on-Mac wrapped bundle or standard macOS bundle
            let wrappedPlistPath = (appPath as NSString).appendingPathComponent("WrappedBundle/Info.plist")
            let standardPlistPath = (appPath as NSString).appendingPathComponent("Contents/Info.plist")
            let isIOSWrapped = fm.fileExists(atPath: (appPath as NSString).appendingPathComponent("WrappedBundle"))
            let plistPath = fm.fileExists(atPath: standardPlistPath) ? standardPlistPath : wrappedPlistPath

            var localVer: String? = nil
            if let dict = NSDictionary(contentsOfFile: plistPath) {
                localVer = (dict["CFBundleShortVersionString"] as? String) ?? (dict["CFBundleVersion"] as? String)
            }

            let masReceiptPath = (appPath as NSString).appendingPathComponent("Contents/_MASReceipt/receipt")
            let iOSReceiptPath = (appPath as NSString).appendingPathComponent("WrappedBundle/_MASReceipt/receipt")
            let hasMASReceipt = fm.fileExists(atPath: masReceiptPath) || fm.fileExists(atPath: iOSReceiptPath)

            list.append(
                AdoptCandidate(
                    appName: appBundle,
                    appPath: appPath,
                    localVersion: localVer,
                    isAppStoreReceiptPresent: hasMASReceipt,
                    isIOSWrappedApp: isIOSWrapped,
                    caskToken: entry.name,
                    caskDisplayName: entry.displayName,
                    caskVersion: entry.version,
                    desc: entry.desc,
                    homepage: entry.homepage,
                    isIgnored: ignoredAdoptTokens.contains(entry.name)
                )
            )
        }

        list.sort { $0.appName.localizedStandardCompare($1.appName) == .orderedAscending }
        self.adoptCandidates = list
    }

    private func rebuildInstalledLookupCaches() {
        var map: [String: BrewPackage] = [:]
        map.reserveCapacity(installedPackages.count)
        var bundles: Set<String> = []
        for pkg in installedPackages {
            map[pkg.id] = pkg
            if pkg.type == .cask {
                for b in pkg.appBundles {
                    bundles.insert(b)
                }
            }
        }
        self.installedPackageMap = map
        self.managedCaskAppBundles = bundles
    }

    private func rebuildAdoptLookupCache() {
        var map: [String: AdoptCandidate] = [:]
        map.reserveCapacity(adoptCandidates.count)
        for cand in adoptCandidates {
            map[cand.caskToken] = cand
        }
        self.adoptCandidateByToken = map
    }

    public func rebuildFeaturedShowcaseEntries() {
        let curatedList = catalogEntries.filter { !$0.isDisabled && ChineseSearchIndex.curated[$0.nameLower] != nil }
        let essentialOrder = [
            "raycast", "iina", "keka", "pixpin", "bob", "appcleaner",
            "obsidian", "stats", "rectangle", "localsend", "alt-tab", "maccy"
        ]
        let devAndAIOrder = [
            "orbstack", "iterm2", "visual-studio-code", "ollama-app", "cherry-studio", "chatgpt",
            "uv", "ripgrep", "lazygit", "ffmpeg", "yt-dlp", "gh"
        ]
        var byLower: [String: CatalogEntry] = [:]
        for item in curatedList {
            if byLower[item.nameLower] == nil || item.type == .cask {
                byLower[item.nameLower] = item
            }
        }
        var essentials = essentialOrder.compactMap { byLower[$0] }
        if essentials.count < 8 {
            let existing = Set(essentials.map(\.id))
            essentials.append(contentsOf: curatedList.filter { !existing.contains($0.id) }.prefix(8 - essentials.count))
        }
        var devs = devAndAIOrder.compactMap { byLower[$0] }
        if devs.count < 8 {
            let existing = Set((essentials + devs).map(\.id))
            devs.append(contentsOf: curatedList.filter { !existing.contains($0.id) }.prefix(8 - devs.count))
        }
        self.featuredEssentialEntries = essentials
        self.featuredDeveloperEntries = devs
    }

    public func scheduleBatchInputParse() {
        batchParseDebounceTask?.cancel()
        batchParseDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.parseBatchInput()
        }
    }

    public func recomputeSearchResults() {
        guard catalogTypeFilter != .adoptable else {
            return
        }
        let trimmed = catalogSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let activeCategory = selectedSearchCategory
        let typeFilter = catalogTypeFilter

        let pool = catalogEntries.filter { entry in
            switch typeFilter {
            case .all: break
            case .formulae: if entry.type != .formula { return false }
            case .casks: if entry.type != .cask { return false }
            case .adoptable: return false
            }
            if activeCategory != .all {
                return ChineseSearchIndex.matchesCategory(entry, category: activeCategory)
            }
            return true
        }

        guard !trimmed.isEmpty else {
            let curatedList = pool.filter { !$0.isDisabled && ChineseSearchIndex.curated[$0.nameLower] != nil }
            let others = pool.filter { !$0.isDisabled && ChineseSearchIndex.curated[$0.nameLower] == nil }
            self.filteredCatalogEntries = Array((curatedList + others).prefix(180))
            if activeCategory == .all && featuredEssentialEntries.isEmpty {
                rebuildFeaturedShowcaseEntries()
            }
            return
        }

        // Pre-filter English functional rules matching `trimmed` once outside the 16,500+ entry loop
        let activeRules = ChineseSearchIndex.matchingEnglishRules(for: trimmed)

        var rank0: [CatalogEntry] = []
        var rank1: [CatalogEntry] = []
        var rank2: [CatalogEntry] = []
        var rank3: [CatalogEntry] = []
        var rank4: [CatalogEntry] = []
        var disabledMatches: [CatalogEntry] = []

        for entry in pool {
            guard let r = ChineseSearchIndex.matchRank(for: entry, queryLower: trimmed, activeRules: activeRules) else { continue }
            if entry.isDisabled && r > 0 {
                disabledMatches.append(entry)
                continue
            }
            switch r {
            case 0: rank0.append(entry)
            case 1: rank1.append(entry)
            case 2: rank2.append(entry)
            case 3: rank3.append(entry)
            default: rank4.append(entry)
            }
        }

        let merged = rank0 + rank1 + rank2 + rank3 + rank4 + disabledMatches
        self.filteredCatalogEntries = Array(merged.prefix(200))
    }

    public func recomputeAdoptFilterResults() {
        let base = showIgnoredAdoptCandidates ? adoptCandidates : activeAdoptCandidates
        let trimmed = catalogSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else {
            self.filteredAdoptCandidatesList = base
            return
        }
        self.filteredAdoptCandidatesList = base.filter { item in
            let zhMeta = ChineseSearchIndex.meta(for: item.caskToken)
            return item.appName.lowercased().contains(trimmed)
                || item.caskToken.lowercased().contains(trimmed)
                || item.caskDisplayName.lowercased().contains(trimmed)
                || item.desc.lowercased().contains(trimmed)
                || (zhMeta?.zhNameLower.contains(trimmed) ?? false)
                || (zhMeta?.keywordsLower.contains(trimmed) ?? false)
        }
    }

    public func installedPackage(for entry: CatalogEntry) -> BrewPackage? {
        installedPackageMap[entry.id]
    }

    public func adoptCandidate(for caskToken: String) -> AdoptCandidate? {
        adoptCandidateByToken[caskToken]
    }

    public func adoptableAppName(for entry: CatalogEntry) -> String? {
        guard entry.type == .cask,
              !entry.isDisabled,
              installedPackageMap[entry.id] == nil,
              !ignoredAdoptTokens.contains(entry.name) else { return nil }
        for bundle in entry.appBundles {
            if localApplicationsSet.contains(bundle) && !managedCaskAppBundles.contains(bundle) {
                return bundle
            }
        }
        return nil
    }

    // MARK: - Batch Install Parsing & Execution

    public func parseBatchInput() {
        // Supports both standard `Brewfile` syntax (`tap "user/repo"`, `brew "pkg"`, `cask "pkg"`)
        // and CLI / free-form package lists (`brew install ...`, spaces, commas, newlines).
        let stopWords: Set<String> = ["brew", "install", "reinstall", "--cask", "--casks", "--formula", "--formulae", "--adopt", "--force", "-f", "$"]
        struct ExtractedTokenEntry {
            let token: String
            let isOptionalSupplement: Bool
            let supplementNote: String?
        }
        var extractedTokens: [ExtractedTokenEntry] = []
        var referencedTaps: [String] = []
        var parsedMemoApps: [BatchMemoApp] = []
        var seenMemoKeys = Set<String>()

        for rawLine in batchInputText.split(whereSeparator: \.isNewline) {
            let trimmedRaw = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)

            // v3.2: Parse commented migration supplement lines (`# cask "..." # note`, `# [App Store] ...`, `# [独立软件] ...`)
            if trimmedRaw.hasPrefix("#") {
                let afterHash = String(trimmedRaw.dropFirst()).trimmingCharacters(in: .whitespaces)
                if afterHash.hasPrefix("[App Store]") {
                    let appName = String(afterHash.dropFirst("[App Store]".count)).trimmingCharacters(in: .whitespaces)
                    let key = "mas:\(appName.lowercased())"
                    if !appName.isEmpty && !seenMemoKeys.contains(key) {
                        seenMemoKeys.insert(key)
                        parsedMemoApps.append(BatchMemoApp(id: key, appName: appName, category: .appStore))
                    }
                    continue
                }
                for standalonePrefix in ["[独立软件]", "[獨立軟體]", "[Standalone]"] {
                    if afterHash.hasPrefix(standalonePrefix) {
                        let appName = String(afterHash.dropFirst(standalonePrefix.count)).trimmingCharacters(in: .whitespaces)
                        let key = "standalone:\(appName.lowercased())"
                        if !appName.isEmpty && !seenMemoKeys.contains(key) {
                            seenMemoKeys.insert(key)
                            parsedMemoApps.append(BatchMemoApp(id: key, appName: appName, category: .standalone))
                        }
                        break
                    }
                }
                let commentParts = afterHash.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
                let directivePart = String(commentParts.first ?? "").trimmingCharacters(in: .whitespaces)
                let notePart: String? = commentParts.count > 1
                    ? String(commentParts[1]).trimmingCharacters(in: .whitespaces)
                    : nil
                if let caskPkg = Self.firstBrewfileDirectiveArg(directive: "cask", in: directivePart) {
                    extractedTokens.append(ExtractedTokenEntry(token: "cask:\(caskPkg)", isOptionalSupplement: true, supplementNote: notePart))
                    let parts = caskPkg.split(separator: "/")
                    if parts.count == 3 {
                        let tapPart = "\(parts[0])/\(parts[1])"
                        if !referencedTaps.contains(where: { $0.caseInsensitiveCompare(tapPart) == .orderedSame }) {
                            referencedTaps.append(tapPart)
                        }
                    }
                } else if let brewPkg = Self.firstBrewfileDirectiveArg(directive: "brew", in: directivePart) {
                    extractedTokens.append(ExtractedTokenEntry(token: "formula:\(brewPkg)", isOptionalSupplement: true, supplementNote: notePart))
                    let parts = brewPkg.split(separator: "/")
                    if parts.count == 3 {
                        let tapPart = "\(parts[0])/\(parts[1])"
                        if !referencedTaps.contains(where: { $0.caseInsensitiveCompare(tapPart) == .orderedSame }) {
                            referencedTaps.append(tapPart)
                        }
                    }
                }
                continue
            }

            let lineWithoutComment = String(rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !lineWithoutComment.isEmpty else { continue }

            // 1. Check standard Brewfile directives: `tap "..."`, `brew "..."`, `cask "..."`, `mas "..."`, `vscode "..."`
            if let tapRepo = Self.firstBrewfileDirectiveArg(directive: "tap", in: lineWithoutComment) {
                let sanitized = Self.sanitizeTapRepoInput(tapRepo)
                if !sanitized.isEmpty && !referencedTaps.contains(where: { $0.caseInsensitiveCompare(sanitized) == .orderedSame }) {
                    referencedTaps.append(sanitized)
                }
                continue
            }
            if Self.firstBrewfileDirectiveArg(directive: "mas", in: lineWithoutComment) != nil
                || Self.firstBrewfileDirectiveArg(directive: "vscode", in: lineWithoutComment) != nil
                || Self.firstBrewfileDirectiveArg(directive: "whalebrew", in: lineWithoutComment) != nil
                || Self.firstBrewfileDirectiveArg(directive: "go", in: lineWithoutComment) != nil
                || Self.firstBrewfileDirectiveArg(directive: "cargo", in: lineWithoutComment) != nil {
                continue
            }
            if let brewPkg = Self.firstBrewfileDirectiveArg(directive: "brew", in: lineWithoutComment) {
                extractedTokens.append(ExtractedTokenEntry(token: "formula:\(brewPkg)", isOptionalSupplement: false, supplementNote: nil))
                let parts = brewPkg.split(separator: "/")
                if parts.count == 3 {
                    let tapPart = "\(parts[0])/\(parts[1])"
                    if !referencedTaps.contains(where: { $0.caseInsensitiveCompare(tapPart) == .orderedSame }) {
                        referencedTaps.append(tapPart)
                    }
                }
                continue
            }
            if let caskPkg = Self.firstBrewfileDirectiveArg(directive: "cask", in: lineWithoutComment) {
                extractedTokens.append(ExtractedTokenEntry(token: "cask:\(caskPkg)", isOptionalSupplement: false, supplementNote: nil))
                let parts = caskPkg.split(separator: "/")
                if parts.count == 3 {
                    let tapPart = "\(parts[0])/\(parts[1])"
                    if !referencedTaps.contains(where: { $0.caseInsensitiveCompare(tapPart) == .orderedSame }) {
                        referencedTaps.append(tapPart)
                    }
                }
                continue
            }

            // 2. Fallback: CLI / plain token line
            let lineTokens = lineWithoutComment
                .components(separatedBy: CharacterSet(charactersIn: " \t,;，；\"'`"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && !stopWords.contains($0.lowercased()) }
            for tok in lineTokens {
                extractedTokens.append(ExtractedTokenEntry(token: tok, isOptionalSupplement: false, supplementNote: nil))
                let clean = tok.replacingOccurrences(of: "cask:", with: "").replacingOccurrences(of: "formula:", with: "")
                let parts = clean.split(separator: "/")
                if parts.count == 3 {
                    let tapPart = "\(parts[0])/\(parts[1])"
                    if !referencedTaps.contains(where: { $0.caseInsensitiveCompare(tapPart) == .orderedSame }) {
                        referencedTaps.append(tapPart)
                    }
                }
            }
        }

        self.batchMemoApps = parsedMemoApps

        // Check if any referenced third-party Tap is not yet tapped locally
        let knownTappedLower = Set(tappedRepositories.map { $0.lowercased() }).union(["homebrew/core", "homebrew/cask"])
        self.batchDetectedMissingTaps = referencedTaps.filter { repo in
            let lower = repo.lowercased()
            if knownTappedLower.contains(lower) { return false }
            let parts = lower.split(separator: "/")
            guard parts.count == 2 else { return false }
            let user = String(parts[0])
            let shortRepo = String(parts[1])
            let fm = FileManager.default
            let optPath = "/opt/homebrew/Library/Taps/\(user)/homebrew-\(shortRepo)"
            let usrPath = "/usr/local/Library/Taps/\(user)/homebrew-\(shortRepo)"
            return !fm.fileExists(atPath: optPath) && !fm.fileExists(atPath: usrPath)
        }

        // Deduplicate while preserving order (primary non-comment entries take precedence over optional supplement entries)
        var seen = Set<String>()
        var uniqueEntries: [ExtractedTokenEntry] = []
        for entry in extractedTokens where !entry.isOptionalSupplement {
            let key = entry.token.lowercased()
            if !seen.contains(key) {
                seen.insert(key)
                uniqueEntries.append(entry)
            }
        }
        for entry in extractedTokens where entry.isOptionalSupplement {
            let key = entry.token.lowercased()
            if !seen.contains(key) {
                seen.insert(key)
                uniqueEntries.append(entry)
            }
        }

        // Build fast lookup maps
        var formulaByName: [String: CatalogEntry] = [:]
        var caskByName: [String: CatalogEntry] = [:]
        var entryByDisplayName: [String: CatalogEntry] = [:]
        var entryByChineseName: [String: CatalogEntry] = [:]

        for entry in catalogEntries {
            let lowerName = entry.name.lowercased()
            let lowerDisplay = entry.displayName.lowercased()
            if entry.type == .formula {
                formulaByName[lowerName] = entry
            } else {
                caskByName[lowerName] = entry
            }
            if entryByDisplayName[lowerDisplay] == nil {
                entryByDisplayName[lowerDisplay] = entry
            }
            if let zhMeta = ChineseSearchIndex.meta(for: lowerName) {
                let zhTitle = zhMeta.zhName.lowercased()
                entryByChineseName[zhTitle] = entry
                if let primaryZh = zhTitle.split(separator: " ").first {
                    entryByChineseName[String(primaryZh)] = entry
                }
            }
        }

        var parsed: [BatchInstallItem] = []
        for extracted in uniqueEntries {
            let token = extracted.token
            let isOptional = extracted.isOptionalSupplement
            let note = extracted.supplementNote
            let lower = token.lowercased()
            // Support explicit prefix like cask:wechat or homebrew/cask/wechat
            let cleanToken = (lower as NSString).lastPathComponent
            let resolvedChineseToken = entryByChineseName[lower]?.name.lowercased()

            if let inst = installedPackages.first(where: {
                $0.name.lowercased() == cleanToken
                    || $0.displayName.lowercased() == lower
                    || (resolvedChineseToken != nil && $0.name.lowercased() == resolvedChineseToken!)
            }) {
                parsed.append(
                    BatchInstallItem(
                        id: token,
                        rawToken: token,
                        status: .alreadyInstalled(inst),
                        isSelected: false,
                        useAdoptIfAvailable: false,
                        isOptionalSupplement: isOptional,
                        supplementNote: note
                    )
                )
                continue
            }

            let matchedEntry: CatalogEntry? = {
                if lower.hasPrefix("cask:") || lower.contains("homebrew/cask/") {
                    return caskByName[cleanToken]
                }
                if lower.hasPrefix("formula:") || lower.contains("homebrew/core/") {
                    return formulaByName[cleanToken]
                }
                return formulaByName[cleanToken] ?? caskByName[cleanToken] ?? entryByDisplayName[lower] ?? entryByChineseName[lower]
            }()

            if let entry = matchedEntry {
                if let adoptApp = adoptableAppName(for: entry) {
                    parsed.append(
                        BatchInstallItem(
                            id: token,
                            rawToken: token,
                            status: .readyToAdopt(entry, adoptApp),
                            isSelected: !isOptional,
                            useAdoptIfAvailable: true,
                            isOptionalSupplement: isOptional,
                            supplementNote: note
                        )
                    )
                } else {
                    parsed.append(
                        BatchInstallItem(
                            id: token,
                            rawToken: token,
                            status: .readyToInstall(entry),
                            isSelected: !isOptional && !entry.isDisabled,
                            useAdoptIfAvailable: false,
                            isOptionalSupplement: isOptional,
                            supplementNote: note
                        )
                    )
                }
            } else {
                parsed.append(
                    BatchInstallItem(
                        id: token,
                        rawToken: token,
                        status: .notFound,
                        isSelected: false,
                        useAdoptIfAvailable: false,
                        isOptionalSupplement: isOptional,
                        supplementNote: note
                    )
                )
            }
        }

        self.batchItems = parsed
        probeBatchPackageSizes()
    }

    public func toggleBatchItemSelection(id: String) {
        guard let idx = batchItems.firstIndex(where: { $0.id == id }) else { return }
        batchItems[idx].isSelected.toggle()
    }

    /// Selects only Formulae and Casks whose probed size is <= maxBytes (default 100 MB), unchecking large Cask installers.
    public func selectOnlyLightweightBatchItems(maxBytes: Int64 = 100 * 1024 * 1024) {
        for idx in batchItems.indices {
            if batchItems[idx].isOptionalSupplement {
                batchItems[idx].isSelected = false
                continue
            }
            switch batchItems[idx].status {
            case .readyToInstall(let entry), .readyToAdopt(let entry, _):
                if entry.type == .formula {
                    batchItems[idx].isSelected = true
                } else if let knownBytes = sizeBytes(for: entry.name) {
                    batchItems[idx].isSelected = (knownBytes <= maxBytes)
                } else {
                    batchItems[idx].isSelected = true
                }
            case .alreadyInstalled, .notFound:
                batchItems[idx].isSelected = false
            }
        }
    }

    public func executeSelectedBatchInstall() {
        let selected = batchItems.filter { $0.isSelected }
        guard !selected.isEmpty else { return }

        // 1. Merge all selected Formulae into a single `brew install --formula f1 f2 ...` command for unified dependency resolution
        var formulaEntries: [CatalogEntry] = []
        for item in selected {
            if case .readyToInstall(let entry) = item.status, entry.type == .formula {
                formulaEntries.append(entry)
            }
        }
        if formulaEntries.count == 1 {
            installCatalogEntry(formulaEntries[0])
        } else if formulaEntries.count > 1 {
            let names = formulaEntries.map(\.qualifiedName)
            let preview = formulaEntries.map(\.name).prefix(3).joined(separator: ", ") + (names.count > 3 ? tr(" 等", " 等", "…") : "")
            enqueueTask(
                title: tr("批量安装 \(names.count) 个 Formula (\(preview))", "批次安裝 \(names.count) 個 Formula (\(preview))", "Batch install \(names.count) Formulae (\(preview))"),
                arguments: ["install", "--formula"] + names
            )
        }

        // 2. Enqueue each selected Cask as an independent task so completed Casks take effect immediately and any slow Cask can be skipped individually
        for item in selected {
            switch item.status {
            case .readyToInstall(let entry) where entry.type == .cask:
                installCatalogEntry(entry)
            case .readyToAdopt(let entry, let localApp):
                if item.useAdoptIfAvailable {
                    let candidate = adoptCandidates.first { $0.caskToken == entry.name }
                    let forceUpgrade = candidate?.isLocalOlderThanCask ?? false
                    adoptCask(
                        token: entry.name,
                        displayName: entry.displayName,
                        appBundles: [localApp],
                        forceOverwriteToUpgrade: forceUpgrade
                    )
                } else {
                    installCatalogEntry(entry, forceOverwrite: true)
                }
            default:
                break
            }
        }
    }

    // MARK: - Package Size Probing (HTTP HEAD Content-Length)

    public func probeOutdatedPackageSizes() {
        let catalogMap = Dictionary(uniqueKeysWithValues: catalogEntries.map { ($0.name.lowercased(), $0.downloadURL) })
        var targets: [(token: String, urlString: String?)] = []
        for pkg in outdatedPackages {
            let url = pkg.downloadURL ?? catalogMap[pkg.name.lowercased()] ?? nil
            targets.append((pkg.name.lowercased(), url))
        }
        probePackageSizes(items: targets)
    }

    public func probeBatchPackageSizes() {
        var targets: [(token: String, urlString: String?)] = []
        for item in batchItems {
            switch item.status {
            case .readyToInstall(let entry), .readyToAdopt(let entry, _):
                targets.append((entry.name.lowercased(), entry.downloadURL))
            default:
                break
            }
        }
        probePackageSizes(items: targets)
    }

    public func probePackageSizes(items: [(token: String, urlString: String?)]) {
        let pending = items.filter { item in
            packageSizesByToken[item.token] == nil && (item.urlString != nil && !(item.urlString?.isEmpty ?? true))
        }
        guard !pending.isEmpty else { return }

        isProbingSizes = true
        Task {
            await withTaskGroup(of: (String, String?, Int64?).self) { group in
                var inFlight = 0
                for item in pending {
                    if inFlight >= 6 {
                        if let (tok, fileName, bytes) = await group.next(), let bytes, bytes > 0 {
                            self.packageSizesByToken[tok] = bytes
                            if let fileName, !fileName.isEmpty {
                                self.packageSizesByFileName[fileName] = bytes
                            }
                        }
                        inFlight -= 1
                    }
                    inFlight += 1
                    let token = item.token
                    let urlStr = item.urlString ?? ""
                    let fileName = URL(string: urlStr)?.lastPathComponent.lowercased()
                    group.addTask {
                        let size = await Self.fetchContentLength(urlString: urlStr)
                        return (token, fileName, size)
                    }
                }
                for await (tok, fileName, bytes) in group {
                    if let bytes, bytes > 0 {
                        self.packageSizesByToken[tok] = bytes
                        if let fileName, !fileName.isEmpty {
                            self.packageSizesByFileName[fileName] = bytes
                        }
                    }
                }
            }
            self.isProbingSizes = false
        }
    }

    private static func fetchContentLength(urlString: String) async -> Int64? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 5.0
        req.setValue("Homebrew/7.0 (Macintosh; arm64 Mac OS X) curl/8.7.1", forHTTPHeaderField: "User-Agent")
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse,
               (200...399).contains(http.statusCode),
               http.expectedContentLength > 1024 {
                return http.expectedContentLength
            }
        } catch {
            return nil
        }
        return nil
    }

    // MARK: - Maintenance & Cache Cleanup (3rd Tab)

    public func scanCachedDownloads() {
        let fm = FileManager.default
        let downloadsDir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/Homebrew/downloads", isDirectory: true)
        guard let urls = try? fm.contentsOfDirectory(
            at: downloadsDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            cachedDownloadFiles = []
            return
        }

        var files: [CachedDownloadFile] = []
        for url in urls {
            let name = url.lastPathComponent
            if name.hasSuffix(".incomplete") { continue }
            guard let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]),
                  vals.isRegularFile == true,
                  vals.isSymbolicLink != true else {
                continue
            }
            let size = Int64(vals.fileSize ?? 0)
            guard size > 0 else { continue }
            let mtime = vals.contentModificationDate ?? .distantPast
            let readableName: String = {
                if let range = name.range(of: "--") {
                    return String(name[range.upperBound...])
                }
                return name
            }()
            files.append(
                CachedDownloadFile(
                    fileName: readableName,
                    fullPath: url.path,
                    sizeBytes: size,
                    modifiedAt: mtime
                )
            )
        }
        files.sort { $0.sizeBytes > $1.sizeBytes }
        self.cachedDownloadFiles = files
    }

    public func deleteSingleCachedFile(_ file: CachedDownloadFile) {
        guard !isProcessingQueue else { return }
        try? FileManager.default.removeItem(atPath: file.fullPath)
        scanCachedDownloads()
    }

    public func revealCachedFileInFinder(_ file: CachedDownloadFile) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.fullPath)])
    }

    public func runCleanupAllCaches() {
        enqueueTask(
            title: tr("清理全部下载缓存与旧版本", "清理全部下載快取與舊版本", "Clean all download caches & old versions"),
            arguments: ["cleanup", "--prune=all"]
        )
    }

    public func scanOrphanFormulae() async {
        isScanningOrphans = true
        defer { isScanningOrphans = false }

        do {
            let (out, _, exitCode) = try await BrewCommandRunner.shared.runCapture(arguments: ["autoremove", "-n"])
            guard exitCode == 0 else { return }
            let text = String(data: out, encoding: .utf8) ?? ""
            var orphans: [String] = []
            for rawLine in text.split(whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty || line.hasPrefix("==>") { continue }
                // Sometimes `brew autoremove -n` lists one package per line or multiple tokens
                for token in line.split(whereSeparator: \.isWhitespace) {
                    let clean = String(token)
                    if !clean.isEmpty {
                        orphans.append(clean)
                    }
                }
            }
            self.orphanFormulae = orphans.sorted()
        } catch {
            self.orphanFormulae = []
        }
    }

    public func runAutoremoveOrphans() {
        enqueueTask(
            title: tr("清理无用孤儿依赖", "清理無用孤兒依賴", "Remove unused orphan dependencies"),
            arguments: ["autoremove"]
        )
    }

    // MARK: - v2.0 Module 4: Uninstalled App Leftovers (:zap), Services & Doctor/Taps

    public func scanAppLeftovers() async {
        guard !isScanningLeftovers else { return }
        isScanningLeftovers = true
        defer { isScanningLeftovers = false }

        scanLocalApplications()
        let allCasks = catalogEntries.filter { $0.type == .cask }
        guard !allCasks.isEmpty else { return }

        let installedTokens = Set(installedPackages.map { $0.name.lowercased() })
        let localAppsLower = Set(localApplicationsSet.map { $0.lowercased() })
        let localAppBaseNamesLower = Set(localAppsLower.map { ($0 as NSString).deletingPathExtension })
        let runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() })
        let ignoredPaths = ignoredLeftoverPaths
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path

        let foundItems = await Task.detached(priority: .utility) { () -> [AppLeftoverItem] in
            let fm = FileManager.default

            // Collect CFBundleIdentifiers of all currently installed .app bundles in /Applications and ~/Applications
            var installedBundleIDs = runningBundleIDs
            let appDirs = ["/Applications", (homePath as NSString).appendingPathComponent("Applications")]
            for dir in appDirs {
                guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
                for item in items where item.hasSuffix(".app") {
                    let appPath = (dir as NSString).appendingPathComponent(item)
                    for relPlist in ["Contents/Info.plist", "WrappedBundle/Info.plist"] {
                        let plistPath = (appPath as NSString).appendingPathComponent(relPlist)
                        if let dict = NSDictionary(contentsOfFile: plistPath),
                           let bid = (dict["CFBundleIdentifier"] as? String)?.lowercased(),
                           !bid.isEmpty {
                            installedBundleIDs.insert(bid)
                        }
                    }
                }
            }

            var pathOwners: [String: [CatalogEntry]] = [:]
            for entry in allCasks {
                guard let zaps = entry.zapTrashPaths, !zaps.isEmpty else { continue }
                for rawPath in zaps where BrewCatalogService.isSafeUserLibraryZapPath(rawPath) {
                    var clean = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
                    while clean.hasSuffix("/") { clean.removeLast() }
                    pathOwners[clean, default: []].append(entry)
                }
            }

            var results: [AppLeftoverItem] = []
            for (displayPath, owners) in pathOwners {
                if ignoredPaths.contains(displayPath) {
                    continue
                }
                let lowerPath = displayPath.lowercased()
                if lowerPath.contains("brewgui")
                    || lowerPath.contains("local.orca.brewgui")
                    || lowerPath.contains("contextstoreagent")
                    || lowerPath.contains("com.microsoft.shared") {
                    continue
                }

                // 1. If the path matches a qualified reverse-DNS CFBundleIdentifier of any currently installed or running .app on disk, skip!
                if installedBundleIDs.contains(where: { $0.contains(".") && $0.count >= 5 && lowerPath.contains($0) }) {
                    continue
                }

                // 2. If ANY owning Cask (including @beta/@cn/-classic/-app/-cli/-desktop/-gui variants or :pkg installers) is installed via Homebrew or present in /Applications, skip!
                let isAnyOwnerInstalled = owners.contains { owner in
                    let ownerTokenLower = owner.name.lowercased()
                    if installedTokens.contains(ownerTokenLower) {
                        return true
                    }
                    let withoutVersion = ownerTokenLower.split(separator: "@").first.map(String.init) ?? ownerTokenLower
                    let strippedSuffixes = ["-classic", "-cli", "-app", "-desktop", "-gui"]
                    var baseToken = withoutVersion
                    for suffix in strippedSuffixes where baseToken.hasSuffix(suffix) {
                        baseToken = String(baseToken.dropLast(suffix.count))
                    }
                    if installedTokens.contains(baseToken)
                        || installedTokens.contains("\(baseToken)-cli")
                        || installedTokens.contains("\(baseToken)-app")
                        || installedTokens.contains("\(baseToken)-desktop")
                        || installedTokens.contains("\(baseToken)-gui") {
                        return true
                    }
                    for bundle in owner.appBundles {
                        let bLower = bundle.lowercased()
                        let bBase = (bLower as NSString).deletingPathExtension
                        if localAppsLower.contains(bLower)
                            || localAppBaseNamesLower.contains(where: { $0 == bBase || $0.hasPrefix(bBase + " ") }) {
                            return true
                        }
                    }
                    let dispLower = owner.displayName.lowercased()
                    if !dispLower.isEmpty,
                       localAppBaseNamesLower.contains(where: { $0 == dispLower || $0.hasPrefix(dispLower + " ") }) {
                        return true
                    }
                    if owner.appBundles.isEmpty {
                        // CLI-only Cask: check if binary exists in /opt/homebrew/bin or /usr/local/bin
                        if fm.fileExists(atPath: "/opt/homebrew/bin/\(baseToken)") || fm.fileExists(atPath: "/usr/local/bin/\(baseToken)") {
                            return true
                        }
                    }
                    return false
                }
                if isAnyOwnerInstalled { continue }

                let relFromHome = String(displayPath.dropFirst(2)) // drop "~/"
                let fullPath = (homePath as NSString).appendingPathComponent(relFromHome)
                guard fm.fileExists(atPath: fullPath) else { continue }

                let (bytes, mtime) = Self.measureFileOrDirectorySize(atPath: fullPath)
                guard bytes >= 512 else { continue }

                // Prefer non-variant Cask token as primary owner label
                let primaryOwner = owners.first(where: { !$0.name.contains("@") }) ?? owners[0]
                results.append(
                    AppLeftoverItem(
                        caskToken: primaryOwner.name,
                        caskDisplayName: primaryOwner.displayName,
                        displayPath: displayPath,
                        fullPath: fullPath,
                        sizeBytes: bytes,
                        modifiedAt: mtime,
                        isSelected: false
                    )
                )
            }

            results.sort { $0.sizeBytes > $1.sizeBytes }
            return results
        }.value

        self.appLeftovers = foundItems
        self.hasScannedLeftovers = true
    }

    nonisolated private static func measureFileOrDirectorySize(atPath path: String) -> (Int64, Date) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir) else { return (0, .distantPast) }
        let rootAttrs = try? fm.attributesOfItem(atPath: path)
        let rootMtime = (rootAttrs?[.modificationDate] as? Date) ?? .distantPast

        if !isDir.boolValue {
            let size = (rootAttrs?[.size] as? NSNumber)?.int64Value ?? 0
            return (size, rootMtime)
        }

        let rootURL = URL(fileURLWithPath: path, isDirectory: true)
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) else {
            return (0, rootMtime)
        }

        var total: Int64 = 0
        var count = 0
        for case let fileURL as URL in enumerator {
            count += 1
            if count > 8000 { break }
            if let vals = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
               vals.isRegularFile == true,
               vals.isSymbolicLink != true {
                total += Int64(vals.fileSize ?? 0)
            }
        }
        return (total, rootMtime)
    }

    public func toggleLeftoverSelection(id: String) {
        guard let idx = appLeftovers.firstIndex(where: { $0.id == id }) else { return }
        appLeftovers[idx].isSelected.toggle()
    }

    public func setAllLeftoversSelection(_ selected: Bool) {
        for idx in appLeftovers.indices {
            appLeftovers[idx].isSelected = selected
        }
    }

    public func revealLeftoverInFinder(_ item: AppLeftoverItem) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.fullPath)])
    }

    public func cleanSelectedLeftovers(moveToTrash: Bool = true) {
        let selected = appLeftovers.filter(\.isSelected)
        guard !selected.isEmpty else { return }

        Task {
            let fm = FileManager.default
            var cleanedCount = 0
            var failedTrashCount = 0
            var freedBytes: Int64 = 0
            var needsPrivilegedRemoval: [AppLeftoverItem] = []
            let stamp = Self.dateTimeFormatter.string(from: Date())

            for item in selected {
                let url = URL(fileURLWithPath: item.fullPath)
                guard fm.fileExists(atPath: item.fullPath) else { continue }
                do {
                    if moveToTrash {
                        try fm.trashItem(at: url, resultingItemURL: nil)
                    } else {
                        try fm.removeItem(at: url)
                    }
                    cleanedCount += 1
                    freedBytes += item.sizeBytes
                } catch {
                    if moveToTrash {
                        // Only try Finder recycle when moving to Trash — NEVER silently escalate to permanent rm -rf
                        _ = try? await NSWorkspace.shared.recycle([url])
                        if !fm.fileExists(atPath: item.fullPath) {
                            cleanedCount += 1
                            freedBytes += item.sizeBytes
                        } else {
                            failedTrashCount += 1
                            appendLog("[\(stamp)] [Leftovers] Failed to move \(item.displayPath) to Trash (permission/lock). Kept intact.\n")
                        }
                    } else {
                        // Permanent delete explicitly requested by user: queue for privileged removal if needed
                        needsPrivilegedRemoval.append(item)
                    }
                }
            }

            if !moveToTrash && !needsPrivilegedRemoval.isEmpty {
                if let askpassPath = try? await BrewCommandRunner.shared.ensureAskpassScript() {
                    var env = ProcessInfo.processInfo.environment
                    env["SUDO_ASKPASS"] = askpassPath
                    let paths = needsPrivilegedRemoval.map(\.fullPath)
                    let exitCode = (try? await BrewCommandRunner.shared.runExecutableStreaming(
                        executablePath: "/usr/bin/sudo",
                        arguments: ["-A", "/bin/rm", "-rf"] + paths,
                        environment: env,
                        trackForCancellation: false,
                        onOutput: { _ in }
                    )) ?? -1
                    for item in needsPrivilegedRemoval {
                        if !fm.fileExists(atPath: item.fullPath) {
                            cleanedCount += 1
                            freedBytes += item.sizeBytes
                        } else {
                            appendLog("[\(stamp)] [Leftovers] Failed to remove \(item.displayPath) (sudo exit=\(exitCode))\n")
                        }
                    }
                } else {
                    for item in needsPrivilegedRemoval {
                        appendLog("[\(stamp)] [Leftovers] Failed to remove \(item.displayPath): Permission denied\n")
                    }
                }
            }

            let freedStr = AppConstants.formatBytes(freedBytes)
            let modeLabel = moveToTrash
                ? tr("已移至废纸篓", "已移至垃圾桶", "Moved to Trash")
                : tr("已彻底删除", "已徹底刪除", "Permanently deleted")
            appendLog("\n[\(stamp)] 🧹 \(modeLabel): \(cleanedCount) \(tr("项已卸载软件残留", "項已解除安裝軟體殘留", "uninstalled app leftovers")) (\(freedStr))\n")
            if failedTrashCount > 0 {
                latestOutcomeFeedback = TaskOutcomeFeedback(
                    isSuccess: cleanedCount > 0,
                    title: cleanedCount > 0
                        ? tr("已移至废纸篓 \(cleanedCount) 项，另有 \(failedTrashCount) 项因权限受限未移动", "已移至垃圾桶 \(cleanedCount) 項，另有 \(failedTrashCount) 項因權限受限未移動", "Trashed \(cleanedCount) item(s); \(failedTrashCount) skipped due to permissions")
                        : tr("\(failedTrashCount) 项因系统权限未能移至废纸篓，已保留原文件", "\(failedTrashCount) 項因系統權限未能移至垃圾桶，已保留原檔案", "\(failedTrashCount) item(s) could not be moved to Trash and were kept intact"),
                    subtitle: tr("为防数据丢失，移至废纸篓不会静默降级为永久删除；如需强行清除请使用「彻底删除」", "為防資料遺失，移至垃圾桶不會靜默降級為永久刪除；如需強行清除請使用「徹底刪除」", "To prevent accidental data loss, Move to Trash never falls back to rm -rf. Use Delete Permanently if needed.")
                )
            } else if cleanedCount > 0 {
                latestOutcomeFeedback = TaskOutcomeFeedback(
                    isSuccess: true,
                    title: tr("已清理 \(cleanedCount) 项软件残留，释放 \(freedStr)", "已清理 \(cleanedCount) 項軟體殘留，釋放 \(freedStr)", "Cleaned \(cleanedCount) leftover items (\(freedStr) freed)"),
                    subtitle: moveToTrash
                        ? tr("残留目录已安全移至系统废纸篓", "殘留目錄已安全移至系統垃圾桶", "Leftover folders safely moved to macOS Trash")
                        : tr("残留目录已从磁盘彻底移除", "殘留目錄已從磁碟徹底移除", "Leftover folders permanently removed")
                )
            }
            await scanAppLeftovers()
        }
    }

    // MARK: - Background Services (`brew services`)

    public func refreshServices() async {
        isLoadingServices = true
        defer { isLoadingServices = false }

        do {
            let (out, _, exitCode) = try await BrewCommandRunner.shared.runCapture(arguments: ["services", "list", "--json"])
            guard exitCode == 0 else { return }
            // Find the JSON array in stdout (skipping any warnings)
            let rawText = String(data: out, encoding: .utf8) ?? "[]"
            if let startIdx = rawText.firstIndex(of: "["),
               let endIdx = rawText.lastIndex(of: "]"),
               startIdx <= endIdx {
                let jsonSlice = String(rawText[startIdx...endIdx])
                if let jsonData = jsonSlice.data(using: .utf8),
                   let decoded = try? JSONDecoder().decode([BrewServiceItem].self, from: jsonData) {
                    self.brewServices = decoded.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                    return
                }
            }
            self.brewServices = []
        } catch {
            self.brewServices = []
        }
    }

    public func controlService(_ service: BrewServiceItem, action: String) {
        let actionTitle: String = {
            switch action {
            case "start": return tr("启动后台服务", "啟動背景服務", "Start service")
            case "stop": return tr("停止后台服务", "停止背景服務", "Stop service")
            case "restart": return tr("重启后台服务", "重啟背景服務", "Restart service")
            case "run": return tr("单次运行服务", "單次執行服務", "Run service once")
            default: return "brew services \(action)"
            }
        }()
        enqueueTask(
            title: "\(actionTitle): \(service.name)",
            arguments: ["services", action, service.name]
        )
    }

    public func revealServicePlistInFinder(_ service: BrewServiceItem) {
        guard let file = service.file, !file.isEmpty else { return }
        let expanded = (file as NSString).expandingTildeInPath
        if FileManager.default.fileExists(atPath: expanded) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: expanded)])
        }
    }

    // MARK: - Environment Doctor & Tap Management (`brew doctor` & `brew tap`)

    public func runBrewDoctor() async {
        guard !doctorState.isRunning else { return }
        doctorState = .running

        do {
            let (out, err, exitCode) = try await BrewCommandRunner.shared.runCapture(arguments: ["doctor"])
            let outStr = String(data: out, encoding: .utf8) ?? ""
            let combined = (outStr + "\n" + err).trimmingCharacters(in: .whitespacesAndNewlines)
            let stamp = Self.dateTimeFormatter.string(from: Date())
            BrewCommandRunner.appendToDiskLog("\n[\(stamp)] [Doctor] exit=\(exitCode)\n\(combined)\n")

            if exitCode == 0 || combined.contains("Your system is ready to brew") {
                doctorState = .healthy(combined.isEmpty ? "Your system is ready to brew." : combined)
            } else {
                // Split into individual warning blocks
                let rawBlocks = combined.components(separatedBy: "Warning:")
                var warnings: [String] = []
                for block in rawBlocks.dropFirst() {
                    let trimmed = block.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        warnings.append("Warning: " + trimmed)
                    }
                }
                if warnings.isEmpty && !combined.isEmpty {
                    warnings = [combined]
                }
                doctorState = .warnings(warnings, combined)
            }
        } catch {
            doctorState = .failed(error.localizedDescription)
        }
    }

    private struct BrewTapInfoRecord: Decodable {
        let name: String
        let official: Bool?
        let trusted: Bool?
    }

    public func isTapUntrusted(_ tapName: String?) -> Bool {
        guard let tapName, !tapName.isEmpty else { return false }
        return untrustedTapRepositories.contains(tapName.lowercased())
    }

    public func refreshTaps() async {
        isLoadingTaps = true
        defer { isLoadingTaps = false }

        do {
            let (jsonOut, _, jsonExit) = try await BrewCommandRunner.shared.runCapture(arguments: ["tap-info", "--json", "--installed"])
            if jsonExit == 0,
               let records = try? JSONDecoder().decode([BrewTapInfoRecord].self, from: jsonOut) {
                let taps = records
                    .map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && $0.contains("/") }
                let hasTrustField = records.contains { $0.trusted != nil }
                let untrusted = Set(
                    records.compactMap { rec -> String? in
                        guard rec.official != true, rec.trusted == false else { return nil }
                        let name = rec.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        return name.isEmpty ? nil : name
                    }
                )
                self.tappedRepositories = taps.sorted()
                self.supportsTapTrust = hasTrustField
                self.untrustedTapRepositories = untrusted
                return
            }

            let (out, _, exitCode) = try await BrewCommandRunner.shared.runCapture(arguments: ["tap"])
            guard exitCode == 0 else { return }
            let text = String(data: out, encoding: .utf8) ?? ""
            let taps = text
                .split(whereSeparator: \.isNewline)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0.contains("/") }
            self.tappedRepositories = taps.sorted()
            self.untrustedTapRepositories = []
        } catch {
            self.tappedRepositories = []
            self.untrustedTapRepositories = []
        }
    }

    public func addTap(_ rawRepo: String) {
        let repo = Self.sanitizeTapRepoInput(rawRepo)
        guard !repo.isEmpty, repo.contains("/") else { return }
        newTapInput = ""
        enqueueTask(
            title: tr("添加软件源仓库 \(repo)", "新增軟體源倉庫 \(repo)", "Add Tap repository \(repo)"),
            arguments: ["tap", repo],
            rebuildCatalogAfter: true
        )
    }

    public func trustTap(_ repo: String) {
        let clean = Self.sanitizeTapRepoInput(repo)
        guard !clean.isEmpty, clean.contains("/") else { return }
        enqueueTask(
            title: tr("信任第三方源 \(clean)", "信任第三方源 \(clean)", "Trust Tap \(clean)"),
            arguments: ["trust", "--tap", clean]
        )
    }

    public func untrustTap(_ repo: String) {
        let clean = Self.sanitizeTapRepoInput(repo)
        guard !clean.isEmpty, clean.contains("/") else { return }
        enqueueTask(
            title: tr("取消信任第三方源 \(clean)", "取消信任第三方源 \(clean)", "Untrust Tap \(clean)"),
            arguments: ["untrust", "--tap", clean]
        )
    }

    public func trustAllUntrustedTaps() {
        let targets = tappedRepositories.filter { isTapUntrusted($0) }
        for repo in targets {
            trustTap(repo)
        }
    }

    public func removeTap(_ repo: String) {
        enqueueTask(
            title: tr("移除软件源仓库 \(repo)", "移除軟體源倉庫 \(repo)", "Remove Tap repository \(repo)"),
            arguments: ["untap", repo],
            rebuildCatalogAfter: true
        )
    }

    public func addMissingBatchTaps() {
        let missing = batchDetectedMissingTaps
        guard !missing.isEmpty else { return }
        batchDetectedMissingTaps = []
        for repo in missing {
            enqueueTask(
                title: tr("添加软件源仓库 \(repo)", "新增軟體源倉庫 \(repo)", "Add Tap repository \(repo)"),
                arguments: ["tap", repo],
                rebuildCatalogAfter: true
            )
        }
    }

    /// Sanitizes user-pasted Tap input such as `brew tap chen08209/tap`, `$ brew tap user/repo`, or `https://github.com/user/homebrew-repo` into `user/repo`.
    public static func sanitizeTapRepoInput(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'`")))
        guard !text.isEmpty else { return "" }

        if let ghRange = text.range(of: "github.com/", options: .caseInsensitive) {
            text = String(text[ghRange.upperBound...])
            if text.hasSuffix(".git") {
                text = String(text.dropLast(4))
            }
            let comps = text.split(separator: "/").map(String.init)
            if comps.count >= 2 {
                let user = comps[0]
                var repo = comps[1]
                if repo.hasPrefix("homebrew-") {
                    repo = String(repo.dropFirst("homebrew-".count))
                }
                return "\(user)/\(repo)"
            }
        }

        let stopTokens: Set<String> = ["$", "brew", "tap", "untap"]
        let tokens = text
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'`;,")))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !stopTokens.contains($0.lowercased()) && !$0.hasPrefix("-") }

        guard let candidate = tokens.first(where: { $0.contains("/") }) else {
            return ""
        }
        let parts = candidate.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return "" }
        let user = parts[0]
        var repo = parts[1]
        if repo.hasPrefix("homebrew-") && repo.count > "homebrew-".count {
            repo = String(repo.dropFirst("homebrew-".count))
        }
        return "\(user)/\(repo)"
    }

    private static func firstBrewfileDirectiveArg(directive: String, in line: String) -> String? {
        let pattern = #"^\s*"# + NSRegularExpression.escapedPattern(for: directive) + #"\s+["']([^"']+)["']"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: line) else {
            return nil
        }
        return String(line[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Mutating Commands & Serial Queue

    public func checkUpdates(expandDrawer: Bool = false) {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "BrewGUI.lastAutoUpdateTimestamp")
        enqueueTask(
            title: tr("检查软件源更新", "檢查軟體源更新", "Check for updates"),
            arguments: ["update"],
            allowAutoUpdate: true,
            rebuildCatalogAfter: true,
            expandDrawer: expandDrawer
        )
    }

    public func upgradeAll() {
        // 1. Reinstall any Cask that has a bundle version mismatch due to previous --adopt
        let mismatchedCasks = installedPackages.filter { $0.hasBundleVersionMismatch && !$0.isOutdated }
        for pkg in mismatchedCasks {
            reinstallAndOverwritePackage(pkg)
        }

        // 2. Hybrid scheduling for outdated packages:
        //    - Merge all outdated Formulae into a single fast `brew upgrade --formula f1 f2 ...` command
        //    - Enqueue each outdated Cask as an individual task so slow Cask downloads never block Formulae and can be skipped individually
        let outdatedFormulae = installedPackages.filter { $0.type == .formula && $0.isOutdated && !$0.isPinned }
        let outdatedCasks = installedPackages.filter { $0.type == .cask && ($0.isOutdated || (includeGreedyOutdated && $0.isGreedyOutdated)) }

        if outdatedFormulae.count == 1 {
            upgradePackage(outdatedFormulae[0])
        } else if outdatedFormulae.count > 1 {
            let names = outdatedFormulae.map(\.name)
            let preview = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? tr(" 等", " 等", "…") : "")
            enqueueTask(
                title: tr("升级 \(names.count) 个命令行工具 (\(preview))", "升級 \(names.count) 個命令列工具 (\(preview))", "Upgrade \(names.count) CLI tools (\(preview))"),
                arguments: ["upgrade", "--formula"] + names
            )
        }

        for caskPkg in outdatedCasks {
            upgradePackage(caskPkg)
        }

        // Fallback if no local outdated flags were set when user explicitly triggered upgradeAll
        if mismatchedCasks.isEmpty && outdatedFormulae.isEmpty && outdatedCasks.isEmpty {
            enqueueTask(
                title: tr("升级全部可更新包", "升級全部可更新套件", "Upgrade all outdated packages"),
                arguments: includeGreedyOutdated ? ["upgrade", "--greedy"] : ["upgrade"]
            )
        }
    }

    public func upgradePackage(_ pkg: BrewPackage) {
        if pkg.type == .cask && pkg.hasBundleVersionMismatch && !pkg.isOutdated && !pkg.isGreedyOutdated {
            reinstallAndOverwritePackage(pkg)
            return
        }
        let args: [String]
        if pkg.type == .cask {
            if pkg.isGreedyOutdated && !pkg.isOutdated {
                args = ["upgrade", "--cask", "--greedy", pkg.name]
            } else {
                args = ["upgrade", "--cask", pkg.name]
            }
        } else {
            args = ["upgrade", pkg.name]
        }
        enqueueTask(
            title: "\(tr("升级", "升級", "Upgrade")) \(pkg.displayName)",
            arguments: args,
            appBundlesToQuit: pkg.type == .cask ? pkg.appBundles : [],
            quitReason: tr("完成升级与文件覆盖", "完成升級與檔案覆蓋", "complete upgrade and overwrite")
        )
    }

    public func reinstallAndOverwritePackage(_ pkg: BrewPackage) {
        let args = pkg.type == .cask
            ? ["reinstall", "--cask", "--force", pkg.name]
            : ["reinstall", pkg.name]
        enqueueTask(
            title: tr("覆盖同步 \(pkg.displayName) 至 \(pkg.latestVersion)", "覆蓋同步 \(pkg.displayName) 至 \(pkg.latestVersion)", "Force sync \(pkg.displayName) to \(pkg.latestVersion)"),
            arguments: args,
            appBundlesToQuit: pkg.type == .cask ? pkg.appBundles : [],
            quitReason: tr("完成文件覆盖更新", "完成檔案覆蓋更新", "complete file overwrite update")
        )
    }

    public func uninstallPackage(_ pkg: BrewPackage, zap: Bool = false) {
        var args = pkg.type == .cask
            ? ["uninstall", "--cask", "--force"]
            : ["uninstall"]
        if zap && pkg.type == .cask {
            args = ["uninstall", "--cask", "--zap", "--force"]
        }
        args.append(pkg.name)
        enqueueTask(
            title: zap
                ? tr("彻底卸载 \(pkg.displayName)", "徹底解除安裝 \(pkg.displayName)", "Complete Uninstall \(pkg.displayName)")
                : tr("卸载 \(pkg.displayName)", "解除安裝 \(pkg.displayName)", "Uninstall \(pkg.displayName)"),
            arguments: args,
            appBundlesToQuit: pkg.type == .cask ? pkg.appBundles : [],
            quitReason: tr("完成卸载", "完成解除安裝", "complete uninstallation")
        )
    }

    public func togglePin(_ pkg: BrewPackage) {
        guard pkg.type == .formula else { return }
        let cmd = pkg.isPinned ? "unpin" : "pin"
        let actionLabel = pkg.isPinned
            ? tr("解锁版本", "解鎖版本", "Unpin")
            : tr("锁定版本", "鎖定版本", "Pin")
        enqueueTask(
            title: "\(actionLabel) \(pkg.name)",
            arguments: [cmd, pkg.name]
        )
    }

    public func installCatalogEntry(_ entry: CatalogEntry, forceOverwrite: Bool = false) {
        if let tap = entry.tap, isTapUntrusted(tap) {
            trustTap(tap)
        }
        var args = entry.type == .cask
            ? ["install", "--cask"]
            : ["install", "--formula"]
        if forceOverwrite && entry.type == .cask {
            args.append("--force")
        }
        args.append(entry.qualifiedName)
        enqueueTask(
            title: forceOverwrite
                ? tr("接管并升级 \(entry.displayName)", "接管並升級 \(entry.displayName)", "Adopt & upgrade \(entry.displayName)")
                : "\(tr("安装", "安裝", "Install")) \(entry.displayName)",
            arguments: args,
            appBundlesToQuit: (entry.type == .cask && forceOverwrite) ? entry.appBundles : [],
            quitReason: tr("完成接管与文件覆盖更新", "完成接管與檔案覆蓋更新", "complete adopt and overwrite")
        )
    }

    /// Removes `com.apple.quarantine` extended attribute from the installed Cask's `.app` bundle(s) in `/Applications` or `~/Applications`.
    public func removeQuarantine(for pkg: BrewPackage) {
        guard pkg.type == .cask, !pkg.appBundles.isEmpty else { return }
        let fm = FileManager.default
        let homeApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
        var targetPaths: [String] = []
        for bundle in pkg.appBundles {
            let sysPath = "/Applications/\(bundle)"
            let usrPath = (homeApps as NSString).appendingPathComponent(bundle)
            if fm.fileExists(atPath: sysPath) {
                targetPaths.append(sysPath)
            } else if fm.fileExists(atPath: usrPath) {
                targetPaths.append(usrPath)
            }
        }
        guard !targetPaths.isEmpty else { return }

        Task {
            let stamp = Self.dateTimeFormatter.string(from: Date())
            let quotedPaths = targetPaths.map { "\"\($0)\"" }.joined(separator: " ")
            appendLog("\n[\(stamp)] $ xattr -dr com.apple.quarantine \(quotedPaths)\n")

            var exitCode = (try? await BrewCommandRunner.shared.runExecutableStreaming(
                executablePath: "/usr/bin/xattr",
                arguments: ["-dr", "com.apple.quarantine"] + targetPaths,
                environment: ProcessInfo.processInfo.environment,
                trackForCancellation: false,
                onOutput: { [weak store = self] chunk in
                    Task { @MainActor in
                        store?.appendLog(chunk)
                    }
                }
            )) ?? -1

            if exitCode != 0, let askpassPath = try? await BrewCommandRunner.shared.ensureAskpassScript() {
                var env = ProcessInfo.processInfo.environment
                env["SUDO_ASKPASS"] = askpassPath
                exitCode = (try? await BrewCommandRunner.shared.runExecutableStreaming(
                    executablePath: "/usr/bin/sudo",
                    arguments: ["-A", "/usr/bin/xattr", "-dr", "com.apple.quarantine"] + targetPaths,
                    environment: env,
                    trackForCancellation: false,
                    onOutput: { [weak store = self] chunk in
                        Task { @MainActor in
                            store?.appendLog(chunk)
                        }
                    }
                )) ?? -1
            }

            let endStamp = Self.dateTimeFormatter.string(from: Date())
            if exitCode == 0 {
                appendLog(
                    "[\(endStamp)] 🛡 " + tr(
                        "已解除 \(pkg.displayName) 的 macOS 隔离属性 (com.apple.quarantine)，若此前遇到“已损坏/无法验证开发者”拦截，现在可直接打开。\n",
                        "已解除 \(pkg.displayName) 的 macOS 隔離屬性 (com.apple.quarantine)，若此前遇到「已損毀/無法驗證開發者」攔截，現在可直接開啟。\n",
                        "Removed macOS quarantine attribute (com.apple.quarantine) from \(pkg.displayName). You can now open the app normally.\n"
                    )
                )
                latestOutcomeFeedback = TaskOutcomeFeedback(
                    isSuccess: true,
                    title: tr("已解除 \(pkg.displayName) 的系统安全拦截", "已解除 \(pkg.displayName) 的系統安全攔截", "Removed quarantine from \(pkg.displayName)"),
                    subtitle: tr("现在可以正常打开该应用，不会再提示“已损坏或无法验证开发者”", "現在可以正常打開該應用，不會再提示「已損毀或無法驗證開發者」", "You can now launch the app without Gatekeeper warnings"),
                    primaryAction: .openApp(path: targetPaths[0], displayName: pkg.displayName)
                )
                await refreshInstalled()
            } else {
                appendLog(
                    "[\(endStamp)] ✗ " + tr(
                        "解除 \(pkg.displayName) 隔离属性失败 (退出码 \(exitCode))。\n",
                        "解除 \(pkg.displayName) 隔離屬性失敗 (退出碼 \(exitCode))。\n",
                        "Failed to remove quarantine attribute from \(pkg.displayName) (exit code \(exitCode)).\n"
                    )
                )
                latestOutcomeFeedback = TaskOutcomeFeedback(
                    isSuccess: false,
                    title: tr("未能解除 \(pkg.displayName) 的安全拦截", "未能解除 \(pkg.displayName) 的安全攔截", "Could not remove quarantine from \(pkg.displayName)"),
                    subtitle: tr("需要管理员权限或「App 管理」权限才能修改应用属性", "需要管理員權限或「App 管理」權限才能修改應用屬性", "Administrator or App Management permission is required"),
                    primaryAction: .openTerminalLog
                )
            }
        }
    }

    public func adoptCask(token: String, displayName: String, appBundles: [String] = [], forceOverwriteToUpgrade: Bool = false) {
        if forceOverwriteToUpgrade {
            enqueueTask(
                title: tr("接管并升级 \(displayName) (--force 覆盖旧版)", "接管並升級 \(displayName) (--force 覆蓋舊版)", "Adopt & upgrade \(displayName) (--force)"),
                arguments: ["install", "--cask", "--force", token],
                appBundlesToQuit: appBundles,
                quitReason: tr("完成接管与文件覆盖更新", "完成接管與檔案覆蓋更新", "complete adopt and overwrite")
            )
        } else {
            enqueueTask(
                title: tr("接管应用 \(displayName) (--adopt 仅认领)", "接管應用程式 \(displayName) (--adopt 僅認領)", "Adopt app \(displayName) (--adopt)"),
                arguments: ["install", "--cask", "--adopt", token]
            )
        }
    }

    // MARK: - Task Control: Stop All, Skip Current, Remove Queued, Retry

    public func stopAllTasks() {
        stopAllRequested = true
        var aborted: [BrewTaskItem] = []
        if var running = currentTask, running.status == .running {
            running.status = .cancelled
            aborted.append(running)
        }
        aborted.append(contentsOf: taskQueue)
        taskQueue.removeAll()
        if !aborted.isEmpty {
            lastFailedOrSkippedTasks = aborted
        }
        appendLog("\n\(tr("[用户操作] ⏹ 已请求停止当前任务并清空等待队列…", "[使用者操作] ⏹ 已請求停止目前任務並清空等待佇列…", "[User Action] ⏹ Stopping current task and clearing queue…"))\n")
        Task {
            await BrewCommandRunner.shared.terminateActiveProcess()
        }
    }

    public func skipCurrentTask() {
        guard let running = currentTask, running.status == .running else { return }
        skipCurrentRequested = true
        appendLog("\n\(tr("[用户操作] ⏭ 已请求跳过当前任务 (\(running.title))，正在切换至下一队列任务…", "[使用者操作] ⏭ 已請求略過目前任務 (\(running.title))，正在切換至下一佇列任務…", "[User Action] ⏭ Skipping current task (\(running.title)), moving to next queued task…"))\n")
        Task {
            await BrewCommandRunner.shared.terminateActiveProcess()
        }
    }

    public func removeQueuedTask(id: UUID) {
        taskQueue.removeAll { $0.id == id }
    }

    public func retryFailedOrSkippedTasks() {
        let toRetry = lastFailedOrSkippedTasks
        guard !toRetry.isEmpty else {
            if let current = currentTask, (current.status == .failed || current.status == .cancelled || current.status == .skipped) {
                enqueueTask(
                    title: current.title,
                    arguments: current.arguments,
                    appBundlesToQuit: current.appBundlesToQuit,
                    quitReason: current.quitReason
                )
            }
            return
        }
        lastFailedOrSkippedTasks.removeAll()
        for item in toRetry {
            enqueueTask(
                title: item.title,
                arguments: item.arguments,
                appBundlesToQuit: item.appBundlesToQuit,
                quitReason: item.quitReason
            )
        }
    }

    // MARK: - Live `.incomplete` Download Progress Monitor

    private func startDownloadMonitor() {
        downloadMonitorTimer?.invalidate()
        lastIncompleteSnapshot = nil
        lastValidDownloadTime = nil
        smoothedSpeedBytesPerSec = 0
        downloadMonitorTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollIncompleteDownload()
            }
        }
    }

    private func stopDownloadMonitor() {
        downloadMonitorTimer?.invalidate()
        downloadMonitorTimer = nil
        lastIncompleteSnapshot = nil
        lastValidDownloadTime = nil
        smoothedSpeedBytesPerSec = 0
        activeDownloadInfo = nil
    }

    private func pollIncompleteDownload() {
        let fm = FileManager.default
        let downloadsDir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/Homebrew/downloads", isDirectory: true)
        guard let urls = try? fm.contentsOfDirectory(
            at: downloadsDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            activeDownloadInfo = nil
            return
        }

        let now = Date()
        let incompleteCandidates = urls.compactMap { url -> (url: URL, size: Int64, mtime: Date)? in
            guard url.pathExtension == "incomplete" else { return nil }
            let baseName = url.deletingPathExtension().lastPathComponent
            // Filter out transient small bottle_manifest metadata downloads so UI doesn't flicker
            if baseName.contains("bottle_manifest") { return nil }
            guard let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let mtime = vals.contentModificationDate,
                  now.timeIntervalSince(mtime) < 120 else {
                return nil
            }
            let size = Int64(vals.fileSize ?? 0)
            guard size > 0 else { return nil }
            return (url, size, mtime)
        }

        guard let active = incompleteCandidates.max(by: { $0.mtime < $1.mtime }) else {
            // Check if the previous .incomplete file was already finalized into its target file (meaning download finished and extraction started)
            if let prev = lastIncompleteSnapshot {
                let finalizedPath = (prev.path as NSString).deletingPathExtension
                if fm.fileExists(atPath: finalizedPath) {
                    activeDownloadInfo = nil
                    lastValidDownloadTime = nil
                    return
                }
            }
            // Otherwise debounce brief <2s inter-package gaps
            if let lastTime = lastValidDownloadTime, now.timeIntervalSince(lastTime) < 2.0 {
                return
            }
            activeDownloadInfo = nil
            return
        }

        let rawName = active.url.deletingPathExtension().lastPathComponent
        let cleanFileName: String = {
            if let range = rawName.range(of: "--") {
                return String(rawName[range.upperBound...])
            }
            return rawName
        }()

        // Calculate speed
        var speed: Double = smoothedSpeedBytesPerSec
        if let prev = lastIncompleteSnapshot, prev.path == active.url.path {
            let dt = now.timeIntervalSince(prev.time)
            if dt >= 0.4 {
                let deltaBytes = max(0, active.size - prev.bytes)
                let instantSpeed = Double(deltaBytes) / dt
                if smoothedSpeedBytesPerSec <= 0 {
                    smoothedSpeedBytesPerSec = instantSpeed
                } else {
                    smoothedSpeedBytesPerSec = smoothedSpeedBytesPerSec * 0.6 + instantSpeed * 0.4
                }
                speed = smoothedSpeedBytesPerSec
                lastIncompleteSnapshot = (active.url.path, active.size, now)
            }
        } else {
            smoothedSpeedBytesPerSec = 0
            speed = 0
            lastIncompleteSnapshot = (active.url.path, active.size, now)
        }

        // Deterministic matching of expected totalBytes:
        // 1. Exact URL filename match from packageSizesByFileName
        // 2. Explicit package token from currentTask.arguments
        let lowerFile = cleanFileName.lowercased()
        var matchedTotal: Int64? = nil
        if let byFile = packageSizesByFileName[lowerFile], byFile >= active.size {
            matchedTotal = byFile
        }
        if matchedTotal == nil, let current = currentTask {
            for arg in current.arguments.reversed() where !arg.hasPrefix("-") {
                if let known = packageSizesByToken[arg.lowercased()], known >= active.size {
                    matchedTotal = known
                    break
                }
            }
        }

        lastValidDownloadTime = now
        activeDownloadInfo = ActiveDownloadInfo(
            fileName: cleanFileName,
            downloadedBytes: active.size,
            totalBytes: matchedTotal,
            speedBytesPerSec: speed
        )
    }

    /// Gracefully ask running macOS applications matching `appBundles` to terminate right before Cask execution starts so the new binary takes effect and in-memory state doesn't conflict.
    private func quitRunningAppsIfNeeded(appBundles: [String], reason: String) {
        guard !appBundles.isEmpty else { return }
        let targetNames = Set(appBundles.map { ($0 as NSString).deletingPathExtension.lowercased() })
        for runningApp in NSWorkspace.shared.runningApplications {
            guard let bundleURL = runningApp.bundleURL else { continue }
            let bundleFile = bundleURL.lastPathComponent
            let execName = (bundleFile as NSString).deletingPathExtension.lowercased()
            if appBundles.contains(bundleFile) || targetNames.contains(execName) {
                appendLog(tr("[提示] 检测到 \(bundleFile) 正在运行，正在请求安全退出以\(reason)…\n", "[提示] 偵測到 \(bundleFile) 正在執行，正在請求安全結束以\(reason)…\n", "[Info] Detected running \(bundleFile), requesting termination to \(reason)…\n"))
                runningApp.terminate()
            }
        }
    }

    public func clearTerminalLog() {
        terminalLog = ""
    }

    private func enqueueTask(
        title: String,
        arguments: [String],
        appBundlesToQuit: [String] = [],
        quitReason: String = "完成升级与文件覆盖",
        allowAutoUpdate: Bool = false,
        rebuildCatalogAfter: Bool = false,
        expandDrawer: Bool = false
    ) {
        // Prevent duplicate consecutive/pending tasks from accidental double-clicks
        if let running = currentTask, running.status == .running, running.arguments == arguments {
            return
        }
        if taskQueue.contains(where: { $0.arguments == arguments }) {
            return
        }
        let cmdString = "brew " + arguments.joined(separator: " ")
        let item = BrewTaskItem(
            title: title,
            commandDescription: cmdString,
            arguments: arguments,
            appBundlesToQuit: appBundlesToQuit,
            quitReason: quitReason
        )
        taskQueue.append(item)
        latestOutcomeFeedback = nil
        if expandDrawer {
            isTerminalDrawerExpanded = true
        }

        if !isProcessingQueue {
            Task {
                await processQueue(allowAutoUpdate: allowAutoUpdate, rebuildCatalogAfter: rebuildCatalogAfter)
            }
        }
    }

    private func processQueue(allowAutoUpdate: Bool, rebuildCatalogAfter: Bool) async {
        guard !isProcessingQueue else { return }
        isProcessingQueue = true
        stopAllRequested = false
        skipCurrentRequested = false

        var needsCatalogRebuild = rebuildCatalogAfter
        let preCleanupBytes = totalCachedDownloadsBytes
        var succeededTasks: [BrewTaskItem] = []
        var failedRecords: [(task: BrewTaskItem, output: String, exitCode: Int32)] = []

        defer {
            stopDownloadMonitor()
            isProcessingQueue = false
            // Defensive guard: if any task arrived right as the queue was winding down, resume immediately
            if !taskQueue.isEmpty && !stopAllRequested {
                let carryRebuild = needsCatalogRebuild
                Task { @MainActor [weak self] in
                    await self?.processQueue(allowAutoUpdate: false, rebuildCatalogAfter: carryRebuild)
                }
            } else {
                schedulePostQueueMaintenance(needsCatalogRebuild: needsCatalogRebuild)
            }
        }

        while true {
            startDownloadMonitor()
            while !taskQueue.isEmpty {
                if stopAllRequested {
                    taskQueue.removeAll()
                    break
                }

                var task = taskQueue.removeFirst()
                task.status = .running
                task.startedAt = Date()
                currentTask = task
                skipCurrentRequested = false
                currentTaskOutputSlice = ""

                let timestamp = Self.dateTimeFormatter.string(from: Date())
                appendLog("\n[\(timestamp)] $ \(task.commandDescription)\n")

                if !task.appBundlesToQuit.isEmpty {
                    quitRunningAppsIfNeeded(appBundles: task.appBundlesToQuit, reason: task.quitReason)
                }

                let firstArg = task.arguments.first ?? ""
                let isUpdateCommand = firstArg == "update"
                if isUpdateCommand || firstArg == "tap" || firstArg == "untap" {
                    needsCatalogRebuild = true
                }

                do {
                    var exitCode = try await BrewCommandRunner.shared.runStreaming(
                        arguments: task.arguments,
                        allowAutoUpdate: isUpdateCommand || allowAutoUpdate
                    ) { [weak self] chunk in
                        Task { @MainActor in
                            self?.currentTaskOutputSlice.append(chunk)
                            self?.appendLog(chunk)
                        }
                    }

                    // Resilient fallback for `brew uninstall --cask --zap`:
                    // When macOS Full Disk Access blocks `~/Library/Application Support/com.apple.sharedfilelist/...`,
                    // Homebrew aborts mid-way leaving the backed-up .app in Caskroom (causing deadlocks on retry).
                    // Automatically fallback to `brew uninstall --cask --force <token>` and safely trash remaining user-level :zap paths.
                    if exitCode != 0,
                       !stopAllRequested,
                       !skipCurrentRequested,
                       task.arguments.first == "uninstall",
                       task.arguments.contains("--cask"),
                       task.arguments.contains("--zap"),
                       let caskToken = task.arguments.last,
                       !caskToken.hasPrefix("-") {
                        appendLog(
                            "\n" + tr(
                                "[容错兜底] 检测到 --zap 深度清理受 macOS 完全磁盘访问权限 (Full Disk Access) 限制中断，正在自动回退执行强制卸载并安全清理用户目录残留…\n",
                                "[容錯兜底] 偵測到 --zap 深度清理受 macOS 完全磁碟取用權限 (Full Disk Access) 限制中斷，正在自動回退執行強制解除安裝並安全清理使用者目錄殘留…\n",
                                "[Resilient Fallback] --zap was blocked by macOS Full Disk Access; falling back to forced Cask uninstall and safe leftover cleanup…\n"
                            )
                        )
                        let fallbackArgs = ["uninstall", "--cask", "--force", caskToken]
                        let fbStamp = Self.dateTimeFormatter.string(from: Date())
                        appendLog("[\(fbStamp)] $ brew \(fallbackArgs.joined(separator: " "))\n")
                        let fallbackExit = (try? await BrewCommandRunner.shared.runStreaming(
                            arguments: fallbackArgs,
                            allowAutoUpdate: false
                        ) { [weak self] chunk in
                            Task { @MainActor in
                                self?.currentTaskOutputSlice.append(chunk)
                                self?.appendLog(chunk)
                            }
                        }) ?? -1

                        await cleanSafeZapResiduesAfterUninstall(forCaskToken: caskToken)

                        let brewExec = await BrewCommandRunner.shared.brewExecutablePath
                        let brewPrefix = ((brewExec as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
                        let caskroomPath = "\(brewPrefix)/Caskroom/\(caskToken)"
                        if fallbackExit == 0 || !FileManager.default.fileExists(atPath: caskroomPath) {
                            exitCode = 0
                        }
                    }

                    task.exitCode = exitCode
                    task.finishedAt = Date()

                    let endStamp = Self.dateTimeFormatter.string(from: Date())
                    if stopAllRequested {
                        task.status = .cancelled
                        currentTask = task
                        appendLog("[\(endStamp)] ⏹ \(tr("已停止", "已停止", "Stopped")) (\(task.title))\n")
                        break
                    } else if skipCurrentRequested {
                        task.status = .skipped
                        currentTask = task
                        if !lastFailedOrSkippedTasks.contains(where: { $0.commandDescription == task.commandDescription }) {
                            lastFailedOrSkippedTasks.append(task)
                        }
                        appendLog("[\(endStamp)] ⏭ \(tr("已跳过", "已略過", "Skipped")) (\(task.title))\n")
                    } else if exitCode == 0 {
                        task.status = .succeeded
                        currentTask = task
                        succeededTasks.append(task)
                        lastFailedOrSkippedTasks.removeAll { $0.commandDescription == task.commandDescription }
                        appendLog("[\(endStamp)] ✓ \(tr("完成", "完成", "Completed")) (\(task.title))\n")
                    } else {
                        task.status = .failed
                        currentTask = task
                        failedRecords.append((task, currentTaskOutputSlice, exitCode))
                        if !lastFailedOrSkippedTasks.contains(where: { $0.commandDescription == task.commandDescription }) {
                            lastFailedOrSkippedTasks.append(task)
                        }
                        appendLog("[\(endStamp)] ✗ \(tr("失败，退出码", "失敗，退出碼", "Failed with exit code")) \(exitCode) (\(task.title))\n")
                    }
                } catch {
                    task.status = .failed
                    task.finishedAt = Date()
                    currentTask = task
                    failedRecords.append((task, error.localizedDescription, -1))
                    if !lastFailedOrSkippedTasks.contains(where: { $0.commandDescription == task.commandDescription }) {
                        lastFailedOrSkippedTasks.append(task)
                    }
                    appendLog("\n[\(tr("错误", "錯誤", "Error"))] \(tr("无法启动命令", "無法啟動命令", "Failed to launch command")): \(error.localizedDescription)\n")
                }
            }
            stopDownloadMonitor()

            // Refresh only the fast, essential package & cache state before releasing the queue lock
            await refreshInstalled()
            scanCachedDownloads()
            if succeededTasks.contains(where: { ["tap", "untap", "trust", "untrust"].contains($0.arguments.first ?? "") }) {
                await refreshTaps()
            }

            // If user enqueued new tasks while `refreshInstalled()` was running, consume them immediately instead of stranding them in `taskQueue`
            if !taskQueue.isEmpty && !stopAllRequested {
                continue
            }
            break
        }

        // Build human-centric v3.0 outcome feedback banner
        if !stopAllRequested {
            self.latestOutcomeFeedback = buildQueueOutcomeFeedback(
                succeeded: succeededTasks,
                failed: failedRecords,
                preCleanupBytes: preCleanupBytes
            )
        }
    }

    /// Run slower secondary maintenance refreshes (orphans, services, taps, leftovers, catalog rebuild)
    /// asynchronously after `isProcessingQueue` is released so user-initiated installs/upgrades never block or strand in the queue.
    private func schedulePostQueueMaintenance(needsCatalogRebuild: Bool) {
        if needsCatalogRebuild {
            pendingCatalogRebuildAfterMaintenance = true
        }
        postQueueMaintenanceTask?.cancel()
        postQueueMaintenanceTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.scanOrphanFormulae()
            guard !Task.isCancelled else { return }
            await self.refreshServices()
            guard !Task.isCancelled else { return }
            await self.refreshTaps()
            guard !Task.isCancelled else { return }
            if self.pendingCatalogRebuildAfterMaintenance {
                self.pendingCatalogRebuildAfterMaintenance = false
                await self.refreshCatalog(forceRebuild: true)
            }
        }
    }

    /// Safely trash user-level `:zap` leftover paths and `/private/tmp/cask-<token>-*` staging directories after a `--zap` uninstall fallback
    private func cleanSafeZapResiduesAfterUninstall(forCaskToken token: String) async {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var cleanedCount = 0
        var freedBytes: Int64 = 0

        if let entry = catalogEntries.first(where: { $0.type == .cask && $0.nameLower == token.lowercased() }),
           let zapPaths = entry.zapTrashPaths {
            for displayPath in zapPaths where BrewCatalogService.isSafeUserLibraryZapPath(displayPath) {
                let rel = String(displayPath.dropFirst(2)) // drop "~/"
                let fullPath = (home as NSString).appendingPathComponent(rel)
                guard fm.fileExists(atPath: fullPath) else { continue }
                let (bytes, _) = Self.measureFileOrDirectorySize(atPath: fullPath)
                let url = URL(fileURLWithPath: fullPath)
                do {
                    try fm.trashItem(at: url, resultingItemURL: nil)
                    cleanedCount += 1
                    freedBytes += bytes
                } catch {
                    _ = try? await NSWorkspace.shared.recycle([url])
                    if !fm.fileExists(atPath: fullPath) {
                        cleanedCount += 1
                        freedBytes += bytes
                    }
                }
            }
        }

        // Also clean up temporary `/private/tmp/cask-<token>-*` directories left behind by aborted `brew uninstall --zap`
        if let tmpItems = try? fm.contentsOfDirectory(atPath: "/private/tmp") {
            let prefix = "cask-\(token)-"
            for item in tmpItems where item.hasPrefix(prefix) {
                try? fm.removeItem(atPath: "/private/tmp/\(item)")
            }
        }

        if cleanedCount > 0 {
            let sizeStr = AppConstants.formatBytes(freedBytes)
            appendLog(
                tr(
                    "[容错兜底] 🧹 已自动将 \(cleanedCount) 项用户目录应用残留 (\(sizeStr)) 移至废纸篓。\n",
                    "[容錯兜底] 🧹 已自動將 \(cleanedCount) 項使用者目錄應用殘留 (\(sizeStr)) 移至垃圾桶。\n",
                    "[Resilient Fallback] 🧹 Moved \(cleanedCount) user-directory leftover items (\(sizeStr)) to Trash.\n"
                )
            )
        }
    }

    private func appendLog(_ text: String) {
        terminalLog.append(text)
        if terminalLog.utf8.count > 256_000 {
            let suffix = String(terminalLog.suffix(180_000))
            if let newlineIdx = suffix.firstIndex(of: "\n") {
                terminalLog = "… [Earlier log trimmed in memory; full history in brewgui.log] …\n" + suffix[suffix.index(after: newlineIdx)...]
            } else {
                terminalLog = suffix
            }
        }
        BrewCommandRunner.appendToDiskLog(text)
    }

    // MARK: - v3.0 UX Helpers (Quarantine Check, Row Progress, App Launch, Detail Inspector & Outcome Classifier)

    nonisolated private static func hasQuarantineAttribute(atPath path: String) -> Bool {
        getxattr(path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) > 0
    }

    private static func targetPackageTokens(in arguments: [String]) -> [String] {
        arguments.dropFirst()
            .filter { !$0.hasPrefix("-") }
            .map { ($0.lowercased() as NSString).lastPathComponent }
    }

    public func isPackageCurrentlyRunning(_ token: String) -> Bool {
        guard isProcessingQueue, let current = currentTask, current.status == .running else { return false }
        let lower = token.lowercased()
        return Self.targetPackageTokens(in: current.arguments).contains(lower)
    }

    public func downloadProgressForPackage(_ token: String) -> Double? {
        guard isProcessingQueue, let current = currentTask, current.status == .running,
              let info = activeDownloadInfo, let frac = info.progressFraction else {
            return nil
        }
        let targets = Self.targetPackageTokens(in: current.arguments)
        let lower = token.lowercased()
        guard targets.contains(lower) else { return nil }
        if targets.count == 1 {
            return frac
        }
        let fileLower = info.fileName.lowercased()
        if fileLower.hasPrefix("\(lower)-") || fileLower.hasPrefix("\(lower)--") || fileLower.contains("--\(lower)--") {
            return frac
        }
        return nil
    }

    public func isPackageQueued(_ token: String) -> Bool {
        let lower = token.lowercased()
        return taskQueue.contains { item in
            Self.targetPackageTokens(in: item.arguments).contains(lower)
        }
    }

    public func openInstalledApp(at path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.open(url)
    }

    public func revealPathInFinder(_ path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func inspectPackage(_ pkg: BrewPackage) {
        inspectedTarget = InspectedPackageTarget(from: pkg)
    }

    public func inspectCatalogEntry(_ entry: CatalogEntry) {
        inspectedTarget = InspectedPackageTarget(from: entry, installedPkg: installedPackage(for: entry))
    }

    private func loadInspectedPackageDetail(for target: InspectedPackageTarget) {
        isLoadingPackageDetail = true
        inspectedDetailInfo = nil
        let token = target.qualifiedName
        let isCask = (target.type == .cask)

        Task {
            let args = isCask
                ? ["info", "--json=v2", "--cask", token]
                : ["info", "--json=v2", "--formula", token]
            guard let (out, _, exitCode) = try? await BrewCommandRunner.shared.runCapture(arguments: args),
                  exitCode == 0,
                  let root = try? JSONSerialization.jsonObject(with: out) as? [String: Any] else {
                if self.inspectedTarget?.id == target.id {
                    self.inspectedDetailInfo = PackageDetailInfo(token: target.name)
                    self.isLoadingPackageDetail = false
                }
                return
            }

            var caveatsStr: String? = nil
            var deps: [String] = []
            var conflicts: [String] = []

            if isCask {
                if let casks = root["casks"] as? [[String: Any]], let first = casks.first {
                    if let cav = first["caveats"] as? String, !cav.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        caveatsStr = cav.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    if let depDict = first["depends_on"] as? [String: Any] {
                        if let fDeps = depDict["formula"] as? [String] {
                            deps.append(contentsOf: fDeps)
                        }
                        if let cDeps = depDict["cask"] as? [String] {
                            deps.append(contentsOf: cDeps)
                        }
                    }
                    if let confDict = first["conflicts_with"] as? [String: Any],
                       let cList = confDict["cask"] as? [String] {
                        conflicts.append(contentsOf: cList)
                    }
                }
            } else {
                if let formulae = root["formulae"] as? [[String: Any]], let first = formulae.first {
                    if let cav = first["caveats"] as? String, !cav.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        caveatsStr = cav.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    if let fDeps = first["dependencies"] as? [String] {
                        deps.append(contentsOf: fDeps)
                    }
                    if let fConf = first["conflicts_with"] as? [String] {
                        conflicts.append(contentsOf: fConf)
                    }
                }
            }

            if self.inspectedTarget?.id == target.id {
                self.inspectedDetailInfo = PackageDetailInfo(
                    token: target.name,
                    caveats: caveatsStr,
                    dependencies: deps,
                    conflictsWith: conflicts
                )
                self.isLoadingPackageDetail = false
            }
        }
    }

    public func performOutcomeAction(_ action: TaskOutcomeAction) {
        switch action {
        case .openApp(let path, _):
            openInstalledApp(at: path)
        case .switchMirrorAndRetry:
            if mirrorSource == .official || resolvedMirror == .official {
                mirrorSource = .ustc
            }
            latestOutcomeFeedback = nil
            retryFailedOrSkippedTasks()
        case .retryTasks:
            latestOutcomeFeedback = nil
            retryFailedOrSkippedTasks()
        case .openTerminalLog:
            withAnimation(.easeInOut(duration: 0.2)) {
                isTerminalDrawerExpanded = true
            }
        case .openAppManagementSettings:
            openSystemAppManagementSettings()
        case .openTapManagement:
            selectedTab = .maintenance
            maintenanceSubTab = .doctorAndTaps
        }
    }

    private func buildQueueOutcomeFeedback(
        succeeded: [BrewTaskItem],
        failed: [(task: BrewTaskItem, output: String, exitCode: Int32)],
        preCleanupBytes: Int64
    ) -> TaskOutcomeFeedback? {
        if let firstFail = failed.first {
            let (reasonText, suggestedAction) = Self.classifyFailureReason(output: firstFail.output, exitCode: firstFail.exitCode)
            let failTitle: String
            if failed.count == 1 && succeeded.isEmpty {
                failTitle = tr("\(firstFail.task.title) 未能完成", "\(firstFail.task.title) 未能完成", "\(firstFail.task.title) did not complete")
            } else {
                failTitle = tr("已完成 \(succeeded.count) 项，\(failed.count) 项未成功", "已完成 \(succeeded.count) 項，\(failed.count) 項未成功", "\(succeeded.count) succeeded, \(failed.count) failed")
            }
            return TaskOutcomeFeedback(
                isSuccess: false,
                title: failTitle,
                subtitle: reasonText,
                primaryAction: suggestedAction,
                secondaryAction: suggestedAction == .openTerminalLog ? nil : .openTerminalLog
            )
        }

        guard !succeeded.isEmpty else { return nil }

        if succeeded.count == 1, let single = succeeded.first {
            let firstArg = single.arguments.first ?? ""
            if firstArg == "update" {
                let count = outdatedCount
                return TaskOutcomeFeedback(
                    isSuccess: true,
                    title: tr("软件源索引已更新至最新", "軟體源索引已更新至最新", "Package catalog is up to date"),
                    subtitle: count > 0
                        ? tr("检测到 \(count) 款已安装软件有新版本可用", "偵測到 \(count) 款已安裝軟體有新版本可用", "\(count) installed packages have updates available")
                        : tr("本机所有已管理软件均为最新版本", "本機所有已管理軟體均為最新版本", "All managed packages are up to date")
                )
            }
            if firstArg == "cleanup" {
                let freed = max(0, preCleanupBytes - totalCachedDownloadsBytes)
                let freedStr = freed > 0 ? AppConstants.formatBytes(freed) : ""
                return TaskOutcomeFeedback(
                    isSuccess: true,
                    title: freed > 0
                        ? tr("缓存清理完成，已释放 \(freedStr) 磁盘空间", "快取清理完成，已釋放 \(freedStr) 磁碟空間", "Cache cleanup complete (\(freedStr) freed)")
                        : tr("下载缓存与旧版本已清理完毕", "下載快取與舊版本已清理完畢", "Download caches and old versions cleaned"),
                    subtitle: tr("所有历史安装包缓存均已安全移除", "所有歷史安裝包快取均已安全移除", "Historical installer archives have been safely removed")
                )
            }

            // If this task installed or upgraded a Cask, find its .app path so user can launch it immediately
            if (firstArg == "install" || firstArg == "upgrade" || firstArg == "reinstall"),
               let lastArg = single.arguments.last,
               !lastArg.hasPrefix("-") {
                let cleanToken = (lastArg.lowercased() as NSString).lastPathComponent
                if let pkg = installedPackages.first(where: { $0.name.lowercased() == cleanToken }) {
                    if let appPath = pkg.resolvedAppPath {
                        return TaskOutcomeFeedback(
                            isSuccess: true,
                            title: tr("已完成：\(single.title)", "已完成：\(single.title)", "Completed: \(single.title)"),
                            subtitle: tr("当前版本 \(pkg.installedVersion ?? pkg.latestVersion) · 可直接启动应用", "目前版本 \(pkg.installedVersion ?? pkg.latestVersion) · 可直接啟動應用", "Version \(pkg.installedVersion ?? pkg.latestVersion) · Ready to launch"),
                            primaryAction: .openApp(path: appPath, displayName: pkg.displayName)
                        )
                    }
                    return TaskOutcomeFeedback(
                        isSuccess: true,
                        title: tr("已完成：\(single.title)", "已完成：\(single.title)", "Completed: \(single.title)"),
                        subtitle: tr("当前版本 \(pkg.installedVersion ?? pkg.latestVersion)", "目前版本 \(pkg.installedVersion ?? pkg.latestVersion)", "Version \(pkg.installedVersion ?? pkg.latestVersion)")
                    )
                }
            }

            return TaskOutcomeFeedback(
                isSuccess: true,
                title: tr("已完成：\(single.title)", "已完成：\(single.title)", "Completed: \(single.title)"),
                subtitle: tr("操作已顺利生效", "操作已順利生效", "Operation completed successfully")
            )
        }

        return TaskOutcomeFeedback(
            isSuccess: true,
            title: tr("已顺利完成全部 \(succeeded.count) 项任务", "已順利完成全部 \(succeeded.count) 項任務", "Successfully completed all \(succeeded.count) tasks"),
            subtitle: tr("软件列表与状态已自动刷新", "軟體列表與狀態已自動重新整理", "Package list and status have been refreshed")
        )
    }

    private static func classifyFailureReason(output: String, exitCode: Int32) -> (String, TaskOutcomeAction) {
        let lower = output.lowercased()
        if lower.contains("curl:") || lower.contains("timed out") || lower.contains("could not resolve host") || lower.contains("ssl_error") || lower.contains("download failed") {
            return (
                tr("网络连接超时或安装包下载中断，建议切换至国内加速镜像后重试", "網路連線逾時或安裝包下載中斷，建議切換至國內加速鏡像後重試", "Network timeout or download interrupted. Try switching mirror and retrying."),
                .switchMirrorAndRetry
            )
        }
        if lower.contains("operation not permitted") || lower.contains("app management") {
            return (
                tr("macOS 拦截了对 /Applications 的修改，请开启「App 管理」权限后重试", "macOS 攔截了對 /Applications 的修改，請開啟「App 管理」權限後重試", "macOS blocked modifying /Applications. Please grant App Management permission."),
                .openAppManagementSettings
            )
        }
        if lower.contains("sudo:") || lower.contains("password") || lower.contains("authentication") {
            return (
                tr("管理员密码授权未通过或已取消，可点击重试并输入系统密码", "管理員密碼授權未通過或已取消，可點擊重試並輸入系統密碼", "Administrator authorization was cancelled or failed. Click Retry to try again."),
                .retryTasks
            )
        }
        if lower.contains("already an app at") {
            return (
                tr("应用程序目录中已存在同名软件，可使用「升级并接管」覆盖安装", "應用程式目錄中已存在同名軟體，可使用「升級並接管」覆蓋安裝", "An app with the same name already exists in /Applications."),
                .openTerminalLog
            )
        }
        if lower.contains("tap trust is required") || lower.contains("taps are not trusted") || lower.contains("is not trusted") {
            return (
                tr("第三方软件源尚未信任，Homebrew 已拦截加载。请先信任该源后重试", "第三方軟體源尚未信任，Homebrew 已攔截載入。請先信任該源後重試", "Third-party Tap is not trusted yet. Trust the Tap in Maintenance → Doctor & Taps and retry."),
                .openTapManagement
            )
        }
        return (
            tr("执行过程遇到异常 (退出码 \(exitCode))，可点击重试或展开控制台查看详情", "執行過程遇到異常 (退出碼 \(exitCode))，可點擊重試或展開控制台檢視詳情", "Task exited with code \(exitCode). Click Retry or inspect the console log."),
            .retryTasks
        )
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()
}
