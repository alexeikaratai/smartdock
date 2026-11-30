import Foundation

// MARK: - Protocol

/// Managing Dock preferences: autohide, position, icon size, magnification.
@MainActor
public protocol DockControlling: AnyObject {
    /// Called when system dock settings change externally (e.g. via System Settings).
    var onExternalConfigChanged: ((DockConfiguration, [DockProperty]) -> Void)? { get set }

    /// Apply a full dock configuration. Diff-based — only changes properties that differ from system state.
    /// Uses AppleScript → System Events for immediate dock update.
    @discardableResult
    func apply(_ config: DockConfiguration) -> Bool

    /// Read the current system dock configuration.
    func readSystemConfig() -> DockConfiguration

    /// What the last `apply` actually achieved, established by reading the Dock
    /// back a moment later. `nil` until the first apply has been verified.
    var lastApplyOutcome: DockApplyOutcome? { get }

    /// Called once an apply has been verified, with the outcome and what the Dock
    /// actually holds now. Lets callers correct any state they recorded optimistically.
    var onApplyVerified: ((DockApplyOutcome, DockConfiguration) -> Void)? { get set }

    /// Start observing system dock preference changes via KVO.
    func startObservingSystemChanges()

    /// Stop observing system dock preference changes.
    func stopObservingSystemChanges()
}

// MARK: - Implementation

/// Manages Dock preferences via AppleScript → System Events.
///
/// Each property is set in its own `tell` block so that a failure in one
/// (e.g. magnification size when magnification is off) does not prevent
/// the others from being applied. This avoids the need for `killall Dock`
/// entirely — System Events tells the Dock to update itself gracefully.
public final class DockController: DockControlling {

    /// The domain that actually hides the menu bar (`_HIHideMenuBar`), spelled the way
    /// `UserDefaults` accepts it. `theGlobalPreferencesDomainOpens` pins that it opens.
    public static let globalPreferencesDomain = ".GlobalPreferences"

    /// The domain System Settings reads its menu bar popup from
    /// (`AutoHideMenuBarOption`). A different store from the one above, and the two do
    /// not track each other — measured: writing either left the other untouched.
    public static let controlCentreDomain = "com.apple.controlcenter"

    /// Where the title bar double-click behaviour lives — the global domain again, but
    /// a second key in it, so it is spelled once and shared by the read, the write and
    /// the observer rather than typed out three times.
    public static let doubleClickKey = "AppleActionOnDoubleClick"

    /// The live config, and which properties moved to produce it. The list is not a
    /// convenience for the log line it also feeds: the receiver writes a stored profile
    /// with it, and handing over the config alone left it no way to tell a value the
    /// person changed from one macOS had refused and was still carrying.
    public var onExternalConfigChanged: ((DockConfiguration, [DockProperty]) -> Void)?

    /// Last config we applied via AppleScript — used to distinguish our own
    /// changes from external ones in KVO callbacks.
    private var lastAppliedConfig: DockConfiguration?

    public private(set) var lastApplyOutcome: DockApplyOutcome?

    public var onApplyVerified: ((DockApplyOutcome, DockConfiguration) -> Void)?

    private var prefsObserver: DockPrefsObserver?

    /// The second domain's watcher — see `startObservingSystemChanges`.
    private var globalPrefsObserver: DockPrefsObserver?

    /// The third: Control Centre, where the menu bar popup keeps its value.
    private var optionPrefsObserver: DockPrefsObserver?
    private var pendingExternalCheck: DispatchWorkItem?
    private var pendingVerification: DispatchWorkItem?

    /// Long enough for the Dock to settle after System Events pokes it, and
    /// deliberately later than the 0.5s KVO debounce. Being later is not on its own
    /// enough to keep the two apart: the debounced check ran *first* and wrote a
    /// half-applied Dock into the stored profile, so `handleExternalChange` now stands
    /// down while a verification is pending. Shortened in tests so the suite does not
    /// spend a second per apply waiting — but a fixture that shortens it *below* the
    /// debounce inverts production's order and cannot reach that path at all.
    private let verificationDelay: TimeInterval

