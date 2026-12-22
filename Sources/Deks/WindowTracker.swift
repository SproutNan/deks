import AppKit
import ApplicationServices
import CryptoKit
import Darwin
import Foundation

extension Notification.Name {
    static let windowOperationTelemetryChanged = Notification.Name(
        "windowOperationTelemetryChanged")
}

// MARK: - Private AX ↔ CG bridge
//
// `_AXUIElementGetWindow` is an undocumented but widely used symbol (Yabai,
// Amethyst, Rectangle all rely on it) that returns the CGWindowID for an
// AXUIElement. We need it because the public `AXWindowNumber` attribute
// uses a different number space than `kCGWindowNumber` from
// CGWindowListCopyWindowInfo, so matching AX windows to the CG window
// list without this function requires unreliable title/PID heuristics.
//
// Resolved via `@_silgen_name` so the linker binds to it directly at build
// time. An earlier version of this file used `dlsym`, which silently failed
// on every call (the macOS dlsym underscore-handling is subtle and our
// lookup was returning nil 100% of the time, sending every z-order capture
// through the title/PID fallback). `@_silgen_name` is how every other Swift
// window manager bridges this symbol and is guaranteed-correct.

@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(
    _ element: AXUIElement,
    _ windowID: UnsafeMutablePointer<CGWindowID>
) -> AXError

/// Returns the CGWindowID for an AX element, or nil if the lookup fails.
/// The returned value is stable for the lifetime of the window and matches
/// `kCGWindowNumber` from CGWindowListCopyWindowInfo.
func cgWindowIDForAXElement(_ element: AXUIElement) -> CGWindowID? {
    var id: CGWindowID = 0
    let err = _AXUIElementGetWindow(element, &id)
    return err == .success ? id : nil
}

@MainActor
class WindowTracker {
    static let shared = WindowTracker()
    private let singleInstanceBundleIDs: Set<String> = [
        "com.spotify.client"
    ]

    struct OperationTelemetry {
        var hideFailures: Int = 0
        var showFailures: Int = 0
        var focusFailures: Int = 0
        var lastFailureAt: Date?
        var lastFailureDetail: String?

        var totalFailures: Int {
            hideFailures + showFailures + focusFailures
        }
    }

    private(set) var operationTelemetry = OperationTelemetry()
    private var lastFailureBySignature: [String: Date] = [:]
    private let failureLogThrottleSeconds: TimeInterval = 4.0

    private func recordFailure(operation: String, detail: String) {
        let signature = "\(operation)|\(detail)"
        if let last = lastFailureBySignature[signature],
            Date().timeIntervalSince(last) < failureLogThrottleSeconds
        {
            return
        }
        lastFailureBySignature[signature] = Date()

        switch operation {
        case "hide":
            operationTelemetry.hideFailures += 1
        case "show":
            operationTelemetry.showFailures += 1
        case "focus":
            operationTelemetry.focusFailures += 1
        default:
            break
        }

        operationTelemetry.lastFailureAt = Date()
        operationTelemetry.lastFailureDetail = detail
        TelemetryManager.shared.record(
            event: "window_operation_failure",
            level: "warning",
            metadata: [
                "operation": operation,
                "detail": detail,
            ]
        )
        NotificationCenter.default.post(name: .windowOperationTelemetryChanged, object: nil)
    }

    func telemetrySummary() -> String {
        let t = operationTelemetry
        if t.totalFailures == 0 {
            return "窗口操作正常"
        }
        return
            "窗口操作失败 \(t.totalFailures) 次（隐藏 \(t.hideFailures) 次，显示 \(t.showFailures) 次，聚焦 \(t.focusFailures) 次）"
    }

    private func matches(
        ref: WindowRef,
        bundleID: String,
        title: String,
        windowIndex: Int,
        windowNumber: Int?
    ) -> Bool {
        guard ref.bundleID == bundleID else { return false }

        switch ref.matchRule {
        case .exactTitle(let storedTitle):
            return title == storedTitle
        case .titleContains(let fragment):
            guard !fragment.isEmpty else { return false }
            return title.localizedCaseInsensitiveContains(fragment)
        case .appOnly(let storedBundle):
            return storedBundle == bundleID
        case .windowIndex(let storedBundle, let storedIndex):
            return storedBundle == bundleID && storedIndex == windowIndex
        case .windowNumber(let storedBundle, let storedNumber):
            guard let windowNumber else { return false }
            return storedBundle == bundleID && storedNumber == windowNumber
        }
    }

