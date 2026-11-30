import AppKit

/// Which desktop (Space) a window is on, and going there. macOS has no public API for either;
/// the window server's own calls are looked up at run time, and everything falls back to plain
/// app activation when they're missing.
enum Spaces {
    private typealias Connection = UInt32

    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
    }

    private static let connection: Connection = {
        guard let symbol = symbol("CGSMainConnectionID") else { return 0 }
        return unsafeBitCast(symbol, to: (@convention(c) () -> Connection).self)()
    }()

    private static let copySpacesForWindows: (@convention(c) (Connection, Int32, CFArray) -> Unmanaged<CFArray>?)? = {
        guard let symbol = symbol("CGSCopySpacesForWindows") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (Connection, Int32, CFArray) -> Unmanaged<CFArray>?).self)
    }()

    private static let copyManagedDisplaySpaces: (@convention(c) (Connection) -> Unmanaged<CFArray>?)? = {
        guard let symbol = symbol("CGSCopyManagedDisplaySpaces") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (Connection) -> Unmanaged<CFArray>?).self)
    }()

    /// The desktops a window is on.
    static func spaces(of window: CGWindowID) -> [UInt64] {
        guard connection != 0, let copySpacesForWindows,
              let list = copySpacesForWindows(connection, 0x7, [NSNumber(value: window)] as CFArray)?.takeRetainedValue() as? [NSNumber]
        else { return [] }
        return list.map(\.uint64Value)
    }

    /// Each display's desktops, left to right, and the one it shows.
    static func displays() -> [(spaces: [UInt64], current: UInt64?)] {
        guard connection != 0, let copyManagedDisplaySpaces,
              let list = copyManagedDisplaySpaces(connection)?.takeRetainedValue() as? [[String: Any]]
        else { return [] }
        return list.map { display in
            let spaces = (display["Spaces"] as? [[String: Any]] ?? []).compactMap { ($0["id64"] as? NSNumber)?.uint64Value }
            let current = ((display["Current Space"] as? [String: Any])?["id64"] as? NSNumber)?.uint64Value
            return (spaces, current)
        }
    }

    static var visible: Set<UInt64> {
        Set(displays().compactMap(\.current))
    }

    /// On a desktop, but none that is showing.
    static func isOnHiddenSpace(_ window: CGWindowID) -> Bool {
        let spaces = spaces(of: window)
        let visible = visible
        return !spaces.isEmpty && !visible.isEmpty && spaces.allSatisfy { !visible.contains($0) }
    }

    /// How many desktops to the right (positive) or left the window's is from the one showing
    /// on its display; nil when it can't be told.
    static func steps(to window: CGWindowID) -> Int? {
        guard let target = spaces(of: window).first else { return nil }
        for display in displays() {
            guard let targetIndex = display.spaces.firstIndex(of: target),
                  let current = display.current,
                  let currentIndex = display.spaces.firstIndex(of: current)
            else { continue }
            return targetIndex - currentIndex
        }
        return nil
    }

    // MARK: The user's "Move left/right a space" shortcuts

    /// Presses the shortcut set in System Settings > Keyboard > Shortcuts > Mission Control,
    /// as the user would. False when it's turned off or can't be read.
    @discardableResult
    static func pressMove(right: Bool) -> Bool {
        guard let shortcut = SystemShortcuts.shortcut(right ? SystemShortcuts.moveRightASpace : SystemShortcuts.moveLeftASpace),
              let down = CGEvent(keyboardEventSource: nil, virtualKey: shortcut.keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: shortcut.keyCode, keyDown: false)
        else { return false }
        down.flags = shortcut.flags
        up.flags = shortcut.flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }
}

/// Goes to the desktop a window is on, then brings the window forward: activating the app
/// first (macOS travels there by itself when the app has no window on the desktop showing),
/// then pressing the user's "Move left/right a space" shortcut one desktop at a time, checking
/// after each that the desktop changed.
@available(macOS 14, *)
@MainActor
final class SpaceTrip {
    private static var current: SpaceTrip?
    /// A desktop switch is reported once its animation ends.
    private static let arrivalTimeout: TimeInterval = 1.2

    private let window: CGWindowID
    private let app: NSRunningApplication
    private let arrived: () -> Void
    private var pressesLeft = 16
    private var isCancelled = false

    static func go(to window: CGWindowID, of app: NSRunningApplication, then arrived: @escaping () -> Void) {
        current?.isCancelled = true
        let trip = SpaceTrip(window: window, app: app, arrived: arrived)
        current = trip
        trip.start()
    }

    private init(window: CGWindowID, app: NSRunningApplication, arrived: @escaping () -> Void) {
        self.window = window
        self.app = app
        self.arrived = arrived
    }