    /// How long to wait after a KVO callback before reading the Dock back.
    /// System Settings can change several keys at once; batching them into one
    /// check keeps a single user edit from arriving as four separate ones.
    private let externalChangeDebounce: TimeInterval

    /// Preferences domain the Dock stores its settings in.
    ///
    /// Injectable purely so tests can point at a scratch domain — reading and
    /// writing `com.apple.dock` from a test would reconfigure the developer's
    /// own Dock while the suite runs.
    private let suiteName: String

    /// Preferences domain the menu bar setting lives in.
    ///
    /// `.GlobalPreferences`, **not** `UserDefaults.globalDomain`. That constant reads
    /// `"NSGlobalDomain"`, which is what `defaults` takes on the command line but not a
    /// suite name: `UserDefaults(suiteName: "NSGlobalDomain")` returns `nil`, and macOS
    /// logs "Using NSGlobalDomain as an NSUserDefaults suite name does not make sense
    /// and will not work". Measured — the first build read the menu bar through it, got
    /// `nil`, and reported a hidden menu bar as visible.
    private let globalSuiteName: String

    /// Opens a preferences store by domain name.
    ///
    /// A closure rather than a stored instance because the production path must build a
    /// **fresh** `UserDefaults` on every read: the Dock process writes these keys, and a
    /// cached instance serves stale values back. Tests hand over in-memory stores, which
    /// have no daemon behind them and so leave nothing on disk.
    ///
    /// One seam taking the domain rather than a closure per domain. Two closures meant a
    /// fixture could supply the Dock's and forget the global one, and then quietly read
    /// the *developer's* `NSGlobalDomain` — green on a machine whose menu bar is visible,
    /// failing on one where it is hidden. Keyed this way, a fixture covers both by
    /// construction.
    private let openDomain: (String) -> UserDefaults?

    private func openDefaults() -> UserDefaults? { openDomain(suiteName) }

    private func openGlobalDefaults() -> UserDefaults? { openDomain(globalSuiteName) }

    /// Runs one script against System Events.
    ///
    /// Injectable for the same reason `suiteName` is: the real implementation
    /// reconfigures the developer's actual Dock, so `apply` — and the verification
    /// that follows it — could otherwise only be exercised by hand.
    private let runScript: (String) -> Bool

    public init(
        suiteName: String = "com.apple.dock",
        globalSuiteName: String = DockController.globalPreferencesDomain,
        openDomain: ((String) -> UserDefaults?)? = nil,
        verificationDelay: TimeInterval = 1.0,
        externalChangeDebounce: TimeInterval = 0.5,
        runScript: ((String) -> Bool)? = nil
    ) {
        self.suiteName = suiteName
        self.globalSuiteName = globalSuiteName
        self.openDomain = openDomain ?? { UserDefaults(suiteName: $0) }
        self.verificationDelay = verificationDelay
        self.externalChangeDebounce = externalChangeDebounce
        self.runScript = runScript ?? Self.executeAppleScript
    }

    // MARK: - DockControlling

