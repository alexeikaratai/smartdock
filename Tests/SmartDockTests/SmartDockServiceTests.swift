import Foundation
import Testing

@testable import SmartDockCore

@Suite("Service orchestration")
@MainActor
struct SmartDockServiceTests {

    // MARK: - Fixture

    /// Everything one test needs, with its own preferences domain.
    ///
    /// Replaces the old `setUp`, which wiped every `com.smartdock.*` key out of
    /// `UserDefaults.standard` — safe only because the suite was forbidden from
    /// running in parallel. Each test now owns its store instead.
    @MainActor
    private struct Fixture {
        let scratch = ScratchPreferences()
        let monitor = MockDisplayMonitor()
        let dock = MockDockController()
        let delegate = MockServiceDelegate()
        let service: SmartDockService

        var prefs: UserPreferences { scratch.prefs }

        init(externalCount: Int = 0) {
            // The starting profiles every test assumes: Dock visible with a
            // monitor attached, hidden on the laptop screen alone.
            scratch.prefs.externalConfig = DockConfiguration(autohide: false)
            scratch.prefs.builtinConfig = DockConfiguration(autohide: true)
            scratch.prefs.syncFromSystemEnabled = true

            monitor.mockExternalCount = externalCount
            service = SmartDockService(
                displayMonitor: monitor, dockController: dock, prefs: scratch.prefs)
            service.delegate = delegate
        }
    }

    /// Main-actor box for the notification observer — a `@Sendable` closure cannot
    /// mutate a captured `var`, and the service only ever posts from the main actor.
    @MainActor
    private final class ProfileLog {
        private(set) var profiles: [DockProfile] = []
        func record(_ profile: DockProfile) { profiles.append(profile) }
    }

    // MARK: - Forcing a Profile

