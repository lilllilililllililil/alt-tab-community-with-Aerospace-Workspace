import AppKit
import Foundation

/// Portable AeroSpace integration. AeroSpace owns topology; AltTab owns windows, MRU, and thumbnails.
final class AeroSpaceWorkspaceCards {
    static let shared = AeroSpaceWorkspaceCards()
    static let managedWorkspaces: Set<String> = ["2", "3", "4", "5"]
    /// Where leaving a card for an ordinary window goes. Ordinary means any workspace outside `managedWorkspaces`.
    static let defaultWorkspace = "1"
    private static let aeroSpaceBundleId = "bobko.aerospace"
    static let proxyAspectRatio = CGSize(width: 16, height: 10)

    struct Entry: Decodable {
        let windowId: UInt32
        let workspace: String
        enum CodingKeys: String, CodingKey { case windowId = "window-id", workspace }
    }
    struct SubscriptionEvent: Decodable {
        let event: String
        let workspace: String?
        let prevWorkspace: String?
        enum CodingKeys: String, CodingKey {
            case event = "_event", workspace, prevWorkspace
        }
    }

    struct Card {
        let workspace: String
        let representative: Window
        let windows: [Window]
        let frames: [CGWindowID: CGRect]
    }

    // Stops restarting the subscribe subprocess after 5 failures in 30 s.
    // Prevents an infinite spawn loop when AeroSpace is not running.
    private struct SubscriptionCircuitBreaker {
        private var failureTimes: [TimeInterval] = []
        private let window: TimeInterval = 30.0
        private let maxFailures: Int = 5
        /// Current count of failures within the sliding window.
        var failureCount: Int { failureTimes.count }
        /// Returns true when the circuit opens (caller should stop restarting).
        mutating func recordFailure(at t: TimeInterval) -> Bool {
            failureTimes = failureTimes.filter { t - $0 < window }
            failureTimes.append(t)
            return failureTimes.count >= maxFailures
        }
        mutating func reset() { failureTimes = [] }
    }

    private(set) var focusedWorkspace = AeroSpaceWorkspaceCards.defaultWorkspace
    private var aeroSpaceRunning = false
    private var runningAppsObservation: NSKeyValueObservation?
    private var membership = [CGWindowID: String]()
    private var layoutCache = [String: [CGWindowID: CGRect]]()
    private var lastOnScreenPosition = [CGWindowID: CGPoint]()
    private var cardsByRepresentative = [CGWindowID: Card]()
    private var stickyRepresentativeByWorkspace = [String: CGWindowID]()
    // Tracks workspace usage order; MRU head is shown first in the switcher.
    private var workspaceMruOrder: [String] = []
    private var hasCompletedInitialRefresh = false
    private var recoveryTimer: Timer?
    private var subscriptionProcess: Process?
    private var subscriptionPipe: Pipe?
    private var subscriptionBuffer = Data()
    private var subscriptionRestartWorkItem: DispatchWorkItem?
    private var topologyRefreshWorkItem: DispatchWorkItem?
    private var topologyRefreshDeadline: TimeInterval?
    private var topologyRefreshGeneration: UInt64 = 0
    private var geometryRefreshWorkItem: DispatchWorkItem?
    private var subscriptionGeneration: UInt64 = 0
    private var subscriptionCircuit = SubscriptionCircuitBreaker()
    private var topologyCommitObserverInstalled = false
    private var refreshOpenUiAfterExternalCommit = false
    private var lastExternalTopologyCommitAt: TimeInterval?
    private var lastSuccessfulTopologyRefreshAt: TimeInterval?
    private var screenUnlockGraceUntil: TimeInterval?
    private var activeRefreshSource: String?
    private var topologyQueryGeneration: UInt64 = 0
    private let externalCommitWindowServerGrace: TimeInterval = 0.30
    private let successfulRefreshWindowServerCooldown: TimeInterval = 0.30
    private let screenUnlockWindowServerGrace: TimeInterval = 1.20
    private var screenLocked = false
    private var monitoringEnabled = false
    private var queryInFlight = false
    private var pendingRefresh = false
    private var topologyQueriesSuspended = false
    private var refreshNeededAfterWake = false
    private var revision: UInt64 = 0
    private var consecutiveRefreshFailures = 0
    private var lastStateFingerprint = ""
    private let executable = "/opt/homebrew/bin/aerospace"

    // Temporary performance trace. Enable before launching AltTab with:
    // defaults write com.lwouis.alt-tab-macos AeroSpaceTransitionTraceEnabled -bool true
    // The flag is read once at process start, so disabled tracing adds only one cached Bool branch.
    private static let traceEnabled = UserDefaults.standard.bool(forKey: "AeroSpaceTransitionTraceEnabled")
    private static let traceQueue = DispatchQueue(label: "com.lwouis.alt-tab-macos.aerospace-transition-trace", qos: .utility)
    private static let traceStartedAt = ProcessInfo.processInfo.systemUptime
    private static var traceSequence: UInt64 = 0
    private static var traceHandle: FileHandle?