    /// Read current dock settings directly from the system.
    /// Creates a fresh UserDefaults instance to avoid stale cached values
    /// after AppleScript changes dock preferences via System Events.
    /// Sizes are returned as 0.0–1.0 scale (converted from pixel tilesize).
    public func readSystemConfig() -> DockConfiguration {
        guard let d = openDefaults() else {
            return DockConfiguration()
        }
        let orientationRaw = d.string(forKey: "orientation") ?? "bottom"
        let tilesize = d.integer(forKey: "tilesize")
        let largesize = d.integer(forKey: "largesize")

        // macOS writes neither key until the setting is changed away from its
        // default, so both are normally absent on a fresh account. `bool(forKey:)`
        // returns false for a missing key, which for `launchanim` is the wrong
        // answer — the Dock animates by default — and would make every apply think
        // it had to turn the animation back on.
        let effectRaw = d.string(forKey: "mineffect") ?? MinimizeEffect.genie.rawValue
        let animates = d.object(forKey: "launchanim") != nil ? d.bool(forKey: "launchanim") : true
        let recents =
            d.object(forKey: "show-recents") != nil ? d.bool(forKey: "show-recents") : true
        let indicators =
            d.object(forKey: "show-process-indicators") != nil
            ? d.bool(forKey: "show-process-indicators") : true
        let minimizes =
            d.object(forKey: "minimize-to-application") != nil
            ? d.bool(forKey: "minimize-to-application") : false

        // The one setting from the other domain. Absent means the menu bar stays put —
        // measured: with `_HIHideMenuBar` deleted, System Events reports `false`.
        //
        // A domain that will not open is a different thing from an absent key, and
        // silently answering `false` for it is how a hidden menu bar got reported as
        // visible. It is said out loud now.
        // The popup's own value is the setting; `_HIHideMenuBar` is only the half that
        // does the hiding. Prefer the popup, fall back to the behaviour when it has
        // never been written.
        let optionStore = openDomain(Self.controlCentreDomain)
        let globalStore = openGlobalDefaults()
        if globalStore == nil {
            Log.error("Cannot open \(globalSuiteName) — menu bar state is unknown")
        }
        let menuBar: MenuBarAutoHide =
            if let raw = optionStore?.object(forKey: "AutoHideMenuBarOption") as? Int,
                let option = MenuBarAutoHide(optionValue: raw)
            {
                option
            } else {
                globalStore?.bool(forKey: "_HIHideMenuBar") == true ? .always : .inFullScreen
            }

        // The same domain, a second key. A value we do not recognise is treated as an
        // absent one — a behaviour from a later macOS than this build knows must leave
        // the default standing rather than be reported as something it is not.
        //
        // Absent means `doNothing`, measured with the key deleted: a double-click on a
        // title bar then does nothing. Reporting `Fill` here instead — the value that
        // machine happened to store — would have shown every untouched Mac a setting
        // it does not have.
        let doubleClick =
            globalStore.flatMap { $0.string(forKey: Self.doubleClickKey) }
            .flatMap(DoubleClickBehavior.init(systemValue:)) ?? .doNothing

        return DockConfiguration(
            autohide: d.bool(forKey: "autohide"),
            position: DockPosition(rawValue: orientationRaw) ?? .bottom,
            iconSize: tilesize > 0 ? DockConfiguration.pixelsToScale(tilesize) : 0.2857,
            magnification: d.bool(forKey: "magnification"),
            magnificationSize: largesize > 0 ? DockConfiguration.pixelsToScale(largesize) : 0.4286,
            minimizeEffect: MinimizeEffect(rawValue: effectRaw) ?? .genie,
            animatesLaunch: animates,
            showsRecents: recents,
            showsIndicators: indicators,
            minimizesToApplication: minimizes,
            menuBarAutoHide: menuBar,
            doubleClickBehavior: doubleClick
        )
    }

    @discardableResult
    public func apply(_ config: DockConfiguration) -> Bool {
        // Read current system state and only apply properties that differ.
        // Each AppleScript poke can cause the Dock to briefly flash — skipping
        // unchanged properties avoids spurious dock appearances.
        var changed = config.differences(from: readSystemConfig())

        // The menu bar's two halves can fall out of step — macOS never reconciles them,
        // and the popup's value is what `readSystemConfig` reports, so a menu bar left
        // hidden by the other half produces no difference and would stay hidden forever.
        // Pushing the position writes both, which is what puts them back together.
        if !changed.contains(.menuBarAutoHide), menuBarHalvesDisagree() {
            changed.append(.menuBarAutoHide)
            Log.info("Menu bar halves out of step — reapplying the position")
        }

        var allOk = true
        for property in changed {
            if !push(property, of: config) { allOk = false }
        }

        if changed.isEmpty {
            Log.info("Dock config unchanged — skipped AppleScript")
        } else {
            let applied = changed.map { config.describe($0) }.joined(separator: " ")
            let status = allOk ? "" : " [some failed]"
            Log.info("Dock config applied: \(applied)\(status)")
        }

        // Snapshot what we applied — KVO will fire for our own changes,
        // and we compare against this to filter them out.
        lastAppliedConfig = config

        scheduleVerification(of: config, requested: changed)

        return allOk
    }

