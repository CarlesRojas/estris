import EstrisPowerShared
import Foundation
import IOKit

// Estris's power helper: a launchd daemon running as root, registered by the app with
// SMAppService and approved once in System Settings > Login Items. It keeps the Mac awake
// with the lid closed (`pmset disablesleep 1`) for as long as Estris asks, and turns that off
// again when the time runs out, when Estris asks, and when Estris goes away (quits or crashes):
// the setting outlives processes and restarts, and a Mac left awake in a bag gets hot. It runs
// at load to turn it off after a restart, and quits once nobody is connected; launchd opens it
// again when Estris connects.

/// The lid setting, changed one call at a time on its own queue.
final class LidSleep {
    static let shared = LidSleep()

    let queue = DispatchQueue(label: "\(PowerHelper.identifier).lid")
    private var endTimer: DispatchSourceTimer?
    /// The connection that turned it on: when it goes away, so does the setting.
    private var owner: ObjectIdentifier?
    private var connections = 0

    func connected() {
        queue.sync { connections += 1 }
    }

    /// A connection went away: stop if it was the one that turned it on, and quit once nobody
    /// is left, so an updated helper is the one launchd opens next.
    func disconnected(_ connection: ObjectIdentifier) {
        queue.async { [self] in
            connections -= 1
            if owner == connection { stop() }
            if connections <= 0 && owner == nil {
                NSLog("no connections left, quitting")
                exit(0)
            }
        }
    }

    func keepAwake(seconds: Double, for connection: ObjectIdentifier) -> Bool {
        queue.sync {
            guard seconds > 0, Self.pmset(["-a", "disablesleep", "1"]) else { return false }
            owner = connection
            endTimer?.cancel()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + seconds)
            timer.setEventHandler { [weak self] in
                NSLog("time is up")
                self?.stop()
            }
            timer.resume()
            endTimer = timer
            NSLog("keeping awake with the lid closed for \(Int(seconds)) s")
            return true
        }
    }

    func stopFromClient() -> Bool {
        queue.sync { stop() }
    }

    /// Lets the lid put the Mac to sleep again, and puts it to sleep now if the lid is closed.
    /// Call on `queue`.
    @discardableResult
    func stop() -> Bool {
        endTimer?.cancel()
        endTimer = nil
        let wasOn = owner != nil
        owner = nil
        let done = Self.pmset(["-a", "disablesleep", "0"])
        if wasOn {
            NSLog("lid sleep back on")
            if Self.lidIsClosed {
                NSLog("lid closed, sleeping")
                Self.pmset(["sleepnow"])
            }
        }
        return done
    }

    /// Whether the lid is closed (the clamshell state on the power management root).
    static var lidIsClosed: Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
        return (value as? Bool) ?? false
    }

    @discardableResult
    static func pmset(_ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = arguments
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            NSLog("can't run pmset \(arguments.joined(separator: " ")): \(error.localizedDescription)")
            return false
        }
        if process.terminationStatus != 0 {
            NSLog("pmset \(arguments.joined(separator: " ")) failed (\(process.terminationStatus))")
        }
        return process.terminationStatus == 0
    }
}

/// What one connection from Estris can call.
final class HelperService: NSObject, PowerHelperProtocol {
    private let connection: ObjectIdentifier

    init(connection: ObjectIdentifier) {
        self.connection = connection
    }

    func keepAwakeOnLidClose(seconds: Double, reply: @escaping (Bool) -> Void) {
        reply(LidSleep.shared.keepAwake(seconds: seconds, for: connection))
    }

    func stopKeepingAwakeOnLidClose(reply: @escaping (Bool) -> Void) {
        reply(LidSleep.shared.stopFromClient())
    }
}

/// Accepts connections only from Estris, signed by the same team as the helper.
final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let requirement = PowerHelper.requirement(forPeer: PowerHelper.appIdentifier)

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.setCodeSigningRequirement(requirement)
        let id = ObjectIdentifier(connection)
        connection.exportedInterface = NSXPCInterface(with: PowerHelperProtocol.self)
        connection.exportedObject = HelperService(connection: id)
        connection.invalidationHandler = { LidSleep.shared.disconnected(id) }
        LidSleep.shared.connected()
        connection.resume()
        return true
    }
}

// Whatever was left on (a crash, a restart) goes back to normal before anything else.
LidSleep.shared.queue.sync { _ = LidSleep.pmset(["-a", "disablesleep", "0"]) }

let delegate = ListenerDelegate()
let listener = NSXPCListener(machServiceName: PowerHelper.identifier)
listener.delegate = delegate
listener.resume()

// Opened at load with nobody asking: quit after a while if still nobody has connected.
LidSleep.shared.queue.asyncAfter(deadline: .now() + 30) {
    LidSleep.shared.disconnected(ObjectIdentifier(listener))
}
LidSleep.shared.connected()

dispatchMain()