    private func setBoolAttribute(_ element: AXUIElement, attribute: CFString, value: Bool) -> Bool
    {
        // Fast path: if attribute already equals the desired value, avoid a write and treat as success.
        if let current = boolAttributeValue(element, attribute: attribute), current == value {
            return true
        }

        let cfValue: CFTypeRef = (value ? kCFBooleanTrue : kCFBooleanFalse) as CFTypeRef
        let result = AXUIElementSetAttributeValue(element, attribute, cfValue)
        if result == .success {
            return true
        }

        // Some apps return transient AX errors even when state eventually applies.
        if let currentAfter = boolAttributeValue(element, attribute: attribute),
            currentAfter == value
        {
            return true
        }

        return false
    }

    private func boolAttributeValue(_ element: AXUIElement, attribute: CFString) -> Bool? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &ref) == .success else { return nil }
        if let number = ref as? NSNumber {
            return number.boolValue
        }
        return nil
    }

    private func stableWindowID(seed: String) -> UUID {
        let digest = SHA256.hash(data: Data(seed.utf8))
        let bytes = Array(digest.prefix(16))
        return UUID(
            uuid: (
                bytes[0], bytes[1], bytes[2], bytes[3],
                bytes[4], bytes[5], bytes[6], bytes[7],
                bytes[8], bytes[9], bytes[10], bytes[11],
                bytes[12], bytes[13], bytes[14], bytes[15]
            ))
    }

    struct SessionWindow {
        let id: UUID
        let axElement: AXUIElement
        let pid: pid_t
        let bundleID: String
        let appName: String
        let initialTitle: String
        let windowNumber: Int?
        /// Stable CGWindowID bridged from the AX element via
        /// `_AXUIElementGetWindow`. Used to produce reliable z-order matches
        /// against `CGWindowListCopyWindowInfo` results.
        let cgWindowID: CGWindowID?

        var wholeApp = false
        var nativeFullScreen: Bool {
            guard !wholeApp else { return false }
            var full: CFTypeRef?
            return AXUIElementCopyAttributeValue(axElement, "AXFullScreen" as CFString, &full) == .success
                && (full as? Bool == true)
        }
        var assignmentRule: WindowMatchRule {
            if wholeApp { return .appOnly(bundleID) }
            return windowNumber.map { .windowNumber(bundleID, $0) } ?? .exactTitle(currentTitle)
        }

        var currentTitle: String {
            if wholeApp { return "整个应用（未单独管理窗口）" }
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(axElement, kAXTitleAttribute as CFString, &ref)
                == .success
            {
                return (ref as? String) ?? initialTitle
            }
            return initialTitle
        }
    }

    var sessionWindows: [UUID: SessionWindow] = [:]

    // Only reuse a CG window number for the lifetime of this exact app process.
    // Keep the original window reference when a tab title changes between Deks launches.
    private static let liveKey = "deks.runningWindowRefs.v1"
    private var liveRefs = UserDefaults.standard.dictionary(forKey: liveKey) as? [String:String] ?? [:]

    private func identity(_ app: NSRunningApplication, _ number: CGWindowID) -> String? {
        guard let launch = app.launchDate, number != 0 else { return nil }
        return "\(app.processIdentifier)/\(launch.timeIntervalSince1970.bitPattern)/\(number)"
    }

    func rememberedRef(_ space: NativeSpace) -> UUID? {
        guard let number = space.window, let pid = space.pid,
              let app = NSRunningApplication(processIdentifier: pid),
              let key = identity(app, number), let value = liveRefs[key] else { return nil }
        return UUID(uuidString: value)
    }

    /// A native full-screen space can exist without any AX window.
    /// Keep a separate inventory so no code tries to minimize an app element.
    struct NativeRow {
        let id: UUID
        let bundle: String
        let appName: String
        let label: String
        let display: String
        let space: NativeSpace
        let identity: String
    }

    func nativeRows(in groups: [Workspace]) -> [UUID: NativeRow] {
        let assigned = groups.flatMap(\.assignedWindows)
        let managed = Set(assigned.filter(\.managesApplication).map(\.bundleID))
        let screens = DisplayBindings.shared.screens
        let external = screens.filter { !$0.builtIn }.sorted { $0.frame.midX < $1.frame.midX }
        let snapshot = SpaceSnapshot.read()
        var rows = [UUID: NativeRow]()
        for screen in screens {
            guard let display = snapshot[screen.id] else { continue }
            let prefix = external.count == 2 && !screen.builtIn
                ? (external.first == screen ? "左屏 " : "右屏 ") : ""
            let name = screen.builtIn ? "内建屏" : prefix + screen.name
            for (index, space) in display.spaces.enumerated() where space.type == 4 {
                guard let pid = space.pid, let wid = space.window,
                      let app = NSRunningApplication(processIdentifier: pid),
                      let bundle = app.bundleIdentifier, !managed.contains(bundle),
                      let key = identity(app, wid) else { continue }
                let session = sessionWindows.values.first { $0.pid == pid && $0.cgWindowID == wid }
                let id = session?.id ?? rememberedRef(space) ?? stableWindowID(seed: "native|" + key)
                let label = name + " · 全屏空间 " + String(index + 1)
                rows[id] = NativeRow(id: id, bundle: bundle, appName: app.localizedName ?? bundle,
                    label: label, display: screen.id, space: space, identity: key)
            }
        }
        return rows
    }

    func bindNativeRow(_ row: NativeRow, assigned: Bool) -> Bool {
        guard let pid = row.space.pid, let wid = row.space.window,
              let app = NSRunningApplication(processIdentifier: pid),
              identity(app, wid) == row.identity,
              SpaceSnapshot.read()[row.display]?.spaces.contains(row.space) == true else { return false }
        if assigned {
            liveRefs[row.identity] = row.id.uuidString
            DisplayBindings.shared.remember(row.id, screen: row.display)
        } else {
            liveRefs[row.identity] = nil
        }
        UserDefaults.standard.set(liveRefs, forKey: Self.liveKey)
        return true
    }

    private let compatibilityApps = Set(["com.tencent.ioa", "com.tencent.xinwechat", "com.tencent.qq"])
    private var lastDiscovery: [String: String] = [:]

    func applicationID(_ bundle: String) -> UUID {
        stableWindowID(seed: "whole-app|" + bundle)
    }

    // Include user-facing menu bar apps, but not nested helpers, system agents or Deks.
    func applicationCatalog() -> [String: NSRunningApplication] {
        var result = [String: NSRunningApplication]()
        for app in NSWorkspace.shared.runningApplications {
            guard !app.isTerminated, let url = app.bundleURL, url.pathExtension == "app",
                  let bundle = app.bundleIdentifier, !bundle.isEmpty,
                  bundle != Bundle.main.bundleIdentifier, bundle != "com.neelbansal.deks",
                  !bundle.hasPrefix("com.neelbansal.deks."), app.activationPolicy != .prohibited,
                  !url.path.contains("/Contents/"), !url.path.contains("/Library/CoreServices/") else { continue }
            if app.activationPolicy != .regular && !url.path.contains("/Applications/") { continue }
            if result[bundle] == nil || app.isActive { result[bundle] = app }
        }
        return result
    }

    func applicationWindows(_ bundle: String) -> [AXUIElement] {
        var windows = [AXUIElement]()
        for app in instances(bundle) {
            let element = AXUIElementCreateApplication(app.processIdentifier)
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success {
                windows += value as? [AXUIElement] ?? []
            }
            for key in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
                guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success,
                      let item = value, CFGetTypeID(item) == AXUIElementGetTypeID() else { continue }
                let win = item as! AXUIElement
                if !windows.contains(where: { CFEqual($0, win) }) { windows.append(win) }
            }
        }
        return windows
    }

    func instances(_ bundle: String) -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundle).filter {
            !$0.isTerminated && $0.activationPolicy != .prohibited
        }
    }

    func synchronizeSession(workspaces: [Workspace]) {
        let assigned = workspaces.flatMap(\.assignedWindows)
        let whole = assigned.filter(\.managesApplication)
        let assignedIDs = Set(assigned.map(\.id))
        var nextRefs = liveRefs.filter { _, value in
            UUID(uuidString: value).map(assignedIDs.contains) == true
        }
        let nativeSpaces = SpaceSnapshot.read().values.flatMap(\.spaces).filter { $0.type == 4 }
        let reserved = Set(nativeSpaces.compactMap { rememberedRef($0) })
        let managed = Set(whole.map(\.bundleID))
        let runningApps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !managed.contains($0.bundleIdentifier ?? "")
        }
        var activeElements = [AXUIElement]()
        var proxyIDs = Set<UUID>()
        var failedPIDs = Set<pid_t>()
        var titleOccurrences: [String: Int] = [:]

        if !whole.isEmpty {
            let catalog = applicationCatalog()
            for ref in whole {
                guard let app = catalog[ref.bundleID] else { continue }
                let pid = app.processIdentifier
                proxyIDs.insert(ref.id)
                sessionWindows[ref.id] = SessionWindow(id: ref.id, axElement: AXUIElementCreateApplication(pid),
                    pid: pid, bundleID: ref.bundleID, appName: app.localizedName ?? ref.bundleID,
                    initialTitle: "", windowNumber: nil, cgWindowID: nil, wholeApp: true)
            }
        }
        for app in runningApps {
            let pid = app.processIdentifier
            let appElement = AXUIElementCreateApplication(pid)

            let bundleID = app.bundleIdentifier ?? ""
            let appName = app.localizedName ?? bundleID
            let compatible = compatibilityApps.contains(bundleID.lowercased())
            var windowsRef: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(
                appElement, kAXWindowsAttribute as CFString, &windowsRef)
            var axWindows = windowsRef as? [AXUIElement] ?? []
            let listedCount = axWindows.count
            var direct = [AXUIElement]()
            if compatible {
                for key in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
                    var value: CFTypeRef?
                    guard AXUIElementCopyAttributeValue(appElement, key as CFString, &value) == .success,
                          let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { continue }
                    let element = value as! AXUIElement
                    direct.append(element)
                    if !axWindows.contains(where: { CFEqual($0, element) }) { axWindows.append(element) }
                }
            }
            if result != .success && axWindows.isEmpty {
                failedPIDs.insert(pid)
                if !compatible || sessionWindows.values.contains(where: { $0.pid == pid && !$0.wholeApp }) {
                    continue
                }
            }
            // Some apps temporarily omit minimized windows from AXWindows.
            if compatible {
                for known in sessionWindows.values where known.pid == pid && !known.wholeApp {
                    if !axWindows.contains(where: { CFEqual($0, known.axElement) }),
                       boolAttributeValue(known.axElement, attribute: kAXMinimizedAttribute as CFString) == true {
                        axWindows.append(known.axElement)
                    }
                }
            }
            let start = activeElements.count
            for (appWindowIndex, window) in axWindows.enumerated() {
                if sessionWindows.values.contains(where: { !$0.wholeApp && CFEqual($0.axElement, window) }) {
                    activeElements.append(window)
                    continue
                }

                var titleRef: CFTypeRef?
                _ = AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleRef)
                let title = titleRef as? String ?? ""

                var windowNumberRef: CFTypeRef?
                let windowNumberResult = AXUIElementCopyAttributeValue(
                    window,
                    "AXWindowNumber" as CFString,
                    &windowNumberRef
                )
                let windowNumber: Int?
                if windowNumberResult == .success,
                    let number = windowNumberRef as? NSNumber
                {
                    windowNumber = number.intValue
                } else {
                    windowNumber = nil
                }

                // Finder exposes a desktop pseudo-window with no title that cannot be restored like
                // a standard user window. Ignore it to prevent noisy restore failures.
                if bundleID == "com.apple.finder"
                    && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    continue
                }

                // Filter out fake "ghost" accessibility elements (like Spotify's invisible background client workers)
                // Real visible macOS windows always have measurable standard geometric screen dimensions
                var sizeRef: CFTypeRef?
                var size = CGSize.zero
                if AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
                   let sizeRef, CFGetTypeID(sizeRef) == AXValueGetTypeID() {
                    AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
                }
                let directWindow = direct.contains { CFEqual($0, window) }
                guard (size.width > 50 && size.height > 50) || directWindow else { continue }
                activeElements.append(window)

                let liveNumber = cgWindowIDForAXElement(window)
                // A native Space transition can replace the AX wrapper while
                // preserving the same process and WindowServer window number.
                var matchedID = liveNumber.flatMap { number in
                    sessionWindows.first { $0.value.pid == pid && $0.value.cgWindowID == number }?.key
                }
                if matchedID == nil, let number = liveNumber, let key = identity(app, number),
                   let value = liveRefs[key], let id = UUID(uuidString: value),
                   sessionWindows[id] == nil, assigned.contains(where: { $0.id == id && $0.bundleID == bundleID }) {
                    matchedID = id
                }
                for ws in workspaces where matchedID == nil {
                    if let ref = ws.assignedWindows.first(where: {
                        !reserved.contains($0.id) && sessionWindows[$0.id] == nil && matches(
                            ref: $0,
                            bundleID: bundleID,
                            title: title,
                            windowIndex: appWindowIndex,
                            windowNumber: windowNumber
                        )
                    }) {
                        if sessionWindows[ref.id] == nil {
                            matchedID = ref.id
                            break
                        }
                    }
                }

                // Fallback for single-instance apps whose window title/number can drift
                // across restart (Spotify). If exactly one unbound ref exists for this app,
                // rebind this live window to that saved ref id.
                if matchedID == nil,
                    singleInstanceBundleIDs.contains(bundleID)
                {
                    let candidates = workspaces
                        .flatMap { $0.assignedWindows }
                        .filter { $0.bundleID == bundleID && sessionWindows[$0.id] == nil }

                    if candidates.count == 1 {
                        matchedID = candidates[0].id
                    }
                }

                if matchedID == nil, let number = liveNumber,
                   nativeSpaces.contains(where: { $0.pid == pid && $0.window == number }),
                   let key = identity(app, number) {
                    matchedID = stableWindowID(seed: "native|" + key)
                }
                let id: UUID
                if let existing = matchedID {
                    id = existing
                } else {
                    let baseSeed: String
                    if let windowNumber {
                        baseSeed = "\(bundleID)|windowNumber:\(windowNumber)"
                    } else {
                        let titleKey = "\(bundleID)|\(title)"
                        let occurrence = (titleOccurrences[titleKey] ?? 0) + 1
                        titleOccurrences[titleKey] = occurrence
                        baseSeed = "\(bundleID)|\(title)|\(occurrence)"
                    }

                    var candidate = stableWindowID(seed: baseSeed)
                    var salt = 1

                    while sessionWindows[candidate] != nil {
                        let saltedSeed = "\(baseSeed)|\(salt)"
                        candidate = stableWindowID(seed: saltedSeed)
                        salt += 1
                    }

                    id = candidate
                }

                sessionWindows[id] = SessionWindow(
                    id: id,
                    axElement: window,
                    pid: pid,
                    bundleID: bundleID,
                    appName: appName,
                    initialTitle: title,
                    windowNumber: windowNumber,
                    cgWindowID: liveNumber
                )
            }
            if compatible {
                let count = activeElements.count - start
                if count == 0 {
                    let id = applicationID(bundleID)
                    proxyIDs.insert(id)
                    sessionWindows[id] = SessionWindow(id: id, axElement: appElement, pid: pid,
                        bundleID: bundleID, appName: appName, initialTitle: "", windowNumber: nil,
                        cgWindowID: nil, wholeApp: true)
                }
                let summary = "\(listedCount)/\(direct.count)/\(count)"
                if lastDiscovery[bundleID] != summary {
                    lastDiscovery[bundleID] = summary
                    TelemetryManager.shared.record(event: "window_discovery", metadata: [
                        "bundle": bundleID, "listed_direct_tracked": summary,
                        "mode": count == 0 ? "application" : "windows"])
                }
            }
        }

        // macOS may omit a full-screen AX window while another Space is active.
        let fullIDs = Set(nativeSpaces.compactMap(\.window))
        let deadKeys: [UUID] = sessionWindows.compactMap { key, win in
            if win.wholeApp { return proxyIDs.contains(key) ? nil : key }
            if failedPIDs.contains(win.pid) { return nil }
            if let wid = win.cgWindowID, fullIDs.contains(wid) { return nil }
            return activeElements.contains(where: { CFEqual(win.axElement, $0) }) ? nil : key
        }
        for k in deadKeys { sessionWindows.removeValue(forKey: k) }
        for window in sessionWindows.values where assignedIDs.contains(window.id) {
            guard let number = window.cgWindowID,
                  let app = runningApps.first(where: { $0.processIdentifier == window.pid }),
                  let key = identity(app, number) else { continue }
            if nextRefs[key] != window.id.uuidString {
                nextRefs = nextRefs.filter { $0.value != window.id.uuidString }
                nextRefs[key] = window.id.uuidString
            }
        }
        if liveRefs != nextRefs {
            liveRefs = nextRefs
            UserDefaults.standard.set(nextRefs, forKey: Self.liveKey)
        }
    }

    func discoverWindows() -> [TrackedWindow] {
        return sessionWindows.values.map {
            TrackedWindow(
                id: $0.id, windowID: 0, ownerPID: $0.pid, bundleID: $0.bundleID,
                title: $0.currentTitle, appName: $0.appName, isOnScreen: true)
        }
    }

    @discardableResult
    func hideSessionWindow(_ sessionWin: SessionWindow) -> Bool {
        if sessionWin.wholeApp {
            let apps = instances(sessionWin.bundleID)
            let results = apps.map { $0.isHidden || $0.hide() }
            return !results.isEmpty && !results.contains(false)
        }
        if sessionWin.nativeFullScreen { return true }
        let success = setBoolAttribute(
            sessionWin.axElement,
            attribute: kAXMinimizedAttribute as CFString,
            value: true
        )
        if !success {
            recordFailure(
                operation: "hide", detail: "\(sessionWin.bundleID) / \(sessionWin.currentTitle)")
        }
        return success
    }

    @discardableResult
    func showSessionWindow(_ sessionWin: SessionWindow) -> Bool {
        if sessionWin.wholeApp {
            let apps = instances(sessionWin.bundleID)
            let results = apps.map { !$0.isHidden || $0.unhide() }
            return !results.isEmpty && !results.contains(false)
        }
        if sessionWin.nativeFullScreen { return true }
        let success = setBoolAttribute(
            sessionWin.axElement,
            attribute: kAXMinimizedAttribute as CFString,
            value: false
        )
        if !success {
            recordFailure(
                operation: "show", detail: "\(sessionWin.bundleID) / \(sessionWin.currentTitle)")
        }
        return success
    }

    /// Raise a window to the top of its app's stacking order without
    /// touching kAXMain/kAXFocused. Used by workspace restore to rebuild the
    /// z-order back-to-front: calling this for every window in reverse order
    /// produces a deterministic final stack regardless of unminimize animation
    /// timing.
    @discardableResult
    func raiseSessionWindow(_ sessionWin: SessionWindow) -> Bool {
        if sessionWin.wholeApp {
            return NSRunningApplication(processIdentifier: sessionWin.pid) != nil
        }
        let status = AXUIElementPerformAction(
            sessionWin.axElement,
            kAXRaiseAction as CFString
        )
        let success = status == .success
        if !success {
            recordFailure(
                operation: "raise",
                detail: "\(sessionWin.bundleID) / \(sessionWin.currentTitle) [status=\(status.rawValue)]"
            )
        }
        return success
    }

    @discardableResult
    func focusAndRaiseSessionWindow(_ sessionWin: SessionWindow) -> Bool {
        if sessionWin.wholeApp {
            guard let app = NSRunningApplication(processIdentifier: sessionWin.pid) else { return false }
            return app.activate(options: [])
        }
        let mainSet = setBoolAttribute(
            sessionWin.axElement,
            attribute: kAXMainAttribute as CFString,
            value: true
        )
        let focusedSet = setBoolAttribute(
            sessionWin.axElement,
            attribute: kAXFocusedAttribute as CFString,
            value: true
        )
        let raised =
            AXUIElementPerformAction(sessionWin.axElement, kAXRaiseAction as CFString) == .success
        // Some apps refuse kAXMain/kAXFocused writes but still raise correctly.
        let success = raised || (mainSet && focusedSet)
        if !success {
            let detail =
                "\(sessionWin.bundleID) / \(sessionWin.currentTitle) [main=\(mainSet), focus=\(focusedSet), raise=\(raised)]"
            recordFailure(operation: "focus", detail: detail)
        }
        return success
    }

    func getFrontmostSessionWindow() -> SessionWindow? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            return nil
        }
        if let proxy = sessionWindows.values.first(where: { $0.wholeApp && ($0.pid == pid || $0.bundleID == NSWorkspace.shared.frontmostApplication?.bundleIdentifier) }) { return proxy }
        let appElement = AXUIElementCreateApplication(pid)
        var winRef: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(
                appElement, kAXFocusedWindowAttribute as CFString, &winRef
            ) == .success,
            let value = winRef, CFGetTypeID(value) == AXUIElementGetTypeID()
        else {
            return nil
        }
        let focusedWin = value as! AXUIElement
        return sessionWindows.values.first(where: { CFEqual($0.axElement, focusedWin) })
    }
}