    // MARK: - Verification

    /// Reads the Dock back a moment after applying to find out what actually stuck.
    ///
    /// `allOk` above only says the AppleScript *ran*; System Events can accept a
    /// script and quietly not honour it, which is indistinguishable from success at
    /// the call site. Checking the result closes that blind spot — without it the
    /// app reports "applied" for changes that never happened.
    ///
    /// Asynchronous on purpose: the Dock settles slightly after the script returns,
    /// and `apply` has to stay synchronous for its callers.
    private func scheduleVerification(of config: DockConfiguration, requested: [DockProperty]) {
        pendingVerification?.cancel()
        pendingVerification = nil

        guard !requested.isEmpty else {
            lastApplyOutcome = .noWorkNeeded
            return
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingVerification = nil

            let actual = self.readSystemConfig()
            let outcome = DockApplyOutcome.verifying(
                config, against: actual, requested: requested)
            self.lastApplyOutcome = outcome

            // The echo baseline becomes what the Dock *holds*, not what it was asked
            // for. Left at the request, a property the Dock refused stays a standing
            // difference, and whether that difference then reaches the stored profile
            // depends on which of the two timers fires first — the guard in
            // `handleExternalChange` only covers the order production uses. The two
            // together make the order stop mattering. The stored profile is untouched
            // either way, so a later apply pushes the refused value again once macOS
            // is willing to take it.
            self.lastAppliedConfig = actual

            self.onApplyVerified?(outcome, actual)

            if outcome.isComplete {
                Log.info("Dock apply verified: \(outcome.summary)")
            } else {
                Log.error("\(outcome.summary) — AppleScript reported success but the setting did not land")
            }
        }

        pendingVerification = work
        DispatchQueue.main.asyncAfter(deadline: .now() + verificationDelay, execute: work)
    }

    /// Pushes one property to the Dock. Exhaustive on `DockProperty`, so a new
    /// setting cannot be added to the diff without also being given a way to apply.
    private func push(_ property: DockProperty, of config: DockConfiguration) -> Bool {
        switch property {
        case .position: return applyPosition(config.position)
        case .autohide: return applyAutohide(config.autohide)
        case .iconSize: return applyIconSize(config.iconSize)
        case .magnification: return applyMagnification(config.magnification)
        case .magnificationSize: return applyMagnificationSize(config.magnificationSize)
        case .minimizeEffect: return applyMinimizeEffect(config.minimizeEffect)
        case .animatesLaunch: return applyLaunchAnimation(config.animatesLaunch)
        case .showsRecents: return applyShowRecents(config.showsRecents)
        case .showsIndicators: return applyShowIndicators(config.showsIndicators)
        case .minimizesToApplication: return applyMinimizeToApplication(config.minimizesToApplication)
        case .menuBarAutoHide: return applyMenuBarAutoHide(config.menuBarAutoHide)
        case .doubleClickBehavior:
            return applyDoubleClickBehavior(config.doubleClickBehavior)
        }
    }

    // MARK: - System Change Observation