    private static func trace(_ event: String, _ fields: [String: Any] = [:]) {
        guard traceEnabled else { return }
        let uptimeMs = Int((ProcessInfo.processInfo.systemUptime - traceStartedAt) * 1000)
        let wallTime = ISO8601DateFormatter().string(from: Date())
        traceQueue.async {
            traceSequence &+= 1
            var object = fields
            object["seq"] = traceSequence
            object["event"] = event
            object["wallTime"] = wallTime
            object["uptimeMs"] = uptimeMs
            guard JSONSerialization.isValidJSONObject(object),
                  let payload = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
            let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/AltTab Reborn")
            let url = directory.appendingPathComponent("AeroSpaceTransitionTrace.jsonl")
            if traceHandle == nil {
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: url.path) {
                    FileManager.default.createFile(atPath: url.path, contents: nil)
                }
                traceHandle = try? FileHandle(forWritingTo: url)
                traceHandle?.seekToEndOfFile()
            }
            guard let handle = traceHandle else { return }
            handle.write(payload + Data([0x0A]))
        }
    }

    private static func elapsedMs(since start: TimeInterval) -> Int {
        Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
    }

    func traceUiEvent(_ event: String, shortcutIndex: Int? = nil, selectedWindow: Window? = nil) {
        var fields: [String: Any] = [
            "focusedWorkspaceCache": focusedWorkspace,
            "membershipCount": membership.count,
            "queryInFlight": queryInFlight,
            "pendingRefresh": pendingRefresh,
        ]
        if let shortcutIndex { fields["shortcutIndex"] = shortcutIndex }
        if let selectedWindow {
            fields["windowId"] = selectedWindow.cgWindowId.map(Int.init) ?? -1
            fields["targetWorkspaceCache"] = selectedWindow.cgWindowId.flatMap { membership[$0] } ?? "unknown"
            fields["isWorkspaceProxy"] = card(for: selectedWindow) != nil
        }
        Self.trace(event, fields)
    }

    var enabled: Bool { Preferences.aeroSpaceWorkspaceCards }
    var isThumbnailMode: Bool {
        Preferences.effectiveAppearanceStyle(SwitcherSession.activeShortcutIndex) == .thumbnails
    }

    func reconcileMonitoring() {
        if enabled {
            if !monitoringEnabled { start() }
        } else if monitoringEnabled {
            stop()
        }
    }

    func stop() {
        monitoringEnabled = false
        runningAppsObservation = nil
        stopSubscription()
        topologyRefreshGeneration &+= 1
        topologyRefreshWorkItem?.cancel()
        topologyRefreshWorkItem = nil
        topologyRefreshDeadline = nil
        geometryRefreshWorkItem?.cancel()
        geometryRefreshWorkItem = nil
        recoveryTimer?.invalidate()
        recoveryTimer = nil
        pendingRefresh = false
        topologyQueriesSuspended = false
        refreshNeededAfterWake = false
        hasCompletedInitialRefresh = false
        subscriptionCircuit.reset()
        removeTopologyCommitObserver()
        refreshOpenUiAfterExternalCommit = false
        lastExternalTopologyCommitAt = nil
        lastSuccessfulTopologyRefreshAt = nil
        screenUnlockGraceUntil = nil
        activeRefreshSource = nil
        topologyQueryGeneration &+= 1
        screenLocked = false
        stickyRepresentativeByWorkspace.removeAll(keepingCapacity: false)
        cardsByRepresentative.removeAll(keepingCapacity: false)
        workspaceMruOrder.removeAll(keepingCapacity: false)
    }

    /// Pauses the AeroSpace subscribe pipe while the screen is locked.
    /// No topology changes are meaningful during lock, so we skip the I/O entirely.
    func suspendForScreenLock() {
        screenLocked = true
        subscriptionPipe?.fileHandleForReading.readabilityHandler = nil
        topologyRefreshGeneration &+= 1
        topologyRefreshWorkItem?.cancel()
        topologyRefreshWorkItem = nil
        topologyRefreshDeadline = nil
        geometryRefreshWorkItem?.cancel()
        geometryRefreshWorkItem = nil
        topologyQueryGeneration &+= 1
        queryInFlight = false
        activeRefreshSource = nil
        pendingRefresh = false
        Self.trace("subscription.screenLock.suspend", ["topologyWorkCancelled": true])
    }

    /// Resumes the subscription and schedules one authoritative refresh after screen unlock.
    func resumeAfterScreenLock() {
        screenLocked = false
        let now = ProcessInfo.processInfo.systemUptime
        screenUnlockGraceUntil = now + screenUnlockWindowServerGrace
        Self.trace("subscription.screenLock.resume", [
            "windowServerGraceMs": Int(screenUnlockWindowServerGrace * 1000),
        ])
        // the locked screen stopped reading the old process's output, so it has to be replaced
        stopSubscription()
        startSubscription()
        scheduleTopologyRefresh(delay: 1.0, source: "screenUnlock")
    }

    func start() {
        guard enabled, recoveryTimer == nil else { return }
        monitoringEnabled = true
        aeroSpaceRunning = Self.isAeroSpaceRunning()
        observeAeroSpaceLaunchAndQuit()
        installTopologyCommitObserver()
        refresh()
        startSubscription()
        // Rare safety net only. Normal updates are event-driven.
        recoveryTimer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            self?.refresh(forceProbe: true)
        }
        recoveryTimer?.tolerance = 15.0
    }

    private static func isAeroSpaceRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: aeroSpaceBundleId).isEmpty
    }

    /// AeroSpace is a menu-bar app, which `NSWorkspace`'s launch and terminate notifications skip; KVO doesn't
    private func observeAeroSpaceLaunchAndQuit() {
        runningAppsObservation = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            DispatchQueue.main.async { self?.aeroSpaceRunningMayHaveChanged() }
        }
    }

    private func aeroSpaceRunningMayHaveChanged() {
        let running = Self.isAeroSpaceRunning()
        guard monitoringEnabled, running != aeroSpaceRunning else { return }
        aeroSpaceRunning = running
        Self.trace("aerospace.running.changed", ["running": running])
        guard running else {
            stopSubscription()
            forgetTopology()
            layoutCache.removeAll(keepingCapacity: false)
            lastOnScreenPosition.removeAll(keepingCapacity: false)
            return
        }
        subscriptionCircuit.reset()
        topologyQueriesSuspended = false
        refreshNeededAfterWake = false
        // its server needs a moment after the process appears
        scheduleTopologyRefresh(delay: 1.0, source: "aeroSpaceLaunched")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.startSubscription() }
    }

    private static let topologyCommitNotification = "com.alttab.aerospace.topology-changed" as CFString

    private func installTopologyCommitObserver() {
        guard !topologyCommitObserverInstalled else { return }
        topologyCommitObserverInstalled = true
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            observer,
            { _, observer, _, _, _ in
                guard let observer else { return }
                let instance = Unmanaged<AeroSpaceWorkspaceCards>.fromOpaque(observer).takeUnretainedValue()
                DispatchQueue.main.async { instance.handleExternalTopologyCommit() }
            },
            Self.topologyCommitNotification,
            nil,
            .deliverImmediately
        )
        Self.trace("topology.externalCommit.observerInstalled")
    }

    private func removeTopologyCommitObserver() {
        guard topologyCommitObserverInstalled else { return }
        topologyCommitObserverInstalled = false
        CFNotificationCenterRemoveObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            CFNotificationName(Self.topologyCommitNotification),
            nil
        )
        Self.trace("topology.externalCommit.observerRemoved")
    }

    private func handleExternalTopologyCommit() {
        guard enabled, monitoringEnabled else { return }
        let now = ProcessInfo.processInfo.systemUptime
        lastExternalTopologyCommitAt = now
        let uiActive = SwitcherSession.isActive
        refreshOpenUiAfterExternalCommit = refreshOpenUiAfterExternalCommit || uiActive
        Self.trace("topology.externalCommit.received", [
            "uiActive": uiActive,
            "queryInFlight": queryInFlight,
            "pendingRefresh": pendingRefresh,
        ])
        resumeTopologyQueries(source: "externalCommit")
        scheduleTopologyRefresh(delay: 0.02, source: "externalCommit")
    }

    private func stopSubscription() {
        subscriptionGeneration &+= 1
        subscriptionRestartWorkItem?.cancel()
        subscriptionPipe?.fileHandleForReading.readabilityHandler = nil
        subscriptionProcess?.terminationHandler = nil
        if subscriptionProcess?.isRunning == true { subscriptionProcess?.terminate() }
        subscriptionProcess = nil
        subscriptionPipe = nil
        subscriptionBuffer.removeAll(keepingCapacity: false)
    }

    private func startSubscription() {
        guard enabled, monitoringEnabled, aeroSpaceRunning, subscriptionProcess == nil,
              FileManager.default.isExecutableFile(atPath: executable) else { return }
        subscriptionRestartWorkItem?.cancel()
        subscriptionBuffer.removeAll(keepingCapacity: true)

        subscriptionGeneration &+= 1
        let generation = subscriptionGeneration
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        // focus-changed is intentionally omitted: geometry updates are already driven by
        // AltTab's own WindowServerEvents (SkyLight notify-proc), so the extra subprocess
        // stdout stream is redundant and wastes main-thread wake-ups.
        process.arguments = ["subscribe", "--no-send-initial", "focused-workspace-changed", "window-detected"]
        process.standardOutput = pipe
        process.standardError = Pipe()
        subscriptionProcess = process
        subscriptionPipe = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                Self.trace("subscription.stdout.eof", ["generation": generation])
                return
            }
            DispatchQueue.main.async {
                guard let self, generation == self.subscriptionGeneration, self.monitoringEnabled else { return }
                self.consumeSubscriptionData(data)
            }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, generation == self.subscriptionGeneration else { return }
                self.subscriptionDidTerminate(generation: generation)
            }
        }
        do {
            try process.run()
        } catch {
            subscriptionDidTerminate(generation: generation)
        }
    }

    private func subscriptionDidTerminate(generation: UInt64) {
        guard generation == subscriptionGeneration else { return }
        subscriptionPipe?.fileHandleForReading.readabilityHandler = nil
        subscriptionProcess = nil
        subscriptionPipe = nil
        guard enabled, monitoringEnabled else { return }
        let t = ProcessInfo.processInfo.systemUptime
        if subscriptionCircuit.recordFailure(at: t) {
            Self.trace("subscription.circuitOpen", ["note": "too many failures; stopped restarting"])
            return
        }
        let delays: [TimeInterval] = [2, 5, 15, 30, 30]
        let delay = delays[min(subscriptionCircuit.failureCount - 1, delays.count - 1)]
        let work = DispatchWorkItem { [weak self] in self?.startSubscription() }
        subscriptionRestartWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func consumeSubscriptionData(_ data: Data) {
        subscriptionBuffer.append(data)
        while let newline = subscriptionBuffer.firstIndex(of: 0x0A) {
            let line = subscriptionBuffer.prefix(upTo: newline)
            subscriptionBuffer.removeSubrange(...newline)
            guard !line.isEmpty else { continue }
            do {
                let event = try JSONDecoder().decode(SubscriptionEvent.self, from: Data(line))
                handleSubscriptionEvent(event)
            } catch {
                Self.trace("subscription.decode.failed", [
                    "bytes": line.count,
                    "error": String(describing: error),
                ])
            }
        }
    }

    private func handleSubscriptionEvent(_ event: SubscriptionEvent) {
        subscriptionCircuit.reset()
        resumeTopologyQueries(source: "subscription.\(event.event)")
        if event.event == "focused-workspace-changed", let workspace = event.workspace {
            focusedWorkspace = workspace
            promoteWorkspaceInMru(workspace)
            scheduleTopologyRefresh(delay: 0.10, source: "subscription.focusedWorkspaceChanged")
        } else if event.event == "window-detected" {
            scheduleTopologyRefresh(delay: 0.15, source: "subscription.windowDetected")
        }
    }

    /// Moves workspace to the front of the MRU list so the switcher shows
    /// the most-recently-used workspace first.
    private func promoteWorkspaceInMru(_ workspace: String) {
        workspaceMruOrder.removeAll { $0 == workspace }
        workspaceMruOrder.insert(workspace, at: 0)
    }

    /// Called by AltTab's existing WindowServer stream. Geometry changes are local and need no CLI.
    func notifyWindowServerChange(topologyChanged: Bool) {
        guard enabled else { return }
        guard !screenLocked else {
            Self.trace("refresh.topology.skipped", ["source": "windowServer", "reason": "screenLocked"])
            return
        }
        if topologyChanged {
            let now = ProcessInfo.processInfo.systemUptime
            if let graceUntil = screenUnlockGraceUntil, now < graceUntil {
                Self.trace("refresh.topology.skipped", [
                    "source": "windowServer",
                    "reason": "screenUnlockGrace",
                    "remainingMs": Int((graceUntil - now) * 1000),
                ])
                return
            }
            if screenUnlockGraceUntil != nil {
                screenUnlockGraceUntil = nil
            }
            if let commitAt = lastExternalTopologyCommitAt,
               now - commitAt < externalCommitWindowServerGrace {
                Self.trace("refresh.topology.skipped", [
                    "source": "windowServer",
                    "reason": "externalCommitGrace",
                    "ageMs": Int((now - commitAt) * 1000),
                ])
                return
            }
            if let refreshedAt = lastSuccessfulTopologyRefreshAt,
               now - refreshedAt < successfulRefreshWindowServerCooldown {
                Self.trace("refresh.topology.skipped", [
                    "source": "windowServer",
                    "reason": "successfulRefreshCooldown",
                    "ageMs": Int((now - refreshedAt) * 1000),
                ])
                return
            }
            scheduleTopologyRefresh(delay: 0.18, source: "windowServer")
        } else {
            scheduleGeometryRefresh(delay: 0.20)
        }
    }

    private func scheduleTopologyRefresh(delay: TimeInterval, source: String) {
        guard !screenLocked else {
            Self.trace("refresh.topology.skipped", ["source": source, "reason": "screenLocked"])
            return
        }
        if topologyQueriesSuspended {
            if !refreshNeededAfterWake {
                Self.trace("refresh.skipped.disabled", ["delayMs": Int(delay * 1000), "source": source])
            }
            refreshNeededAfterWake = true
            return
        }
        if queryInFlight {
            let authoritativeSources: Set<String> = [
                "externalCommit",
                "proxyActivation",
                "subscription.focusedWorkspaceChanged",
                "subscription.windowDetected",
                "transition.defaultWorkspace",
            ]
            let duplicateSources: Set<String> = [
                "windowServer",
                "subscription.focusedWorkspaceChanged",
                "subscription.windowDetected",
            ]
            if let activeRefreshSource,
               authoritativeSources.contains(activeRefreshSource),
               duplicateSources.contains(source) {
                Self.trace("refresh.topology.skipped", [
                    "source": source,
                    "reason": "coveredByInFlightAuthoritativeRefresh",
                    "activeSource": activeRefreshSource,
                ])
                return
            }
            if !pendingRefresh {
                Self.trace("refresh.coalesced", ["reason": "scheduledWhileQueryInFlight", "source": source])
            }
            pendingRefresh = true
            return
        }

        let proposedDeadline = ProcessInfo.processInfo.systemUptime + delay
        if let currentDeadline = topologyRefreshDeadline,
           topologyRefreshWorkItem != nil,
           currentDeadline <= proposedDeadline {
            return
        }

        let replacedPendingWork = topologyRefreshWorkItem != nil
        topologyRefreshGeneration &+= 1
        let generation = topologyRefreshGeneration
        topologyRefreshWorkItem?.cancel()
        topologyRefreshDeadline = proposedDeadline
        Self.trace("refresh.topology.scheduled", [
            "delayMs": Int(delay * 1000),
            "replacedPendingWork": replacedPendingWork,
            "source": source,
        ])
        let work = DispatchWorkItem { [weak self] in
            guard let self, generation == self.topologyRefreshGeneration else { return }
            self.topologyRefreshWorkItem = nil
            self.topologyRefreshDeadline = nil
            self.refresh(source: source)
        }
        topologyRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func scheduleGeometryRefresh(delay: TimeInterval) {
        geometryRefreshWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.geometryRefreshWorkItem = nil
            self.captureActiveLayout()
        }
        geometryRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func suspendTopologyQueries(status: Int32) {
        let wasSuspended = topologyQueriesSuspended
        forgetTopology()
        topologyQueriesSuspended = true
        refreshNeededAfterWake = false
        if !wasSuspended {
            Self.trace("refresh.suspended", ["status": status, "cacheCleared": true])
        }
    }

    private func forgetTopology() {
        topologyQueryGeneration &+= 1
        queryInFlight = false
        activeRefreshSource = nil
        pendingRefresh = false
        topologyRefreshGeneration &+= 1
        topologyRefreshWorkItem?.cancel()
        topologyRefreshWorkItem = nil
        topologyRefreshDeadline = nil
        membership.removeAll(keepingCapacity: false)
        cardsByRepresentative.removeAll(keepingCapacity: false)
        stickyRepresentativeByWorkspace.removeAll(keepingCapacity: false)
        focusedWorkspace = Self.defaultWorkspace
        lastStateFingerprint = ""
        hasCompletedInitialRefresh = false
        revision &+= 1
    }

    private func resumeTopologyQueries(source: String) {
        guard topologyQueriesSuspended else { return }
        topologyQueriesSuspended = false
        let needsRefresh = refreshNeededAfterWake
        refreshNeededAfterWake = false
        Self.trace("refresh.resumed", ["source": source, "refreshNeeded": needsRefresh])
    }
    /// Background cache refresh. This is never called from shortcut/show/navigation paths.
    /// forceProbe is reserved for the low-frequency recovery timer and the post-wake probe.
    /// `internal` so SleepWakeEvents can issue a forced probe after AeroSpace boots up again.
    func refresh(forceProbe: Bool = false, source: String = "direct") {
        guard enabled, aeroSpaceRunning, FileManager.default.isExecutableFile(atPath: executable) else { return }
        guard !screenLocked else {
            Self.trace("refresh.skipped.locked", ["source": source])
            return
        }
        guard forceProbe || !topologyQueriesSuspended else {
            refreshNeededAfterWake = true
            return
        }
        if queryInFlight {
            pendingRefresh = true
            Self.trace("refresh.coalesced", ["reason": "queryInFlight"])
            return
        }
        queryInFlight = true
        activeRefreshSource = source
        topologyQueryGeneration &+= 1
        let queryGeneration = topologyQueryGeneration
        let refreshStartedAt = ProcessInfo.processInfo.systemUptime
        Self.trace("refresh.started", ["source": source])
        run(["list-windows", "--all", "--json", "--format", "%{window-id} %{workspace}"]) { [weak self] status, data in
            guard let self, queryGeneration == self.topologyQueryGeneration else { return }
            guard status == 0, let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
                self.consecutiveRefreshFailures += 1
                Self.trace("refresh.finished", ["ok": false, "stage": "listWindows", "status": status, "durationMs": Self.elapsedMs(since: refreshStartedAt)])
                if status == 2 {
                    self.suspendTopologyQueries(status: status)
                } else {
                    self.finishRefresh()
                }
                return
            }
            self.resumeTopologyQueries(source: forceProbe ? "recoveryProbe" : "listWindows.success")
            self.run(["list-workspaces", "--focused"]) { [weak self] focusStatus, focusData in
                guard let self, queryGeneration == self.topologyQueryGeneration else { return }
                self.finishRefresh()
                guard focusStatus == 0,
                      let value = String(data: focusData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !value.isEmpty else {
                    self.consecutiveRefreshFailures += 1
                    Self.trace("refresh.finished", ["ok": false, "stage": "focusedWorkspace", "status": focusStatus, "durationMs": Self.elapsedMs(since: refreshStartedAt)])
                    return
                }
                self.consecutiveRefreshFailures = 0
                self.apply(entries, focusedWorkspace: value)
                self.hasCompletedInitialRefresh = true
                self.lastSuccessfulTopologyRefreshAt = ProcessInfo.processInfo.systemUptime
                Self.trace("refresh.finished", ["ok": true, "entries": entries.count, "workspace": value, "durationMs": Self.elapsedMs(since: refreshStartedAt), "source": source])
                self.refreshOpenUiAfterExternalCommitIfNeeded()
            }
        }
    }

    private func refreshOpenUiAfterExternalCommitIfNeeded() {
        guard refreshOpenUiAfterExternalCommit else { return }
        refreshOpenUiAfterExternalCommit = false
        guard SwitcherSession.isActive else {
            Self.trace("topology.externalCommit.uiRefreshSkipped", ["reason": "sessionClosed"])
            return
        }
        Self.trace("topology.externalCommit.uiRefreshRequested")
        App.refreshUiAfterAeroSpaceTopologyCommit()
    }

    private func finishRefresh() {
        queryInFlight = false
        activeRefreshSource = nil
        guard pendingRefresh else { return }
        pendingRefresh = false
        scheduleTopologyRefresh(delay: 0.05, source: "pendingFollowUp")
    }

    /// Fast cross-mode phase. Wait only for the authoritative workspace transition.
    /// The potentially slower empty-workspace check runs after the target window receives focus.
    private func transitionToDefaultWorkspace(completion: @escaping (Bool) -> Void) {
        let startedAt = ProcessInfo.processInfo.systemUptime
        Self.trace("transition.default.workspace.started", ["fromWorkspaceCache": focusedWorkspace])
        run(["workspace", Self.defaultWorkspace]) { status, _ in
            Self.trace("transition.default.workspace.finished", [
                "status": status,
                "durationMs": Self.elapsedMs(since: startedAt),
            ])
            if status == 0 {
                self.focusedWorkspace = Self.defaultWorkspace
                self.promoteWorkspaceInMru(Self.defaultWorkspace)
                self.scheduleTopologyRefresh(delay: 0.05, source: "transition.defaultWorkspace")
            }
            completion(status == 0)
        }
    }

    /// Post-focus maintenance. One targeted authoritative query decides whether AeroSpace may sleep.
    /// Query, parse, or disable failure is fail-open, so AeroSpace remains enabled.
    private func sleepAeroSpaceIfManagedWorkspacesAreEmpty() {
        let startedAt = ProcessInfo.processInfo.systemUptime
        Self.trace("transition.default.sleepCheck.started")
        run(["list-windows", "--workspace", "2", "3", "4", "5", "--count"]) { [weak self] status, data in
            guard let self else { return }
            let output = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard status == 0, let output, let count = Int(output) else {
                Self.trace("transition.default.sleepCheck.finished", [
                    "status": status,
                    "result": "queryFailedKeptEnabled",
                    "durationMs": Self.elapsedMs(since: startedAt),
                ])
                return
            }
            guard count == 0 else {
                Self.trace("transition.default.sleepCheck.finished", [
                    "status": status,
                    "result": "keptEnabledManagedWindowsExist",
                    "managedWindowCount": count,
                    "durationMs": Self.elapsedMs(since: startedAt),
                ])
                return
            }
            self.run(["enable", "off"]) { disableStatus, _ in
                if disableStatus == 0 {
                    self.suspendTopologyQueries(status: 2)
                }
                Self.trace("transition.default.sleepCheck.finished", [
                    "status": disableStatus,
                    "result": disableStatus == 0
                        ? "disabledManagedWorkspacesEmpty"
                        : "disableFailedKeptEnabled",
                    "managedWindowCount": count,
                    "durationMs": Self.elapsedMs(since: startedAt),
                ])
            }
        }
    }
    private func run(_ arguments: [String], completion: @escaping (Int32, Data) -> Void) {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = Pipe()
        process.terminationHandler = { task in
            let data = output.fileHandleForReading.readDataToEndOfFile()
            DispatchQueue.main.async { completion(task.terminationStatus, data) }
        }
        do { try process.run() } catch { DispatchQueue.main.async { completion(-1, Data()) } }
    }

    private func apply(_ entries: [Entry], focusedWorkspace: String) {
        self.focusedWorkspace = focusedWorkspace
        membership = Dictionary(
            entries.map { (CGWindowID($0.windowId), $0.workspace) },
            uniquingKeysWith: { _, new in new }
        )
        captureActiveLayout()
        let fingerprint = stateFingerprint(entries)
        guard fingerprint != lastStateFingerprint else { return }
        lastStateFingerprint = fingerprint
        revision &+= 1
        #if DEBUG
        writeDiagnostics(entries)
        #endif
    }

    /// The main screen in window coordinates (origin at the top-left of the primary screen)
    static func screenArea() -> CGRect? {
        NSScreen.main.map { windowCoordinates($0.frame) }
    }

    /// `screenArea` without the menu bar and the Dock: no window can be placed outside it
    static func usableScreenArea() -> CGRect? {
        NSScreen.main.map { windowCoordinates($0.visibleFrame) }
    }

    private static func windowCoordinates(_ rect: CGRect) -> CGRect {
        let top = NSScreen.screens.first?.frame.maxY ?? rect.maxY
        return CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Where a window's preview goes. AeroSpace parks the windows of hidden workspaces past a screen corner:
    /// those are previewed where they were last seen on screen, else in the middle of the usable area.
    /// `area` is in window coordinates.
    func previewArea(of id: CGWindowID, _ area: CGRect) -> CGRect {
        let shown = NSScreen.screens.reduce(CGFloat(0)) { total, screen in
            let overlap = Self.windowCoordinates(screen.frame).intersection(area)
            return overlap.isNull ? total : total + overlap.width * overlap.height
        }
        guard shown < area.width * area.height / 4, let usable = Self.usableScreenArea() else { return area }
        if let last = lastOnScreenPosition[id], let now = Windows.list.first(where: { $0.cgWindowId == id })?.position {
            return area.offsetBy(dx: last.x - now.x, dy: last.y - now.y)
        }
        return CGRect(x: usable.midX - area.width / 2, y: max(usable.minY, usable.midY - area.height / 2),
                      width: area.width, height: area.height)
    }

    /// The part of the screen a card's preview covers, and where each window sits in it, as fractions from
    /// its top-left: just around the windows when their layout is known, else the usable area as a grid.
    func previewLayout(of card: Card) -> (area: CGRect, frames: [CGWindowID: CGRect])? {
        guard let usable = Self.usableScreenArea() else { return nil }
        let frames = layout(of: card)
        let known = card.windows.compactMap { $0.cgWindowId.flatMap { card.frames[$0] } }
        guard known.count == card.windows.count, let screen = Self.screenArea(),
              let bounds = known.dropFirst().reduce(known.first, { $0?.union($1) }),
              bounds.width > 0, bounds.height > 0 else { return (usable, frames) }
        let area = CGRect(x: screen.minX + bounds.minX * screen.width, y: screen.minY + bounds.minY * screen.height,
                          width: bounds.width * screen.width, height: bounds.height * screen.height)
        return (area, frames.mapValues { frame in
            CGRect(x: (frame.minX - bounds.minX) / bounds.width, y: (frame.minY - bounds.minY) / bounds.height,
                   width: frame.width / bounds.width, height: frame.height / bounds.height)
        })
    }

    /// Where each window of a card sits, as fractions of the screen. A grid stands in until the workspace
    /// has been on screen with all its current windows.
    func layout(of card: Card) -> [CGWindowID: CGRect] {
        let isKnown = card.windows.allSatisfy { window in window.cgWindowId.flatMap { card.frames[$0] } != nil }
        return isKnown ? card.frames : equalGrid(card.windows)
    }

    /// Frames are trusted only while AeroSpace says that workspace is focused.
    private func captureActiveLayout() {
        guard let screen = Self.screenArea() else { return }
        lastOnScreenPosition = lastOnScreenPosition.filter { membership[$0.key] != nil }
        var frames = [CGWindowID: CGRect]()
        for window in Windows.list where !window.isFullscreen {
            guard let wid = window.cgWindowId, membership[wid] == focusedWorkspace,
                  let position = window.position, let size = window.size,
                  size.width > 0, size.height > 0 else { continue }
            let frame = CGRect(x: (position.x - screen.minX) / screen.width,
                               y: (position.y - screen.minY) / screen.height,
                               width: size.width / screen.width,
                               height: size.height / screen.height)
            // a position still parked off-screen is not part of the layout
            guard CGRect(x: 0, y: 0, width: 1, height: 1).contains(CGPoint(x: frame.midX, y: frame.midY)) else { continue }
            frames[wid] = frame
            lastOnScreenPosition[wid] = position
        }
        if Self.managedWorkspaces.contains(focusedWorkspace), !frames.isEmpty { layoutCache[focusedWorkspace] = frames }
    }

    /// Pure projection over cached state. It performs no process, capture, AX, or disk operation.
    func applyProjection() {
        reconcileMonitoring()
        cardsByRepresentative.removeAll(keepingCapacity: true)
        guard enabled, isThumbnailMode, hasCompletedInitialRefresh else { return }
        let candidates = Windows.list.filter {
            guard let wid = $0.cgWindowId, !$0.isFullscreen, $0.shouldShowTheUser,
                  let workspace = membership[wid] else { return false }
            return Self.managedWorkspaces.contains(workspace)
        }
        let groups = Dictionary(grouping: candidates) { membership[$0.cgWindowId!]! }
        let activeWorkspaces = Set(groups.keys)
        stickyRepresentativeByWorkspace = stickyRepresentativeByWorkspace.filter { activeWorkspaces.contains($0.key) }

        // Show workspaces in MRU order (most recently focused first).
        // Fall back to alphabetical for any workspace not yet in the MRU list.
        let managed = Self.managedWorkspaces
        let mruFiltered = workspaceMruOrder.filter { managed.contains($0) }
        let remaining = managed.sorted().filter { !workspaceMruOrder.contains($0) }
        let workspaceOrder = mruFiltered + remaining
        for workspace in workspaceOrder {
            guard let members = groups[workspace], !members.isEmpty else { continue }
            let ordered = members.sorted { $0.lastFocusOrder < $1.lastFocusOrder }

            let representative: Window
            if let stickyId = stickyRepresentativeByWorkspace[workspace],
               let stickyWindow = ordered.first(where: { $0.cgWindowId == stickyId }) {
                representative = stickyWindow
            } else {
                guard let initialRepresentative = ordered.first,
                      let initialId = initialRepresentative.cgWindowId else { continue }
                representative = initialRepresentative
                stickyRepresentativeByWorkspace[workspace] = initialId
            }

            guard let representativeId = representative.cgWindowId else { continue }
            ordered.filter { $0.cgWindowId != representativeId }.forEach { $0.shouldShowTheUser = false }
            cardsByRepresentative[representativeId] = Card(workspace: workspace,
                                                           representative: representative,
                                                           windows: ordered,
                                                           frames: layoutCache[workspace] ?? [:])
        }
    }

    func card(for window: Window) -> Card? { window.cgWindowId.flatMap { cardsByRepresentative[$0] } }

    func previewSize(for window: Window) -> NSSize? {
        guard card(for: window) != nil else { return nil }
        let height = TileView.maxThumbnailHeight() - Appearance.edgeInsetsSize * 2 - Appearance.intraCellPadding - Appearance.iconSize
        return NSSize(width: height * Self.proxyAspectRatio.width / Self.proxyAspectRatio.height, height: height)
    }

    /// How many windows the card's status icon stands for; 0 for no icon
    func iconGroupSize(for window: Window) -> Int {
        Preferences.aeroSpaceCardIcon ? card(for: window)?.windows.count ?? 0 : 0
    }

    enum GroupAction { case close, minimize, hide, quit, fullscreen }

    @discardableResult
    func performGroupAction(_ action: GroupAction, selected window: Window?) -> Bool {
        guard isThumbnailMode, let window, let card = card(for: window) else { return false }
        let windows = card.windows.filter { !$0.isFullscreen && $0.cgWindowId != nil }
        guard !windows.isEmpty else { return true }
        let representativeId = card.representative.cgWindowId
        let ordered = windows.sorted {
            if $0.cgWindowId == representativeId { return false }
            if $1.cgWindowId == representativeId { return true }
            return $0.lastFocusOrder > $1.lastFocusOrder
        }
        switch action {
        case .close:
            ordered.forEach { $0.close() }
        case .minimize:
            let target = ordered.contains { !$0.isMinimized }
            ordered.forEach { $0.setMinimized(target) }
        case .hide:
            let apps = uniqueApplications(ordered)
            let targetHidden = apps.contains { !$0.runningApplication.isHidden }
            apps.forEach { app in
                if app.runningApplication.isHidden != targetHidden { app.hideOrShow() }
            }
        case .quit:
            uniqueApplications(ordered).forEach { $0.quit() }
        case .fullscreen:
            return false
        }
        return true
    }

    private func uniqueApplications(_ windows: [Window]) -> [Application] {
        var seen = Set<pid_t>()
        return windows.compactMap { window in
            let app = window.application
            guard seen.insert(app.pid).inserted else { return nil }
            return app
        }
    }

    /// Routes activation without adding work to ordinary same-mode switching.
    /// - Workspace proxy 2-5: enable AeroSpace, then focus its representative window.
    /// - Ordinary window (outside 2-5) while not on 2-5: return false for native window.focus().
    /// - Ordinary window while on 2-5: enter the default workspace, conditionally sleep AeroSpace, then focus.
    /// - Targets AeroSpace doesn't know: return false and preserve AltTab's native behavior.
    func activate(_ window: Window, ordinaryActivation: @escaping () -> Void) -> Bool {
        guard enabled, isThumbnailMode else { return false }
        let windowId = window.cgWindowId.map(Int.init) ?? -1
        let targetWorkspace = window.cgWindowId.flatMap { membership[$0] } ?? "unknown"

        if let card = card(for: window) {
            let startedAt = ProcessInfo.processInfo.systemUptime
            Self.trace("activation.route", ["route": "workspaceProxy", "windowId": windowId, "fromWorkspaceCache": focusedWorkspace, "targetWorkspace": card.workspace])
            run(["enable", "on"]) { [weak self, weak representative = card.representative] status, _ in
                Self.trace("activation.proxy.enable.finished", ["status": status, "durationMs": Self.elapsedMs(since: startedAt), "targetWorkspace": card.workspace])
                guard let self, status == 0 else { return }
                self.resumeTopologyQueries(source: "workspaceProxy.enable")
                // Focus is latency-critical; the cache refresh remains asynchronous.
                representative?.focus()
                self.scheduleTopologyRefresh(delay: 0.10, source: "proxyActivation")
            }
            return true
        }

        guard let cgWindowId = window.cgWindowId, let workspace = membership[cgWindowId],
              !Self.managedWorkspaces.contains(workspace) else {
            Self.trace("activation.route", ["route": "nativeUnknown", "windowId": windowId, "fromWorkspaceCache": focusedWorkspace, "targetWorkspace": targetWorkspace])
            return false
        }

        // Fast path: switching between ordinary windows remains a native focus only.
        guard Self.managedWorkspaces.contains(focusedWorkspace) else {
            Self.trace("activation.route", ["route": "nativeDefaultWorkspace", "windowId": windowId, "fromWorkspaceCache": focusedWorkspace, "targetWorkspace": workspace])
            return false
        }

        Self.trace("activation.route", ["route": "crossToDefault", "windowId": windowId, "fromWorkspaceCache": focusedWorkspace, "targetWorkspace": Self.defaultWorkspace])
        transitionToDefaultWorkspace { [weak self] transitionSucceeded in
            Self.trace("activation.cross.focusDecision", ["transitionSucceeded": transitionSucceeded, "windowId": windowId])
            guard let self, transitionSucceeded else {
                // Fail safely without creating a cross-workspace overlay when the transition failed.
                return
            }
            ordinaryActivation()
            Self.trace("activation.cross.focusDispatched", ["windowId": windowId])
            self.sleepAeroSpaceIfManagedWorkspacesAreEmpty()
        }
        return true
    }

    func configurePresentation(in view: TileView, for window: Window) {
        clearPresentation(in: view)
        guard isThumbnailMode, let card = card(for: window), !view.thumbnail.isHidden else { return }

        view.thumbnail.isHidden = true
        view.appIcon.isHidden = true
        view.label.stringValue = "Workspace \(card.workspace)"
        view.setAccessibilityLabel("Workspace \(card.workspace)")

        var area = view.thumbnail.frame
        if Preferences.aeroSpaceCardStyle == .backdrop {
            addBackdrop(area, in: view)
            area = area.insetBy(dx: Self.backdropPadding, dy: Self.backdropPadding)
        }
        addWindows(card, in: area, of: view)

        // One full-size icon per window, including duplicate applications, ordered by MRU.
        // The workspace card temporarily extends the normal leading icon strip. clearPresentation()
        // restores AltTab's standard single-line label geometry before a recycled tile is reused.
        let iconSize = max(1, view.appIcon.frame.height)
        let spacing: CGFloat = 3
        let stripWidth = CGFloat(card.windows.count) * iconSize + CGFloat(max(0, card.windows.count - 1)) * spacing
        let y = view.appIcon.frame.minY + max(0, (view.appIcon.frame.height - iconSize) / 2)
        for (index, member) in card.windows.enumerated() {
            let iconLayer = LightImageLayer()
            iconLayer.updateContents(.cgImage(member.icon), NSSize(width: iconSize, height: iconSize))
            iconLayer.frame.origin = CGPoint(x: view.appIcon.frame.minX + CGFloat(index) * (iconSize + spacing), y: y)
            view.layer?.addSublayer(iconLayer)
            view.aeroSpaceIconLayers.append(iconLayer)
        }
        let titleX = view.appIcon.frame.minX + stripWidth + Appearance.appIconLabelSpacing
        view.label.frame.origin.x = titleX
        view.label.setWidth(max(1, view.frame.width - titleX - Appearance.edgeInsetsSize - view.statusIcons.totalWidth))
    }

    private static let backdropPadding: CGFloat = 5
    /// Corner radius of a plain macOS window, which its capture already shows
    private static var systemWindowCornerRadius: CGFloat {
        if #available(macOS 26.0, *) { return 16 }
        return 10
    }

    private func addBackdrop(_ frame: CGRect, in view: TileView) {
        let backdrop = CALayer()
        backdrop.frame = frame
        backdrop.backgroundColor = Appearance.fontColor.withAlphaComponent(0.13).cgColor
        // concentric with the corners of the scaled-down windows inside it
        let scale = Self.screenArea().map { frame.width / $0.width } ?? 0.25
        backdrop.cornerRadius = Self.systemWindowCornerRadius * scale + Self.backdropPadding
        backdrop.cornerCurve = .continuous
        view.layer?.addSublayer(backdrop)
        view.aeroSpaceDecorationLayers.append(backdrop)
    }

    private func addWindows(_ card: Card, in area: CGRect, of view: TileView) {
        let gap = CGFloat(Preferences.aeroSpaceCardGap)
        let frames = normalizedToCanvas(layout(of: card), windows: card.windows)
        // each window gives up half a gap on every side, so the outer ones still reach the edges of `area`
        let cells = area.insetBy(dx: -gap / 2, dy: -gap / 2)
        for member in card.windows.reversed() {
            guard let wid = member.cgWindowId, let normalized = frames[wid] else { continue }
            let layer = LightImageLayer()
            if member.thumbnail == nil { layer.contentsGravity = .resizeAspect }
            layer.updateContents(member.thumbnail ?? .cgImage(member.icon), NSSize(
                width: max(1, cells.width * normalized.width - gap), height: max(1, cells.height * normalized.height - gap)))
            layer.frame.origin = CGPoint(x: cells.minX + cells.width * normalized.minX + gap / 2,
                                         y: cells.minY + cells.height * normalized.minY + gap / 2)
            view.layer?.addSublayer(layer)
            view.aeroSpacePreviewLayers.append(layer)
        }
    }

    /// TileViews are recycled. AltTab restores title geometry and thumbnail visibility on every reuse,
    /// before this runs; only the card's own layers and the hidden app icon are left to undo.
    private func clearPresentation(in view: TileView) {
        view.aeroSpacePreviewLayers.forEach { $0.removeFromSuperlayer() }
        view.aeroSpaceIconLayers.forEach { $0.removeFromSuperlayer() }
        view.aeroSpaceDecorationLayers.forEach { $0.removeFromSuperlayer() }
        view.aeroSpacePreviewLayers.removeAll(keepingCapacity: true)
        view.aeroSpaceIconLayers.removeAll(keepingCapacity: true)
        view.aeroSpaceDecorationLayers.removeAll(keepingCapacity: true)
        view.appIcon.isHidden = false
    }

    /// Preserve overlap and relative z-order. Clamp only the outer canvas, not intersections.
    private func normalizedToCanvas(_ source: [CGWindowID: CGRect], windows: [Window]) -> [CGWindowID: CGRect] {
        let valid = windows.compactMap { window -> CGRect? in
            guard let wid = window.cgWindowId, let rect = source[wid], rect.width > 0, rect.height > 0 else { return nil }
            return rect
        }
        guard let first = valid.first else { return equalGrid(windows) }
        let union = valid.dropFirst().reduce(first) { $0.union($1) }
        guard union.width > 0, union.height > 0 else { return equalGrid(windows) }
        var result = [CGWindowID: CGRect]()
        for window in windows {
            guard let wid = window.cgWindowId, let rect = source[wid] else { continue }
            let normalized = CGRect(x: (rect.minX - union.minX) / union.width,
                                    y: (rect.minY - union.minY) / union.height,
                                    width: rect.width / union.width,
                                    height: rect.height / union.height)
            result[wid] = normalized
        }
        return result
    }

    private func equalGrid(_ windows: [Window]) -> [CGWindowID: CGRect] {
        let count = max(windows.count, 1)
        let columns = Int(ceil(sqrt(Double(count))))
        let rows = Int(ceil(Double(count) / Double(columns)))
        var result = [CGWindowID: CGRect]()
        for (index, window) in windows.enumerated() {
            guard let wid = window.cgWindowId else { continue }
            result[wid] = CGRect(x: CGFloat(index % columns) / CGFloat(columns),
                                 y: CGFloat(index / columns) / CGFloat(rows),
                                 width: 1 / CGFloat(columns), height: 1 / CGFloat(rows))
        }
        return result
    }

    private func stateFingerprint(_ entries: [Entry]) -> String {
        var parts = ["focus=\(focusedWorkspace)"]
        for entry in entries.sorted(by: { $0.windowId < $1.windowId }) {
            parts.append("w=\(entry.windowId):\(entry.workspace)")
        }
        for workspace in Self.managedWorkspaces.sorted() {
            guard let frames = layoutCache[workspace] else { continue }
            for (windowId, rect) in frames.sorted(by: { $0.key < $1.key }) {
                parts.append(String(format: "f=%@:%u:%.4f:%.4f:%.4f:%.4f", workspace, windowId, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height))
            }
        }
        return parts.joined(separator: "|")
    }

    private func writeDiagnostics(_ entries: [Entry]) {
        let matchedIds = Set(Windows.list.compactMap { $0.cgWindowId })
        let workspaceData = Self.managedWorkspaces.sorted().map { workspace -> [String: Any] in
            let ids = entries.filter { $0.workspace == workspace }.map { Int($0.windowId) }
            return ["workspace": workspace,
                    "aerospaceWindowIds": ids,
                    "matchedAltTabWindowIds": ids.filter { matchedIds.contains(CGWindowID($0)) },
                    "cachedFrameWindowIds": layoutCache[workspace]?.keys.map { Int($0) } ?? []]
        }
        let object: [String: Any] = ["revision": Int(revision),
                                     "consecutiveRefreshFailures": consecutiveRefreshFailures,
                                     "eventDriven": true,
                                     "subscriptionRunning": subscriptionProcess?.isRunning == true,
                                     "subscriptionFailureCount": subscriptionCircuit.failureCount,
                                     "monitoringEnabled": monitoringEnabled,
                                     "recoveryIntervalSeconds": 60,
                                     "focusedWorkspace": focusedWorkspace,
                                     "currentWorkspaceIsGrouped": Self.managedWorkspaces.contains(focusedWorkspace),
                                     "policy": "all-managed-workspaces-including-current",
                                     "managedWorkspaces": workspaceData]
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else { return }
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/AltTab Reborn")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent("AeroSpaceWorkspaceCards.json"), options: .atomic)
    }
}