    /// The regression this method exists for.
    ///
    /// `applyProfile` used to be "apply the config, then `refresh()`", and `refresh()`
    /// re-derives the profile from the displays — so forcing built-in while a monitor
    /// was connected applied it and undid it in the same call. Hotkeys, `smartdock://`
    /// URLs and AppleScript were all affected, and forcing is only ever useful in
    /// exactly this situation.
    @Test func forcingBuiltinSurvivesWhileAnExternalDisplayIsConnected() throws {
        let f = Fixture(externalCount: 1)
        f.service.start()
        #expect(!(try #require(f.dock.lastAppliedConfig).autohide), "external profile applies on start")

        f.service.applyProfile(.builtin)

        #expect(
            try #require(f.dock.lastAppliedConfig).autohide,
            "Built-in profile was requested explicitly and must not be overridden by the display state")
        #expect(f.service.currentConfig.autohide, "currentConfig must reflect what is actually applied")
    }

    @Test func forcingExternalSurvivesWithNoExternalDisplay() throws {
        let f = Fixture(externalCount: 0)
        f.service.start()
        #expect(try #require(f.dock.lastAppliedConfig).autohide, "built-in profile applies on start")

        f.service.applyProfile(.external)

        #expect(!(try #require(f.dock.lastAppliedConfig).autohide))
        #expect(!f.service.currentConfig.autohide)
    }

    /// Forcing overrides the display, it does not misreport it — the menu bar and
    /// diagnostics must still say what hardware is actually attached.
    @Test func forcingAProfileLeavesReportedDisplayStateAlone() {
        let f = Fixture(externalCount: 1)
        f.service.start()

        f.service.applyProfile(.builtin)

        #expect(f.service.hasExternalDisplay, "A forced profile does not unplug the monitor")
    }

    /// The override is deliberately not permanent: the next display event hands
    /// control back to automatic behaviour.
    @Test func theNextDisplayChangeEndsTheOverride() throws {
        let f = Fixture(externalCount: 1)
        f.service.start()
        f.service.applyProfile(.builtin)
        #expect(try #require(f.dock.lastAppliedConfig).autohide)

        f.monitor.simulateDisplayChange(externalCount: 2)

        #expect(
            !(try #require(f.dock.lastAppliedConfig).autohide),
            "A display change should resume automatic profile selection")
    }

    @Test func forcingAProfileDoesNothingWhileStopped() {
        let f = Fixture(externalCount: 1)
        let callsBefore = f.dock.applyCallCount

        f.service.applyProfile(.builtin)

        #expect(f.dock.applyCallCount == callsBefore, "A stopped service must not touch the Dock")
    }

    /// Read live rather than cached: the diagnostic report states how many displays
    /// are attached *now*, while `hasExternalDisplay` is the state the current
    /// profile was chosen from. Reporting the cached one would make a bug report
    /// disagree with the machine it came from.
    @Test func theDisplayCountIsReportedLive() {
        let f = Fixture(externalCount: 2)

        #expect(f.service.externalDisplayCount == 2)

        f.monitor.mockExternalCount = 3
        #expect(f.service.externalDisplayCount == 3, "The count must not be a snapshot")
    }

    // MARK: - Start / Stop

    @Test func startBeginsMonitoring() {
        let f = Fixture()

        f.service.start()

        #expect(f.service.isEnabled)
        #expect(f.monitor.startCallCount == 1)
    }

    @Test func stopEndsMonitoring() {
        let f = Fixture()

        f.service.start()
        f.service.stop()

        #expect(!f.service.isEnabled)
        #expect(f.monitor.stopCallCount == 1)
    }

    @Test func doubleStartIsNoop() {
        let f = Fixture()

        f.service.start()
        f.service.start()

        #expect(f.monitor.startCallCount == 1)
    }

    @Test func doubleStopIsNoop() {
        let f = Fixture()

        f.service.start()
        f.service.stop()
        f.service.stop()

        #expect(f.monitor.stopCallCount == 1)
    }

    @Test func startBeginsObservingSystemChanges() {
        let f = Fixture()

        f.service.start()

        #expect(f.dock.startObservingCallCount == 1)
    }

    @Test func stopEndsObservingSystemChanges() {
        let f = Fixture()

        f.service.start()
        f.service.stop()

        #expect(f.dock.stopObservingCallCount == 1)
    }

    /// The one path that reached `applyCurrentState` without checking `isEnabled`.
    /// It matters because `refresh()` is what "Refresh Now" and the menu bar's
    /// auto-hide toggle call — a service the user switched off still moved the Dock.
    @Test func refreshDoesNothingWhileTheServiceIsStopped() {
        let f = Fixture(externalCount: 1)

        f.service.start()
        let appliesWhileRunning = f.dock.applyCallCount
        f.service.stop()

        f.service.refresh()

        #expect(f.dock.applyCallCount == appliesWhileRunning)
    }

    /// Guards the other half: the guard must not swallow the apply `start()` itself
    /// performs, which happens on the same call that flips `isEnabled`.
    @Test func refreshWorksAgainAfterRestarting() {
        let f = Fixture(externalCount: 1)

        f.service.start()
        f.service.stop()
        f.service.start()
        let afterRestart = f.dock.applyCallCount
        f.service.refresh()

        #expect(f.dock.applyCallCount > afterRestart)
    }

    /// End to end for a fresh install: the person's Dock is hidden, on the left,
    /// and the first apply must ask the Dock for nothing — no diff, no script.
    @Test func aFreshInstallAsksTheDockForNothing() {
        let f = Fixture(externalCount: 1)
        // Undo the fixture's seeding: with neither auto-hide key present the
        // store looks exactly like a machine SmartDock has never run on.
        f.scratch.defaults.removeObject(forKey: "com.smartdock.external.autohide")
        f.scratch.defaults.removeObject(forKey: "com.smartdock.builtin.autohide")
        #expect(!f.prefs.isConfigured)
        f.dock.mockSystemConfig = DockConfiguration(autohide: true, position: .left)

        f.service.start()

        #expect(f.service.currentConfig == f.dock.mockSystemConfig, "their Dock, not our default")
        #expect(f.dock.lastApplyOutcome?.requested.isEmpty == true, "Nothing to push on first launch")
    }

    /// End to end for the upgrade path: a profile saved before `minimizeEffect` and
    /// `animatesLaunch` existed must not make the first apply restyle the Dock.
    @Test func upgradingDoesNotPushSettingsTheProfileNeverRecorded() {
        let f = Fixture(externalCount: 0)

        // Turn the fixture's profile into one an older build would have written:
        // the original keys, with the two newer ones never recorded.
        f.scratch.defaults.removeObject(forKey: "com.smartdock.builtin.minimizeEffect")
        f.scratch.defaults.removeObject(forKey: "com.smartdock.builtin.animatesLaunch")
        // …on a Mac whose owner chose Scale with launch animation off.
        f.dock.mockSystemConfig = DockConfiguration(minimizeEffect: .scale, animatesLaunch: false)

        f.service.start()

        #expect(f.service.currentConfig.minimizeEffect == .scale, "their choice, not our default")
        #expect(!f.service.currentConfig.animatesLaunch, "their choice, not our default")
    }

    // MARK: - Describing the Active Profile

    /// The wording the menu bar and the settings window both show. It used to be
    /// written out in each of them, so a third state would have had to be found and
    /// edited in two files.
    @Test(arguments: [(1, "External monitor connected"), (0, "Built-in display only")])
    func theActiveProfileIsNamedForTheDisplaysInUse(externalCount: Int, expected: String) {
        let f = Fixture(externalCount: externalCount)

        f.service.start()

        #expect(f.service.activeProfileDescription == expected)
    }

    /// Follows the displays, not the moment the service happened to start.
    @Test func theDescriptionFollowsADisplayChange() {
        let f = Fixture(externalCount: 0)
        f.service.start()
        #expect(f.service.activeProfileDescription == "Built-in display only")

        f.monitor.simulateDisplayChange(externalCount: 1)

        #expect(f.service.activeProfileDescription == "External monitor connected")
    }

    /// The third state: a profile applied on request while the displays would have
    /// chosen the other. What is applied comes first — that is what the person sees.
    @Test func anOverrideIsNamedByWhatIsAppliedThenWhatIsConnected() {
        let f = Fixture(externalCount: 1)
        f.service.start()

        f.service.applyProfile(.builtin)

        #expect(f.service.activeProfileDescription == "Built-in profile · external monitor connected")
    }

    @Test func theOtherOverrideIsNamedTheSameWay() {
        let f = Fixture(externalCount: 0)
        f.service.start()

        f.service.applyProfile(.external)

        #expect(f.service.activeProfileDescription == "External profile · built-in display only")
    }

    // MARK: - The Profile in Force

    /// Asking for the profile that is already applied is a no-op for observers —
    /// the menu, the banner and the settings window have nothing new to show.
    @Test func applyingTheProfileAlreadyInForceChangesNothing() {
        let f = Fixture(externalCount: 1)
        f.service.start()
        let updates = f.delegate.stateUpdates.count

        f.service.applyProfile(.external)

        #expect(f.service.activeProfile == .external)
        #expect(f.delegate.stateUpdates.count == updates, "Nothing changed, so nothing to announce")
    }

    @Test func theDisplaysSelectTheActiveProfile() {
        let f = Fixture(externalCount: 1)
        f.service.start()
        #expect(f.service.activeProfile == .external)

        f.monitor.simulateDisplayChange(externalCount: 0)

        #expect(f.service.activeProfile == .builtin)
    }

    @Test func anOverrideChangesTheActiveProfileUntilTheNextDisplayChange() {
        let f = Fixture(externalCount: 1)
        f.service.start()

        f.service.applyProfile(.builtin)
        #expect(f.service.activeProfile == .builtin)

        f.monitor.simulateDisplayChange(externalCount: 2)
        #expect(f.service.activeProfile == .external, "A display change resumes automatic selection")
    }

    /// The regression `updateActiveProfile` exists for. The auto-hide toggle used to
    /// pick the profile to write by `hasExternalDisplay`; with the built-in profile
    /// applied on request, it took built-in values, flipped auto-hide, and stored the
    /// lot as the *external* profile.
    @Test func anEditInPlaceGoesToTheProfileInForceNotTheHardware() {
        let f = Fixture(externalCount: 1)
        f.prefs.externalConfig = DockConfiguration(autohide: false, position: .bottom)
        f.prefs.builtinConfig = DockConfiguration(autohide: true, position: .left)
        f.service.start()
        f.service.applyProfile(.builtin)

        f.service.updateActiveProfile(f.service.currentConfig.with(autohide: false))

        #expect(f.prefs.builtinConfig == DockConfiguration(autohide: false, position: .left))
        #expect(
            f.prefs.externalConfig == DockConfiguration(autohide: false, position: .bottom),
            "The external profile must be left exactly as it was")
    }

    @Test func anEditInPlaceIsStoredAndApplied() throws {
        let f = Fixture(externalCount: 0)
        f.service.start()

        f.service.updateActiveProfile(f.service.currentConfig.with(position: .right))

        #expect(f.prefs.builtinConfig.position == .right)
        #expect(try #require(f.dock.lastAppliedConfig).position == .right)
        #expect(f.service.currentConfig.position == .right)
        #expect(f.delegate.stateUpdates.count == 2, "Start, then one edit — nothing extra")
    }

    @Test func anEditInPlaceDoesNothingWhileStopped() {
        let f = Fixture(externalCount: 0)
        let before = (f.dock.applyCallCount, f.prefs.builtinConfig)

        f.service.updateActiveProfile(DockConfiguration(autohide: false, position: .right))

        #expect(f.dock.applyCallCount == before.0)
        #expect(f.prefs.builtinConfig == before.1, "A stopped service must not rewrite a profile")
    }

    /// The banner names what is applied. It used to read the hardware flag, so a
    /// display change after an override could announce a switch that never
    /// happened — or stay silent about one that did.
    @Test func theStateNotificationCarriesTheProfileInForce() {
        let f = Fixture(externalCount: 1)
        f.service.start()
        let received = ProfileLog()
        let key = SmartDockService.activeProfileKey
        let token = NotificationCenter.default.addObserver(
            forName: .smartDockStateDidChange, object: f.service, queue: .main
        ) { note in
            // The service posts synchronously from the main actor and the queue is
            // main, so the closure is on the main thread — the same reasoning
            // `ScriptingSupport` uses for Apple Events.
            guard let profile = note.userInfo?[key] as? DockProfile else { return }
            MainActor.assumeIsolated { received.record(profile) }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        f.service.applyProfile(.builtin)

        #expect(received.profiles == [.builtin], "hasExternalDisplay is still true; the profile is what changed")
    }

    /// System Settings edits follow the same rule: they belong to the profile that
    /// is applied, which is the one the person was looking at when they edited.
    @Test func aSystemSettingsEditLandsInTheProfileInForce() {
        let f = Fixture(externalCount: 1)
        f.service.start()
        f.service.applyProfile(.builtin)
        let externalBefore = f.prefs.externalConfig

        f.dock.simulateExternalDockChange(DockConfiguration(autohide: true, position: .right))

        #expect(f.prefs.builtinConfig.position == .right)
        #expect(f.prefs.externalConfig == externalBefore)
    }

    // MARK: - Display Change → Dock Config Applied

    @Test func startAppliesConfig() {
        let f = Fixture(externalCount: 0)

        f.service.start()

        #expect(f.dock.applyCallCount == 1, "Should apply config on start")
        #expect(f.dock.lastAppliedConfig != nil)
    }

    @Test func externalConnectedAppliesExternalConfig() {
        let f = Fixture(externalCount: 0)
        f.service.start()

        f.monitor.simulateDisplayChange(externalCount: 1)

        #expect(f.service.hasExternalDisplay)
        #expect(f.dock.applyCallCount == 2, "start + display change")
    }

    @Test func externalDisconnectedAppliesBuiltinConfig() {
        let f = Fixture(externalCount: 1)
        f.service.start()

        f.monitor.simulateDisplayChange(externalCount: 0)

        #expect(!f.service.hasExternalDisplay)
        #expect(f.dock.applyCallCount == 2)
    }

    @Test func multipleExternalsStillAppliesConfig() {
        let f = Fixture(externalCount: 0)
        f.service.start()

        f.monitor.simulateDisplayChange(externalCount: 3)

        #expect(f.service.hasExternalDisplay)
    }

    // MARK: - Delegate

    @Test func delegateNotifiedOnStart() {
        let f = Fixture(externalCount: 1)

        f.service.start()

        #expect(f.delegate.stateUpdates.count == 1)
        #expect(f.delegate.stateUpdates[0].hasExternal)
    }

    @Test func delegateNotifiedOnChange() {
        let f = Fixture(externalCount: 0)
        f.service.start()

        f.monitor.simulateDisplayChange(externalCount: 1)
        f.monitor.simulateDisplayChange(externalCount: 0)

        #expect(f.delegate.stateUpdates.count == 3)  // start + 2 changes
        #expect(!f.delegate.stateUpdates[0].hasExternal)
        #expect(f.delegate.stateUpdates[1].hasExternal)
        #expect(!f.delegate.stateUpdates[2].hasExternal)
    }

    // MARK: - Disabled State

    @Test func changesIgnoredWhenDisabled() {
        let f = Fixture(externalCount: 0)
        f.service.start()
        let callsAfterStart = f.dock.applyCallCount

        f.service.stop()
        f.monitor.simulateDisplayChange(externalCount: 1)

        #expect(
            f.dock.applyCallCount == callsAfterStart,
            "Dock should not be touched when service is disabled")
    }

    @Test func displayChangeIgnoredWhenDisabled() {
        let f = Fixture(externalCount: 1)
        f.service.start()
        let callsAfterStart = f.dock.applyCallCount

        f.service.stop()
        f.monitor.onConfigurationChanged?()

        #expect(
            f.dock.applyCallCount == callsAfterStart,
            "Display change should be ignored when service is disabled")
    }

    // MARK: - Refresh

    @Test func refreshReappliesConfig() {
        let f = Fixture(externalCount: 0)
        f.service.start()
        let callsBefore = f.dock.applyCallCount

        f.service.refresh()

        #expect(f.dock.applyCallCount == callsBefore + 1)
    }

    @Test func refreshAppliesCorrectConfig() throws {
        let f = Fixture(externalCount: 1)
        f.service.start()

        f.service.refresh()

        #expect(
            !(try #require(f.dock.lastAppliedConfig).autohide),
            "Refresh should apply current mode's config")
    }

    // MARK: - Config Correctness

    @Test func externalConfigHasAutohideOff() throws {
        let f = Fixture(externalCount: 1)

        f.service.start()

        #expect(
            !(try #require(f.dock.lastAppliedConfig).autohide),
            "External mode should have autohide=false (dock visible)")
    }

    @Test func builtinConfigHasAutohideOn() throws {
        let f = Fixture(externalCount: 0)

        f.service.start()

        #expect(
            try #require(f.dock.lastAppliedConfig).autohide,
            "Built-in mode should have autohide=true (dock hidden)")
    }

    @Test func disconnectSwitchesToBuiltinConfig() throws {
        let f = Fixture(externalCount: 1)
        f.service.start()
        #expect(!(try #require(f.dock.lastAppliedConfig).autohide))

        f.monitor.simulateDisplayChange(externalCount: 0)

        #expect(!f.service.hasExternalDisplay)
        #expect(
            try #require(f.dock.lastAppliedConfig).autohide,
            "After disconnect, should apply builtin config with autohide=true")
    }

    @Test func connectSwitchesToExternalConfig() throws {
        let f = Fixture(externalCount: 0)
        f.service.start()
        #expect(try #require(f.dock.lastAppliedConfig).autohide)

        f.monitor.simulateDisplayChange(externalCount: 1)

        #expect(f.service.hasExternalDisplay)
        #expect(
            !(try #require(f.dock.lastAppliedConfig).autohide),
            "After connect, should apply external config with autohide=false")
    }

    // MARK: - Display Change Re-apply

    @Test func displayChangeTriggersApply() {
        let f = Fixture(externalCount: 1)
        f.service.start()
        let callsAfterStart = f.dock.applyCallCount

        f.monitor.onConfigurationChanged?()

        #expect(f.dock.applyCallCount == callsAfterStart + 1, "Display change should trigger apply")
    }

    @Test func displayChangePreservesCorrectMode() throws {
        let f = Fixture(externalCount: 2)
        f.service.start()

        f.monitor.onConfigurationChanged?()

        #expect(f.service.hasExternalDisplay)
        #expect(
            !(try #require(f.dock.lastAppliedConfig).autohide),
            "Display change with external monitors should keep external config")
    }

    // MARK: - Rapid State Changes

    @Test func rapidConnectDisconnect() throws {
        let f = Fixture(externalCount: 0)
        f.service.start()

        f.monitor.simulateDisplayChange(externalCount: 1)
        f.monitor.simulateDisplayChange(externalCount: 0)
        f.monitor.simulateDisplayChange(externalCount: 2)
        f.monitor.simulateDisplayChange(externalCount: 0)

        #expect(!f.service.hasExternalDisplay)
        #expect(
            try #require(f.dock.lastAppliedConfig).autohide,
            "After rapid changes ending with no external, should be builtin config")
    }

    // MARK: - External Dock Change (System Sync)

    @Test func externalDockChangeUpdatesActiveProfile() {
        let f = Fixture(externalCount: 0)
        f.prefs.builtinConfig = DockConfiguration(autohide: true, position: .bottom)
        f.service.start()

        f.dock.simulateExternalDockChange(DockConfiguration(autohide: false, position: .left))

        #expect(
            f.prefs.builtinConfig.position == .left,
            "External change should update active (built-in) profile")
        #expect(!f.prefs.builtinConfig.autohide)
    }

    @Test func externalDockChangeUpdatesExternalProfile() {
        let f = Fixture(externalCount: 1)
        f.prefs.externalConfig = DockConfiguration(autohide: false, position: .bottom)
        f.service.start()

        f.dock.simulateExternalDockChange(DockConfiguration(autohide: true, position: .right))

        #expect(
            f.prefs.externalConfig.position == .right,
            "External change should update active (external) profile")
        #expect(f.prefs.externalConfig.autohide)
    }

    @Test func externalDockChangeIgnoredWhenDisabled() {
        let f = Fixture(externalCount: 0)
        f.prefs.builtinConfig = DockConfiguration(autohide: true, position: .bottom)
        f.service.start()
        f.service.stop()

        f.dock.simulateExternalDockChange(DockConfiguration(autohide: false, position: .left))

        #expect(
            f.prefs.builtinConfig.position == .bottom,
            "External change should be ignored when service is disabled")
    }

    @Test func externalDockChangeIgnoredWhenSyncDisabled() {
        let f = Fixture(externalCount: 0)
        f.prefs.builtinConfig = DockConfiguration(autohide: true, position: .bottom)
        f.prefs.syncFromSystemEnabled = false
        f.service.start()

        f.dock.simulateExternalDockChange(DockConfiguration(autohide: false, position: .left))

        #expect(
            f.prefs.builtinConfig.position == .bottom,
            "External change should be ignored when sync is disabled")
    }

    /// The corner the Principles named, wrote down, and left open for two releases.
    ///
    /// `handleApplyVerified` is careful never to store a value macOS refused — and the
    /// live Dock then goes on carrying it. The next genuine edit in System Settings is
    /// reported with the whole config, refusal included, so writing that config
    /// wholesale put back exactly what the apply path had just declined to put back. A
    /// person who nudged their icon size while an app was full screen lost the auto-hide
    /// their profile was still asking for, and no test could see it: both halves were
    /// behaving as written.
    @Test func aRefusedValueDoesNotRideAlongWithASystemSettingsEdit() {
        let f = Fixture(externalCount: 0)
        f.prefs.builtinConfig = DockConfiguration(autohide: true, position: .bottom)
        f.dock.mockRejectedProperties = [.autohide]
        f.service.start()

        // Where the apply leaves things: the profile still asks for auto-hide, the Dock
        // holds the refusal. This is the state the fix has to survive, so it is checked
        // rather than assumed — without it the test could pass on a Dock that accepted.
        #expect(f.prefs.builtinConfig.autohide, "A refusal is reported, never stored")
        #expect(!f.dock.mockSystemConfig.autohide, "The Dock is holding the refusal")

        // Now the person really does change something — the icon size — and the whole
        // live Dock is reported, refused `autohide` and all.
        let bigger = DockConfiguration.pixelsToScale(96)
        f.dock.simulateExternalDockChange(f.dock.mockSystemConfig.with(iconSize: bigger))

        expectClose(f.prefs.builtinConfig.iconSize, bigger)
        #expect(
            f.prefs.builtinConfig.autohide,
            "Only what moved is taken: the refusal must not ride along")
    }

    @Test func externalDockChangeNotifiesDelegate() {
        let f = Fixture(externalCount: 0)
        f.service.start()
        let countBefore = f.delegate.stateUpdates.count

        f.dock.simulateExternalDockChange(DockConfiguration(autohide: false, position: .left))

        #expect(
            f.delegate.stateUpdates.count == countBefore + 1,
            "External change should notify delegate")
    }
}