    public func startObservingSystemChanges() {
        stopObservingSystemChanges()

        lastAppliedConfig = readSystemConfig()

        let observer = DockPrefsObserver(
            defaults: openDefaults(), keys: DockPrefsObserver.dockKeys)
        observer.onChange = { [weak self] in
            self?.handleExternalChange()
        }
        observer.start()
        prefsObserver = observer

        // The menu bar sits in another domain, so one observer cannot see it. Without
        // this second one a person who hides the menu bar in System Settings would have
        // the change ignored — and then pushed back to what the profile says on the next
        // apply, undoing an edit they had just made.
        let globalObserver = DockPrefsObserver(
            defaults: openGlobalDefaults(), keys: DockPrefsObserver.globalKeys)
        globalObserver.onChange = { [weak self] in
            self?.handleExternalChange()
        }
        globalObserver.start()
        globalPrefsObserver = globalObserver

        // And the third: the popup's own value. Someone picking a position in System
        // Settings writes here, and only here — the hiding half may not move at all.
        let optionObserver = DockPrefsObserver(
            defaults: openDomain(Self.controlCentreDomain), keys: DockPrefsObserver.controlCentreKeys)
        optionObserver.onChange = { [weak self] in
            self?.handleExternalChange()
        }
        optionObserver.start()
        optionPrefsObserver = optionObserver

        Log.info("Dock system preferences observer started")
    }

    public func stopObservingSystemChanges() {
        pendingExternalCheck?.cancel()
        pendingExternalCheck = nil
        pendingVerification?.cancel()
        pendingVerification = nil
        prefsObserver?.stop()
        prefsObserver = nil
        globalPrefsObserver?.stop()
        globalPrefsObserver = nil
        optionPrefsObserver?.stop()
        optionPrefsObserver = nil
    }

