import AppKit
import EstrisPowerShared
import ServiceManagement

/// Keep Awake on Lid Close: for a chosen time, closing the lid doesn't put the Mac to sleep.
/// Off at every launch; turned on from the menu bar menu. Done by Estris's power helper, a
/// launchd daemon running as root (`pmset disablesleep` needs it), registered with
/// SMAppService and approved once in System Settings > Login Items. The helper turns it off
/// when the time runs out, when asked, or when Estris quits or crashes, and puts the Mac to
/// sleep then if the lid is closed.
@MainActor
final class LidAwake: ObservableObject {
    /// When it turns off by itself; nil while off.
    @Published private(set) var endsAt: Date?
    /// Whether the helper is approved, for the pane and the menu.
    @Published private(set) var helperStatus: SMAppService.Status

    private let service = SMAppService.daemon(plistName: PowerHelper.plistName)
    private let appLog: AppLog
    private var connection: NSXPCConnection?
    private var timer: Timer?

    var isOn: Bool { endsAt != nil }

    init(log: AppLog) {
        appLog = log
        helperStatus = service.status
    }

    /// Reads the helper's approval again, as it changes in System Settings.
    func refreshStatus() {
        helperStatus = service.status
    }

    /// Keeps the Mac awake with the lid closed for `seconds`. Registers the helper the first
    /// time; until it is approved, opens Login Items in System Settings instead.
    func turnOn(for seconds: TimeInterval) {
        refreshStatus()
        if helperStatus != .enabled {
            do {
                try service.register()
            } catch {
                log("can't register the helper: \(error.localizedDescription)")
            }
            refreshStatus()
        }
        guard helperStatus == .enabled else {
            log("helper not approved (status \(helperStatus.rawValue)), opening Login Items")
            SMAppService.openSystemSettingsLoginItems()
            return
        }
        helper()?.keepAwakeOnLidClose(seconds: seconds) { [weak self] done in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.didTurnOn(done, seconds: seconds) }
            }
        }
    }

    /// Lets the lid put the Mac to sleep again.
    func turnOff() {
        guard isOn else { return }
        ended()
        helper()?.stopKeepingAwakeOnLidClose { _ in }
        log("turned off")
    }

    /// Estris is quitting: the helper sees the connection go and turns it off.
    func stop() {
        connection?.invalidate()
        connection = nil
    }

    private func didTurnOn(_ done: Bool, seconds: TimeInterval) {
        guard done else {
            log("the helper couldn't keep the Mac awake with the lid closed")
            return
        }
        log("keeping awake with the lid closed for \(Int(seconds)) s")
        endsAt = Date().addingTimeInterval(seconds)
        timer?.invalidate()
        // The helper turns it off too, and puts the Mac to sleep if the lid is closed.
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.log("time is up")
                self?.ended()
            }
        }
    }

    private func ended() {
        timer?.invalidate()
        timer = nil
        endsAt = nil
    }

    /// The helper, connected once and kept while Estris runs, so the helper can tell when
    /// Estris goes away.
    private func helper() -> PowerHelperProtocol? {
        if connection == nil {
            let connection = NSXPCConnection(machServiceName: PowerHelper.identifier, options: .privileged)
            connection.setCodeSigningRequirement(PowerHelper.requirement(forPeer: PowerHelper.identifier))
            connection.remoteObjectInterface = NSXPCInterface(with: PowerHelperProtocol.self)
            connection.invalidationHandler = { [weak self] in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.connectionEnded() }
                }
            }
            connection.resume()
            self.connection = connection
        }
        return connection?.remoteObjectProxyWithErrorHandler { [weak self] error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.log("can't reach the helper: \(error.localizedDescription)") }
            }
        } as? PowerHelperProtocol
    }

    /// The helper went away, and turned it off as it went.
    private func connectionEnded() {
        connection = nil
        if isOn { log("helper connection ended") }
        ended()
    }

    private func log(_ message: String) {
        appLog.record(message, source: "Keep Awake")
    }
}
