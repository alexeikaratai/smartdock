import Foundation
import Testing

@testable import SmartDockCore

/// Covers the KVO path that imports Dock changes made outside the app.
///
/// This is where the loop prevention lives: every change SmartDock itself writes
/// comes straight back through the same observer, and telling the two apart is the
/// whole job. Get it wrong one way and the app ignores the user's edits in System
/// Settings; get it wrong the other and it fights them in a loop. Until the
/// preferences domain became injectable this could only be exercised by editing the
/// developer's real Dock.
@Suite("System sync")
@MainActor
struct DockSystemSyncTests {

    /// Short enough to keep the suite fast, long enough to still batch.
    private let debounce: TimeInterval = 0.05

    /// For tests that expect *nothing* to arrive: a fixed window past the debounce.
    private func waitForDebounce() async throws {
        try await Task.sleep(nanoseconds: UInt64(debounce * 6 * 1_000_000_000))
    }

    /// For tests that expect a report: wait for it, not for the clock. The debounce
    /// fires on the main queue, and other suites — the view tests especially — keep
    /// the main thread busy for longer than any fixed wait can allow for. Then one
    /// more debounce window, so a second report would still be seen.
    private func waitForReport(in log: ChangeLog) async throws {
        try await waitUntil { !log.configs.isEmpty }
        try await waitForDebounce()
    }