    /// Debounced handler for KVO callbacks. System Settings may change
    /// multiple keys at once — wait 0.5s after the last change before reading.
    ///
    /// Nothing is read while an apply is still being verified. The echo test below
    /// compares the Dock against what we *asked* for, and in that window the Dock is
    /// only half way there, so a property it has not taken yet reads as somebody
    /// else's edit — and the half-applied state is then written into the stored
    /// profile. Measured, not hypothetical: a disconnect while an app was full screen
    /// had the Dock refuse `autohide`, this handler wrote `autohide=false` into the
    /// built-in profile 0.5s later, and every refresh afterwards found nothing to
    /// change, so the Dock stayed visible until the profile was edited by hand.
    /// Verification is the one place that knows what landed, and it reports a refusal
    /// without storing it, which is what the Principles ask for.
    ///
    /// The callback is dropped rather than rescheduled: run again after verification,
    /// it would compare against the requested config and reach the same wrong
    /// conclusion. The cost is an edit made in System Settings inside that one second,
    /// which is not adopted — the next apply pushes the profile's value over it.
    private func handleExternalChange() {
        pendingExternalCheck?.cancel()

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingExternalCheck = nil

            guard self.pendingVerification == nil else { return }

            let systemConfig = self.readSystemConfig()

            // No baseline means nobody is observing, which the three callers below make
            // impossible: `startObservingSystemChanges` seeds it before it creates them.
            // Unreachable from here, so this line's early return is uncovered by
            // construction — said plainly rather than given a value to report.
            guard let lastApplied = self.lastAppliedConfig else { return }

            // If the system config matches what we last applied (within tolerance),
            // this is our own change echoing back — ignore it.
            if systemConfig.approximatelyEquals(lastApplied) { return }

            self.lastAppliedConfig = systemConfig

            // Which properties moved, not just that something did. This is the one path
            // that rewrites a stored profile wholesale, and it was the one path whose
            // log line could not be read back afterwards to find out what it put there.
            let moved = systemConfig.differences(from: lastApplied)
            let described = moved.map { systemConfig.describe($0) }.joined(separator: " ")
            Log.info("External dock preferences change detected: \(described)")
            self.onExternalConfigChanged?(systemConfig, moved)
        }
        pendingExternalCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + externalChangeDebounce, execute: work)
    }

    // MARK: - Per-Property AppleScript

    private func applyPosition(_ position: DockPosition) -> Bool {
        runAppleScript(
            """
            tell application "System Events"
                tell dock preferences
                    set screen edge to \(position.appleScriptValue)
                end tell
            end tell
            """)
    }

    /// `genie` / `scale` go in unquoted — they are AppleScript enumerators, and
    /// quoting them turns the value into a string System Events will not accept.
    private func applyMinimizeEffect(_ effect: MinimizeEffect) -> Bool {
        runAppleScript(
            """
            tell application "System Events"
                tell dock preferences
                    set minimize effect to \(effect.rawValue)
                end tell
            end tell
            """)
    }

    private func applyShowRecents(_ shows: Bool) -> Bool {
        runAppleScript(
            """
            tell application "System Events"
                tell dock preferences
                    set show recents to \(shows)
                end tell
            end tell
            """)
    }

    private func applyShowIndicators(_ shows: Bool) -> Bool {
        runAppleScript(
            """
            tell application "System Events"
                tell dock preferences
                    set show indicators to \(shows)
                end tell
            end tell
            """)
    }

    private func applyMinimizeToApplication(_ minimizes: Bool) -> Bool {
        runAppleScript(
            """
            tell application "System Events"
                tell dock preferences
                    set minimize into application to \(minimizes)
                end tell
            end tell
            """)
    }

    /// Whether the displayed position and the half that does the hiding contradict
    /// each other. Nothing but an apply puts them back in step.
    private func menuBarHalvesDisagree() -> Bool {
        guard let hides = openGlobalDefaults()?.bool(forKey: "_HIHideMenuBar") else {
            return false
        }
        return hides != readSystemConfig().menuBarAutoHide.hidesOnDesktop
    }

    /// Writes both halves, because neither alone is the setting.
    ///
    /// System Events moves `_HIHideMenuBar`, which is what actually hides the menu bar
    /// but leaves the System Settings popup reading whatever it read before. The popup
    /// takes its value from `AutoHideMenuBarOption`, which changes the display and hides
    /// nothing. Writing one and not the other is how the app and the system came to
    /// disagree — measured both ways round.
    private func applyMenuBarAutoHide(_ option: MenuBarAutoHide) -> Bool {
        openDomain(Self.controlCentreDomain)?
            .set(option.optionValue, forKey: "AutoHideMenuBarOption")

        return runAppleScript(
            """
            tell application "System Events"
                tell dock preferences
                    set autohide menu bar to \(option.hidesOnDesktop)
                end tell
            end tell
            """)
    }

    /// Two paths, because the scripting dictionary is short of a value the system can
    /// hold.
    ///
    /// Three of the four behaviours have a word in `double click behavior`, so they go
    /// the way every other setting goes and are read back and reported with them.
    /// `Fill` has no word, so it is written into the global domain directly — the same
    /// half-and-half `applyMenuBarAutoHide` makes, and sound here for the same reason:
    /// no process has to be restarted for AppKit to see this key, which is what rules
    /// the trick out for `mineffect`.
    ///
    /// Said plainly rather than left to be discovered: a direct write reports no
    /// refusal. `DockApplyOutcome` can only speak for what passed through System
    /// Events, so choosing `Fill` gives up the refusal notice the other three keep.
    /// The read-back a second later still catches it not landing.
    private func applyDoubleClickBehavior(_ behavior: DoubleClickBehavior) -> Bool {
        guard let scriptValue = behavior.scriptValue else {
            guard let store = openGlobalDefaults() else {
                Log.error(
                    "Cannot open \(globalSuiteName) — \(behavior.displayName) not applied")
                return false
            }
            store.set(behavior.systemValue, forKey: Self.doubleClickKey)
            return true
        }

        return runAppleScript(
            """
            tell application "System Events"
                tell dock preferences
                    set double click behavior to \(scriptValue)
                end tell
            end tell
            """)
    }

    private func applyLaunchAnimation(_ animates: Bool) -> Bool {
        runAppleScript(
            """
            tell application "System Events"
                tell dock preferences
                    set animate to \(animates)
                end tell
            end tell
            """)
    }

    private func applyAutohide(_ autohide: Bool) -> Bool {
        runAppleScript(
            """
            tell application "System Events"
                tell dock preferences
                    set autohide to \(autohide)
                end tell
            end tell
            """)
    }

    private func applyIconSize(_ scale: Double) -> Bool {
        runAppleScript(
            """
            tell application "System Events"
                tell dock preferences
                    set dock size to \(scale)
                end tell
            end tell
            """)
    }

    private func applyMagnification(_ enabled: Bool) -> Bool {
        runAppleScript(
            """
            tell application "System Events"
                tell dock preferences
                    set magnification to \(enabled)
                end tell
            end tell
            """)
    }

    private func applyMagnificationSize(_ scale: Double) -> Bool {
        runAppleScript(
            """
            tell application "System Events"
                tell dock preferences
                    set magnification size to \(scale)
                end tell
            end tell
            """)
    }

    // MARK: - Private

    @discardableResult
    private func runAppleScript(_ source: String) -> Bool {
        runScript(source)
    }

    /// The real System Events call. Note what it can and cannot tell you: a `false`
    /// here means the script itself failed, never that the Dock declined to honour
    /// a script that ran fine. That second case is what `scheduleVerification` is for.
    ///
    /// Internal rather than private so a test can run it with a script that touches
    /// nothing — every other path through the controller injects `runScript`.
    static func executeAppleScript(_ source: String) -> Bool {
        let script = NSAppleScript(source: source)
        var error: NSDictionary?
        script?.executeAndReturnError(&error)
        if let error = error {
            Log.error("AppleScript error: \(error[NSAppleScript.errorMessage] ?? "unknown") — script: \(source)")
            return false
        }
        return true
    }
}