    private func start() {
        app.unhide()
        let hasWindowHere = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
            .contains { $0[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier && $0[kCGWindowLayer as String] as? Int == 0 }
        if hasWindowHere {
            app.activate()
            step()
        } else {
            // macOS goes to a desktop where the app has windows.
            app.activate(options: [.activateAllWindows])
            wait(from: Spaces.visible) { [weak self] moved in
                guard let self else { return }
                if !Spaces.isOnHiddenSpace(self.window) { self.finish() } else { self.step() }
                _ = moved
            }
        }
    }

    /// One press toward the window's desktop.
    private func step() {
        guard !isCancelled else { return }
        guard Spaces.isOnHiddenSpace(window) else { return finish() }
        guard pressesLeft > 0, let steps = Spaces.steps(to: window), steps != 0,
              Spaces.pressMove(right: steps > 0)
        else { return finish() }
        pressesLeft -= 1
        wait(from: Spaces.visible) { [weak self] moved in
            // A press that changed nothing: the shortcut went elsewhere; stop.
            if moved { self?.step() } else { self?.finish() }
        }
    }

    /// Calls back once the desktop showing changes, or after the time a switch takes.
    private func wait(from before: Set<UInt64>, deadline: Date? = nil, then done: @escaping (Bool) -> Void) {
        let deadline = deadline ?? Date().addingTimeInterval(Self.arrivalTimeout)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isCancelled else { return }
                if Spaces.visible != before { return done(true) }
                if Date() > deadline { return done(false) }
                self.wait(from: before, deadline: deadline, then: done)
            }
        }
    }

    /// Accessibility describes the window shortly after its desktop shows; a few tries cover it.
    private func finish() {
        guard !isCancelled else { return }
        for delay in [0.15, 0.45, 0.9] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.isCancelled else { return }
                    self.arrived()
                }
            }
        }
        if Self.current === self { Self.current = nil }
    }
}

/// Keeps an automatically hidden Dock showing while the preview is open, by turning autohide
/// off for that time (CoreDock, looked up at run time). A marker saved first puts it back at
/// the next launch should Estris quit before it could.
///
/// Turning autohide off shrinks the screen's visible area, and some windows get fitted into
/// it (Ghostty clamps its windows on every screen change, a while later), never growing back
/// once autohide is on again. So the normal windows' frames are noted first and put back a
/// few times after the hold begins and after it ends, as the fitting can land after a short
/// hold is already over. Frames noted stay until things settle, so a hold starting again
/// right away doesn't take a fitted frame for the window's own.
@MainActor
enum DockHold {
    private static let restoreKey = "dockPreviewRestoreAutohide"
    /// When, after autohide is turned off or on, to put back windows fitted around the Dock.
    private static let restoreDelays: [TimeInterval] = [0.3, 0.8]
    private static let settleDelays: [TimeInterval] = [0.3, 0.8, 1.5]

    private static let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices", RTLD_LAZY)
    private static let getAutohide: (@convention(c) () -> UInt8)? = handle.flatMap { dlsym($0, "CoreDockGetAutoHideEnabled") }
        .map { unsafeBitCast($0, to: (@convention(c) () -> UInt8).self) }
    private static let setAutohide: (@convention(c) (UInt8) -> Void)? = handle.flatMap { dlsym($0, "CoreDockSetAutoHideEnabled") }
        .map { unsafeBitCast($0, to: (@convention(c) (UInt8) -> Void).self) }

    /// Other apps' normal windows on screen before the Dock was held, by window server number,
    /// in the window server's coordinates (top left origin). Kept until things settle after
    /// the last hold ends.
    private static var savedFrames: [CGWindowID: (pid: pid_t, frame: CGRect)] = [:]
    /// Bumped on every begin and end, so a settle scheduled before a newer hold or end doesn't
    /// forget the frames.
    private static var generation = 0

    static var isHolding: Bool { UserDefaults.standard.bool(forKey: restoreKey) }

    /// Only when the Dock hides itself.
    static func begin() {
        guard !isHolding, let getAutohide, let setAutohide, getAutohide() != 0 else { return }
        // Frames still noted from a hold that just ended are the windows' own: they win.
        savedFrames = normalWindows().merging(savedFrames) { _, earlier in earlier }
        generation += 1
        UserDefaults.standard.set(true, forKey: restoreKey)
        setAutohide(0)
        scheduleRestores(after: restoreDelays, forgettingAtEnd: false)
    }

    static func end() {
        guard isHolding, let setAutohide else { return }
        generation += 1
        setAutohide(1)
        UserDefaults.standard.removeObject(forKey: restoreKey)
        restoreFrames()
        scheduleRestores(after: settleDelays, forgettingAtEnd: true)
    }

    /// Restores at each delay; with `forgettingAtEnd`, the noted frames are dropped after the
    /// last one, unless a hold or end came since.
    private static func scheduleRestores(after delays: [TimeInterval], forgettingAtEnd: Bool) {
        let scheduled = generation
        for (index, delay) in delays.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated {
                    restoreFrames()
                    if forgettingAtEnd, index == delays.count - 1, generation == scheduled, !isHolding {
                        savedFrames = [:]
                    }
                }
            }
        }
    }

    private static func normalWindows() -> [CGWindowID: (pid: pid_t, frame: CGRect)] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var windows: [CGWindowID: (pid: pid_t, frame: CGRect)] = [:]
        for info in list {
            guard (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let number = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  pid != getpid(),
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { continue }
            windows[number] = (pid, frame)
        }
        return windows
    }

    /// Puts back the windows macOS has moved or resized since the hold began.
    private static func restoreFrames() {
        guard !savedFrames.isEmpty else { return }
        let current = normalWindows()
        for (number, saved) in savedFrames {
            guard let now = current[number]?.frame, !isSame(now, saved.frame) else { continue }
            AXWindow.of(pid: saved.pid, number: number, frame: AXWindow.appKitRect(now))?
                .setFrame(AXWindow.appKitRect(saved.frame))
        }
    }

    private static func isSame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1 && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
    }
}