    /// Returns once the controller has *heard* about a write to the domain.
    ///
    /// This closes the one step in the chain that no wait can bound. `DockPrefsObserver`
    /// receives KVO synchronously and then hops to the main queue before the controller
    /// learns anything, so a test that writes a key and waits a window is racing a hop
    /// of unknown length, not a debounce. A block enqueued here lands behind the hop's,
    /// because immediately-ready main-queue blocks run in order — so when this returns,
    /// `handleExternalChange` has run and its debounced check is on the clock.
    ///
    /// Measured, not reasoned about: across the full 498-test suite the
    /// pending-verification guard in `handleExternalChange` took its early return
    /// **zero** times while the work item itself ran 19, which is to say verification
    /// won every race and the guard this suite exists to pin was never once executed.
    /// `llvm-cov show` is what said so; the suite was green throughout, and green
    /// running alone too, where the same guard is hit twice.
    private func waitForNotificationHop() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    /// Whether verification is still pending once the controller's own check has run —
    /// read **on the queue**, which is the only place the answer means anything.
    ///
    /// Main-queue work is submitted at its deadline and drained in order, so a block due
    /// six windows out is behind a check due at one and ahead of a verification due at
    /// forty, however long the thread was busy in between. Wall-clock lateness is beside
    /// the point and is considerable: measured under the full suite on this machine, a
    /// block due at +0.1s ran at **3.35s**.
    ///
    /// Reading the same thing in the test body after `await` is what CI caught, and it
    /// is the mistake this suite keeps making in new costumes — waiting on the wrong
    /// end. Resuming an `async` function is a hop onto the main actor, queued behind
    /// every other suite's main-actor work: in that same measurement the test body came
    /// back **236ms after** the block, and the verification block sitting behind it in
    /// the queue had run in between. On `macos-26`, where the suite takes 18s against 4s
    /// here, that gap is far wider — the test called an ordering "inconclusive" that had
    /// in fact been exactly right.
    private func verificationPendingAfterDebounce(_ controller: DockController) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.asyncAfter(deadline: .now() + debounce * 6) {
                // Sound: a block on the main queue runs on the main thread.
                let pending = MainActor.assumeIsolated { controller.lastApplyOutcome == nil }
                continuation.resume(returning: pending)
            }
        }
    }

    /// Collects configs reported as externally changed.
    private final class ChangeLog {
        private(set) var configs: [DockConfiguration] = []
        func record(_ config: DockConfiguration) { configs.append(config) }
    }

    private func makeSubject() -> (store: InMemoryDefaults, controller: DockController, log: ChangeLog) {
        let subject = makeSubjectWithGlobal()
        // The global store is dropped here, not discarded: the controller's own closure
        // holds it, so the second observer still has a domain to watch.
        return (subject.store, subject.controller, subject.log)
    }

    /// Both domains, for the tests that care which one a key lives in.
    private func makeSubjectWithGlobal() -> (
        store: InMemoryDefaults, global: InMemoryDefaults, controller: DockController,
        log: ChangeLog
    ) {
        let store = InMemoryDefaults()
        let global = InMemoryDefaults()
        let centre = InMemoryDefaults()
        let log = ChangeLog()
        let controller = DockController(
            openDomain: {
                switch $0 {
                case DockController.globalPreferencesDomain: global
                case DockController.controlCentreDomain: centre
                default: store
                }
            },
            verificationDelay: 0.01,
            externalChangeDebounce: debounce, runScript: { _ in true })
        controller.onExternalConfigChanged = { config, _ in log.record(config) }
        // `centre` is held by the closure, so the option observer still has a domain.
        return (store, global, controller, log)
    }

    /// The same controller with the two timers in **production's order**: verification
    /// after the debounce, so the debounced check lands *inside* the window where the
    /// Dock is still settling.
    ///
    /// `makeSubject` above inverts that — 0.01s against 0.05s — to keep the suite fast,
    /// and an inverted fixture cannot reach the interleaving at all. Here the order is
    /// the thing under test, not the speed, so it is spelled out rather than inherited.
    ///
    /// `settleWindows` is how many debounce windows verification waits.
    ///
    /// **Waiting on the verification event is not what keeps this order honest, and an
    /// earlier version of this comment said it was.** The claim was that a busy queue
    /// delays both timers in order, so the check at one window is always first. It does
    /// not, because the chain starts with a hop of unbounded length — KVO lands in
    /// `DockPrefsObserver` and goes to the main queue before the controller schedules
    /// anything — and under the full suite verification won that race every single time:
    /// `llvm-cov` put **zero** hits on the guard the order exists to exercise. The test
    /// below clears the hop explicitly now, and asserts it got the order it needed
    /// instead of assuming it. Eight windows is then margin over a bounded wait rather
    /// than a guess about scheduling.
    private func makeSettlingSubject(settleWindows: Double = 8) -> (
        store: InMemoryDefaults, controller: DockController, log: ChangeLog
    ) {
        let store = InMemoryDefaults()
        let log = ChangeLog()
        let controller = DockController(
            openDomain: { _ in store },
            verificationDelay: debounce * settleWindows, externalChangeDebounce: debounce,
            runScript: { _ in true })
        controller.onExternalConfigChanged = { config, _ in log.record(config) }
        return (store, controller, log)
    }

    /// The same refusal, arranged so the debounced check is already on the clock when
    /// the apply arms verification — the interleaving the guard under test exists for.
    ///
    /// **The write comes before the apply, and that is the point.** Both deadlines are
    /// then set microseconds apart from this one function, so which fires first is a
    /// comparison of two numbers rather than a race against the main queue. With the
    /// apply first — the order a Dock actually does this in — the unbounded KVO hop
    /// sits *between* the two deadlines, and verification does not merely usually win,
    /// it won 19 times out of 19 across the full suite with `llvm-cov` reporting zero
    /// hits on the guard. Measured again at a 2s verification delay: the hop alone ate
    /// most of a 3.8s test. What the guard reads is identical either way — a domain
    /// holding the refusal, a baseline holding what was asked for.
    private func refuseAutohideWithTheCheckAlreadyArmed(
        _ controller: DockController, into store: InMemoryDefaults
    ) async {
        store.set(false, forKey: "autohide")
        controller.startObservingSystemChanges()

        // The position lands, and the observer is given its hop to hear about it.
        store.set("left", forKey: "orientation")
        await waitForNotificationHop()

        // Only now the apply whose `autohide` the Dock refuses. `apply` leaves a check
        // that is already armed alone — it touches `pendingVerification` only.
        controller.apply(DockConfiguration(autohide: true, position: .left))
    }

    /// Applies a config the Dock takes only half of — the position lands, auto-hide
    /// is refused, which is what the Dock does while an app is full screen.
    private func applyAndRefuseAutohide(_ controller: DockController, into store: InMemoryDefaults) {
        store.set(false, forKey: "autohide")
        controller.startObservingSystemChanges()
        controller.apply(DockConfiguration(autohide: true, position: .left))
        // Only the position reaches the domain. `autohide` stays false: the refusal.
        store.set("left", forKey: "orientation")
    }

    // MARK: - A Refusal Is Not An External Edit

    /// A half-applied Dock is not somebody else's edit.
    ///
    /// The echo test compares the Dock against what was *asked* for, so inside the
    /// verification window a property the Dock has not taken reads as an external
    /// change — and the service then wrote the whole half-applied state into the
    /// stored profile. Measured on 10 Nov: a disconnect while an app was full screen
    /// put `autohide=false` into the built-in profile 0.5s after the apply, and the
    /// three refreshes that followed each logged "unchanged — skipped", because the
    /// profile and the Dock now agreed. Only editing the profile by hand brought it
    /// back. Verification reports a refusal without storing it; this path must not
    /// run before it.
    @Test func aHalfAppliedDockIsNotReportedAsAnExternalEdit() async throws {
        // Verification forty windows out against a check at one, both armed together by
        // the fixture below. The margin is in *deadlines*, not in hope about load: the
        // read below is due at six windows, so it sits between them whatever the queue
        // is doing.
        let (store, controller, log) = makeSettlingSubject(settleWindows: 40)

        await refuseAutohideWithTheCheckAlreadyArmed(controller, into: store)

        let verificationPending = await verificationPendingAfterDebounce(controller)

        // The precondition, asserted rather than assumed. Waiting on the verification
        // event was here before and proved nothing: verification kept winning the race,
        // the refused property stopped being a difference before the check ever read it,
        // and the guard below went unexecuted for two releases under a green suite. If
        // that happens again this test says so instead of passing.
        #expect(
            verificationPending,
            "Inconclusive, not passing: verification landed before the debounced check, so the pending-verification guard was never under test"
        )
        // Safe to read late: nothing removes entries, so a report that arrived at all
        // still fails this, whenever the body got its turn back.
        #expect(log.configs.isEmpty, "A refusal is reported by verification, never stored")
    }

    /// And not after verification either, whichever of the two lands first.
    ///
    /// This fixture keeps the inverted order, where verification runs first and the
    /// guard above cannot help. What does is verification reconciling the echo
    /// baseline to what the Dock holds: the refused property stops being a difference
    /// before the debounced check ever reads it. Without that the refusal is reported
    /// as an external edit and the profile is overwritten with it — the same bug, one
    /// timer ordering away.
    @Test func aRefusalIsNotReportedWhenVerificationLandsFirst() async throws {
        let (store, controller, log) = makeSubject()

        applyAndRefuseAutohide(controller, into: store)
        // Verification first here, so wait for it, then give the debounced check its
        // window — for the same reason as above, the controller has to outlive both.
        try await waitUntil { controller.lastApplyOutcome != nil }
        try await waitForDebounce()

        #expect(log.configs.isEmpty, "A property the Dock refused is not an external edit")
    }

    /// The guard stands down for a *pending* verification, not for ever: an edit that
    /// arrives once the dust has settled is still the user's and still reported.
    @Test func anEditAfterTheApplyHasSettledIsStillReported() async throws {
        // Only needs verification to finish, not to be outrun, so it waits a short one.
        let (store, controller, log) = makeSettlingSubject(settleWindows: 8)

        applyAndRefuseAutohide(controller, into: store)
        try await waitUntil { controller.lastApplyOutcome != nil }

        // Now someone really does change the Dock in System Settings.
        store.set(96, forKey: "tilesize")
        try await waitForReport(in: log)

        #expect(log.configs.count == 1, "A settled edit is the user's and must arrive")
        let reported = try #require(log.configs.first)
        expectClose(reported.iconSize, DockConfiguration.pixelsToScale(96))
    }

    // MARK: - Observing

    /// A store that cannot be opened is observed by nobody — and stopping an
    /// observer that never started must not touch a `nil` domain either.
    @Test func anUnopenableStoreIsNeverObserved() {
        let controller = DockController(openDomain: { _ in nil }, runScript: { _ in true })

        controller.startObservingSystemChanges()
        controller.stopObservingSystemChanges()
        controller.stopObservingSystemChanges()
    }

    /// The service can stop and drop the controller during the debounce window.
    /// The pending check then fires with no controller behind it and must do nothing.
    @Test func aPendingCheckThatOutlivesItsControllerDoesNothing() async throws {
        let store = InMemoryDefaults()
        let log = ChangeLog()
        var controller: DockController? = DockController(
            openDomain: { _ in store }, verificationDelay: 0.01,
            externalChangeDebounce: debounce, runScript: { _ in true })
        controller?.onExternalConfigChanged = { config, _ in log.record(config) }
        controller?.startObservingSystemChanges()

        store.set(true, forKey: "autohide")
        // KVO hands the change to the main queue; let it schedule the debounced
        // check *before* the controller goes away, so the check itself outlives it.
        try await Task.sleep(nanoseconds: UInt64(debounce / 5 * 1_000_000_000))
        controller = nil
        try await waitForDebounce()

        #expect(log.configs.isEmpty, "Nothing is left to report to")
    }

    @Test func anEditMadeOutsideTheAppIsReported() async throws {
        let (store, controller, log) = makeSubject()
        controller.startObservingSystemChanges()

        // Someone changes the Dock in System Settings.
        store.set("right", forKey: "orientation")
        try await waitForReport(in: log)

        #expect(log.configs.count == 1, "An external edit should be reported exactly once")
        #expect(log.configs.first?.position == .right)
    }

    /// Every property has a key the observer must watch, in the domain that holds it.
    /// A key missing from the list would make System Settings edits to that property
    /// vanish silently — no error, no log — and the next apply would then push the
    /// profile's old value back, undoing an edit the person had just made. The switch
    /// is exhaustive: a new property does not compile here until it names its key, and
    /// it has to say which domain, since the menu bar is not in the Dock's.
    @Test(arguments: DockProperty.allCases)
    func anEditToEveryPropertyIsReported(property: DockProperty) async throws {
        let (store, global, controller, log) = makeSubjectWithGlobal()
        // The magnified size is invisible — and deliberately not compared — while
        // magnification is off, just as its slider is disabled in System Settings.
        store.set(true, forKey: "magnification")
        controller.startObservingSystemChanges()

        // Each value differs from what the domain reads as, so the change is not
        // filtered out as SmartDock's own echo.
        let edit: (domain: InMemoryDefaults, key: String, value: Any) =
            switch property {
            case .position: (store, "orientation", "left")
            case .autohide: (store, "autohide", true)
            case .iconSize: (store, "tilesize", 80)
            case .magnification: (store, "magnification", false)
            case .magnificationSize: (store, "largesize", 100)
            case .minimizeEffect: (store, "mineffect", "scale")
            case .animatesLaunch: (store, "launchanim", false)
            case .showsRecents: (store, "show-recents", false)
            case .showsIndicators: (store, "show-process-indicators", false)
            case .minimizesToApplication: (store, "minimize-to-application", true)
            case .menuBarAutoHide: (global, "_HIHideMenuBar", true)
            case .doubleClickBehavior:
                (global, DockController.doubleClickKey, DoubleClickBehavior.minimize.systemValue)
            }
        edit.domain.set(edit.value, forKey: edit.key)
        try await waitForReport(in: log)

        #expect(log.configs.count == 1, "`\(edit.key)` is not observed")
    }

    /// The loop guard. SmartDock's own writes echo back through KVO; reporting
    /// them as external edits would have the app chasing its own tail.
    @Test func ourOwnChangeIsNotReportedBack() async throws {
        let (store, controller, log) = makeSubject()
        store.set("bottom", forKey: "orientation")
        controller.startObservingSystemChanges()

        // Apply through the controller, then let the domain reflect it the way the
        // Dock would have.
        controller.apply(DockConfiguration(position: .left))
        store.set("left", forKey: "orientation")
        try await waitForDebounce()

        #expect(log.configs.isEmpty, "A change we made ourselves is not an external edit")
    }

    /// System Settings writes several keys for one user action. Reporting each
    /// separately would overwrite the active profile several times over.
    @Test func severalKeysChangedTogetherAreReportedOnce() async throws {
        let (store, controller, log) = makeSubject()
        controller.startObservingSystemChanges()

        store.set("right", forKey: "orientation")
        store.set(true, forKey: "autohide")
        store.set(96, forKey: "tilesize")
        try await waitForReport(in: log)

        #expect(log.configs.count == 1, "One user action, one report")
        #expect(log.configs.first?.position == .right)
        #expect(log.configs.first?.autohide == true)
    }

    @Test func changesAfterStoppingAreIgnored() async throws {
        let (store, controller, log) = makeSubject()
        controller.startObservingSystemChanges()

        controller.stopObservingSystemChanges()
        store.set("right", forKey: "orientation")
        try await waitForDebounce()

        #expect(log.configs.isEmpty, "A stopped observer must not report anything")
    }

    @Test func nothingIsReportedBeforeObservingStarts() async throws {
        let (store, _, log) = makeSubject()

        store.set("right", forKey: "orientation")
        try await waitForDebounce()

        #expect(log.configs.isEmpty)
    }

    /// Starting twice must not leave two observers behind — the second start
    /// tears the first down, or every edit would arrive in duplicate.
    @Test func startingTwiceDoesNotDoubleReport() async throws {
        let (store, controller, log) = makeSubject()

        controller.startObservingSystemChanges()
        controller.startObservingSystemChanges()
        store.set("right", forKey: "orientation")
        try await waitForReport(in: log)

        #expect(log.configs.count == 1, "Two observers would report the same edit twice")
    }
}