// MARK: - Dock Preferences KVO Observer

/// Observes `com.apple.dock` UserDefaults keys via KVO.
/// When any process (System Settings, `defaults write`) changes dock preferences,
/// `cfprefsd` delivers KVO callbacks. This is a small NSObject helper so that
/// DockController itself doesn't need to inherit from NSObject.
@MainActor
private final class DockPrefsObserver: NSObject {

    var onChange: (() -> Void)?

    /// Accessed from deinit (nonisolated) — must be nonisolated(unsafe).
    private nonisolated(unsafe) var observedDefaults: UserDefaults?

    /// The Dock's own keys. Every setting but one lives here.
    static let dockKeys = [
        "autohide", "orientation", "tilesize",
        "magnification", "largesize",
        "mineffect", "launchanim", "show-recents",
        "show-process-indicators", "minimize-to-application",
    ]

    /// `NSGlobalDomain`'s share — just the menu bar, which is not the Dock's setting
    /// even though System Events files it under `dock preferences`.
    static let globalKeys = ["_HIHideMenuBar", DockController.doubleClickKey]

    /// Control Centre's share — the half System Settings shows.
    static let controlCentreKeys = ["AutoHideMenuBarOption"]

    private let watchedKeys: [String]

    /// Thread-safe flag — accessed from deinit (nonisolated) and @MainActor methods.
    private nonisolated(unsafe) var isObserving = false

    /// The store to watch — supplied by the controller so both read the same one.
    private let defaults: UserDefaults?

    init(defaults: UserDefaults?, keys: [String]) {
        self.defaults = defaults
        self.watchedKeys = keys
    }

    func start() {
        guard let defaults else { return }
        observedDefaults = defaults
        for key in watchedKeys {
            defaults.addObserver(self, forKeyPath: key, options: [.new], context: nil)
        }
        isObserving = true
    }

    func stop() {
        guard isObserving, let defaults = observedDefaults else { return }
        isObserving = false
        for key in watchedKeys {
            defaults.removeObserver(self, forKeyPath: key)
        }
        observedDefaults = nil
    }

    override nonisolated func observeValue(
        forKeyPath keyPath: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        DispatchQueue.main.async { @MainActor [weak self] in
            self?.onChange?()
        }
    }

    deinit {
        // Safety: remove observers if stop() wasn't called.
        guard isObserving, let defaults = observedDefaults else { return }
        for key in watchedKeys {
            defaults.removeObserver(self, forKeyPath: key)
        }
    }
}

// MARK: - Position Helpers

fileprivate extension DockPosition {
    /// Value for AppleScript `screen edge` property
    var appleScriptValue: String {
        switch self {
        case .bottom: return "bottom"
        case .left: return "left"
        case .right: return "right"
        }
    }
}