// MARK: - Reporting a Refused Apply

/// What the app *says* the Dock is doing, after macOS declined to do it.
///
/// `currentConfig` drives the menu bar icon and its tooltip. It is recorded
/// optimistically on purpose — the Dock passes through transient states, and
/// reading it back immediately would report noise. But a refusal is permanent, and
/// without reconciling, the menu bar claims a hidden Dock while the Dock is plainly
/// on screen. macOS refuses `autohide` outright while a fullscreen space is active,
/// so this is not hypothetical.
@Suite("Refused apply reporting")
@MainActor
struct RefusedApplyTests {

    @MainActor
    private struct Fixture {
        let scratch = ScratchPreferences()
        let monitor = MockDisplayMonitor()
        let dock = MockDockController()
        let delegate = MockServiceDelegate()
        let service: SmartDockService

        init() {
            scratch.prefs.externalConfig = DockConfiguration(autohide: true)
            scratch.prefs.builtinConfig = DockConfiguration(autohide: true)
            monitor.mockExternalCount = 1
            service = SmartDockService(
                displayMonitor: monitor, dockController: dock, prefs: scratch.prefs)
            service.delegate = delegate
            service.start()
        }
    }

    @Test func refusedSettingIsReportedAsWhatTheDockActuallyHolds() {
        let f = Fixture()
        #expect(f.service.currentConfig.autohide, "the profile asked for auto-hide")

        // macOS declined it; the Dock is still visible.
        f.dock.simulateApplyVerified(
            DockApplyOutcome(requested: [.autohide], rejected: [.autohide]),
            actual: DockConfiguration(autohide: false))

        #expect(
            !f.service.currentConfig.autohide,
            "Reporting auto-hide would leave the menu bar describing a Dock that is on screen")
    }

    /// The preference is the user's choice, not a record of what macOS allowed.
    /// Rewriting it would silently discard their setting because a fullscreen app
    /// happened to be open.
    @Test func aRefusalDoesNotRewriteTheStoredProfile() {
        let f = Fixture()

        f.dock.simulateApplyVerified(
            DockApplyOutcome(requested: [.autohide], rejected: [.autohide]),
            actual: DockConfiguration(autohide: false))

        #expect(f.scratch.prefs.externalConfig.autohide, "The user still wants auto-hide")
    }

    /// The menu bar redraws on this notification; without it the corrected state
    /// would sit in memory while the icon kept showing the old one.
    @Test func aRefusalNotifiesObservers() {
        let f = Fixture()
        let before = f.delegate.stateUpdates.count

        f.dock.simulateApplyVerified(
            DockApplyOutcome(requested: [.autohide], rejected: [.autohide]),
            actual: DockConfiguration(autohide: false))

        #expect(f.delegate.stateUpdates.count == before + 1)
    }

    @Test func anAcceptedApplyChangesNothing() {
        let f = Fixture()
        let before = f.delegate.stateUpdates.count

        f.dock.simulateApplyVerified(
            DockApplyOutcome(requested: [.autohide], rejected: []),
            actual: DockConfiguration(autohide: true))

        #expect(f.service.currentConfig.autohide)
        #expect(f.delegate.stateUpdates.count == before, "Nothing to report when it worked")
    }
}
