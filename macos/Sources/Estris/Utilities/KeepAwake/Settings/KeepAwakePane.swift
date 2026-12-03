import ServiceManagement
import SwiftUI

/// The Keep Awake settings pane: the on/off switch, how long for each power source, and what
/// it is doing now; how long Keep Awake on Lid Close lasts and whether its helper is allowed.
struct KeepAwakePane: View {
    @ObservedObject var settings: KeepAwakeSettings
    @ObservedObject var status: KeepAwakeStatus
    @ObservedObject var lidAwake: LidAwake

    var body: some View {
        VStack(spacing: 0) {
            UtilityHeader(
                title: SettingsPane.keepAwake.title,
                symbol: SettingsPane.keepAwake.symbol,
                summary: "Stops your Mac and its display from going to sleep.",
                isOn: $settings.isEnabled
            )

            Form {
                Section("Idle Time Before Sleep") {
                    picker("On power adapter", selection: $settings.onPower)
                        .resetMenu($settings.onPower, to: KeepAwakeSettings.defaultOnPower)
                    picker("On battery", selection: $settings.onBattery)
                        .resetMenu($settings.onBattery, to: KeepAwakeSettings.defaultOnBattery)
                    Toggle("Start the screen saver instead of sleeping", isOn: $settings.startsScreenSaver)
                        .resetMenu($settings.startsScreenSaver, to: KeepAwakeSettings.defaultStartsScreenSaver)
                }
                Section {
                    Picker("Keep awake for", selection: $settings.lidClose) {
                        ForEach(KeepAwakeDuration.lidCloseChoices) { duration in
                            Text(duration.title).tag(duration)
                        }
                    }
                    .resetMenu($settings.lidClose, to: KeepAwakeSettings.defaultLidClose)
                    LabeledContent("Background helper") {
                        HStack(spacing: 8) {
                            Text(helperText)
                                .foregroundStyle(.secondary)
                            if lidAwake.helperStatus != .enabled {
                                Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                            }
                        }
                    }
                } header: {
                    Text("Keep Awake on Lid Close")
                } footer: {
                    Text("Turn it on from the menu bar menu. Closing the lid then doesn't put your Mac to sleep until the time is up, and it sleeps then if the lid is still closed. It needs Estris's background helper, allowed once in Login Items.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if settings.isEnabled {
                    Section("Status") {
                        LabeledContent("Power source") {
                            Text(status.isOnBattery ? String(localized: "Battery") : String(localized: "Power adapter"))
                        }
                        // Refreshed every second while the pane is open, so the state follows
                        // what the Mac is doing and the countdown ticks.
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            VStack(spacing: 0) {
                                LabeledContent("State") {
                                    Text(stateText)
                                }
                                if let remaining = status.remaining {
                                    Divider().padding(.vertical, 8)
                                    LabeledContent("Sleeps in") {
                                        Text(countdownText(remaining))
                                            .monospacedDigit()
                                    }
                                }
                                if let endsAt = lidAwake.endsAt {
                                    Divider().padding(.vertical, 8)
                                    LabeledContent("Awake with the lid closed for") {
                                        Text(KeepAwakeStatus.countdown(max(0, endsAt.timeIntervalSinceNow)))
                                            .monospacedDigit()
                                    }
                                }
                            }
                        }
                    }
                }
                Section {
                    Button("Reset to Defaults") { settings.reset() }
                }
            }
            .formStyle(.grouped)
            .settingsPage()
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Approval changes in System Settings, so it is read again when the pane shows and
        // when Estris comes back to the front.
        .onAppear { lidAwake.refreshStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            lidAwake.refreshStatus()
        }
    }

    private var helperText: String {
        switch lidAwake.helperStatus {
        case .enabled: return String(localized: "Allowed")
        case .requiresApproval: return String(localized: "Waiting for approval")
        default: return String(localized: "Not set up yet")
        }
    }

    private func picker(_ title: LocalizedStringKey, selection: Binding<KeepAwakeDuration>) -> some View {
        Picker(title, selection: selection) {
            ForEach(KeepAwakeDuration.allCases) { duration in
                Text(duration.title).tag(duration)
            }
        }
    }

    /// Active while the Mac is being used (input within the last second, or another app keeping
    /// the display on), Inactive while counting down and once the time is up.
    private var stateText: String {
        switch status.state {
        case .off, .paused: return String(localized: "Not keeping awake")
        case .indefinitely: return String(localized: "Always on")
        case .idle: return String(localized: "Inactive, macOS sleep settings apply")
        case .active:
            if status.otherAppKeepsDisplayOn { return String(localized: "Active, an app keeps the display on") }
            return status.idleTime < Self.activeWindow ? String(localized: "Active") : String(localized: "Inactive")
        }
    }

    /// How recent input must be to count as being used right now.
    private static let activeWindow: TimeInterval = 1

    /// Whole seconds left, so it reads 0:00 during the last second; the full time while the
    /// Mac is being used.
    private func countdownText(_ remaining: TimeInterval) -> String {
        guard let limit = status.limit else { return "" }
        return KeepAwakeStatus.countdown(status.idleTime < Self.activeWindow ? limit : remaining.rounded(.down))
    }
}
