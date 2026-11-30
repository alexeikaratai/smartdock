import AppKit
import Foundation

// MARK: - Dock Position

public enum DockPosition: String, CaseIterable, Sendable {
    case bottom
    case left
    case right

    public var displayName: String {
        switch self {
        case .bottom: return "Bottom"
        case .left: return "Left"
        case .right: return "Right"
        }
    }
}

// MARK: - Minimize Effect

/// How a window animates as it minimises into the Dock.
///
/// Only the two effects System Events actually exposes. macOS also carries a
/// hidden `suck` effect reachable through `defaults write`, but it is absent from
/// the scripting dictionary — setting it would mean writing the Dock's preferences
/// behind its back and restarting it, which is the one thing this app never does.
public enum MinimizeEffect: String, CaseIterable, Sendable {
    case genie
    case scale

    public var displayName: String {
        switch self {
        case .genie: return "Genie"
        case .scale: return "Scale"
        }
    }
}

// MARK: - Menu Bar Auto-Hide

/// The four positions macOS offers for "Automatically hide and show the menu bar",
/// in the order System Settings lists them.
///
/// Two stores back this, and they disagree by design — measured, not assumed:
/// `AutoHideMenuBarOption` in `com.apple.controlcenter` is what the System Settings
/// popup *displays*, while `_HIHideMenuBar` in the global domain is what actually
/// hides the menu bar. Writing one leaves the other alone: setting the option to
/// "Always" moved the popup and hid nothing, and hiding through System Events left
/// the popup reading "In Full Screen Only". Applying a position therefore writes
/// both, or the app and the system tell the person different stories.
public enum MenuBarAutoHide: String, CaseIterable, Sendable {
    case always
    case onDesktop
    case inFullScreen
    case never

    /// How System Settings words it.
    public var displayName: String {
        switch self {
        case .always: return "Always"
        case .onDesktop: return "On Desktop Only"
        case .inFullScreen: return "In Full Screen Only"
        case .never: return "Never"
        }
    }

    /// The value `AutoHideMenuBarOption` carries — the popup's own index.
    public var optionValue: Int {
        switch self {
        case .always: return 0
        case .onDesktop: return 1
        case .inFullScreen: return 2
        case .never: return 3
        }
    }

    /// Whether the menu bar hides while an ordinary window is in front, which is the
    /// half `_HIHideMenuBar` controls. The full-screen half is macOS's own business:
    /// nothing we can write moves it.
    public var hidesOnDesktop: Bool {
        switch self {
        case .always, .onDesktop: return true
        case .inFullScreen, .never: return false
        }
    }

    public init?(optionValue: Int) {
        guard let match = Self.allCases.first(where: { $0.optionValue == optionValue }) else {
            return nil
        }
        self = match
    }
}

// MARK: - Double-Click Behaviour

/// What a double-click on a window's title bar does — "Double-click a window's title
/// bar to" in System Settings.
///
/// The odd one out twice over, and in a different way from `MenuBarAutoHide`. It is
/// stored outside `com.apple.dock`, in the global domain, under
/// `AppleActionOnDoubleClick`; and the scripting dictionary is **behind the system**.
/// System Events' `double click behavior` enumeration knows three values —
/// `minimize`, `zoom`, `off` — while the stored key carries a fourth, `Fill`, which
/// arrived with window tiling and never reached the dictionary. Measured, not
/// recalled: `Minimize`, `Maximize`, `Fill` and `None` are the four strings the
/// Desktop & Dock settings pane carries, and this machine held `Fill` — a value no
/// AppleScript can name.
///
/// So `Fill` is written straight into its domain and the other three go through
/// System Events, the same split `applyMenuBarAutoHide` already makes. This is
/// **not** the hidden `suck` effect that `MinimizeEffect` above refuses: `mineffect`
/// belongs to the Dock, where writing behind its back means restarting it, while this
/// key is read by AppKit in each application and needs no process restarted. The
/// distinction is the whole reason one is supported and the other is not.
public enum DoubleClickBehavior: String, CaseIterable, Sendable {
    case fill
    case zoom
    case minimize
    /// Not `none`: that name collides with `Optional.none`, so `with(...)`'s optional
    /// parameter could not tell "do nothing" from "leave unchanged".
    case doNothing

    /// How System Settings words it.
    public var displayName: String {
        switch self {
        case .fill: return "Fill"
        case .zoom: return "Zoom"
        case .minimize: return "Minimize"
        case .doNothing: return "Do Nothing"
        }
    }

    /// The string `AppleActionOnDoubleClick` carries.
    ///
    /// Spelled out rather than derived from the case name, because two of the four do
    /// not match: what the popup calls "Zoom" the system stores as `Maximize`, and
    /// "Do Nothing" is `None`.
    public var systemValue: String {
        switch self {
        case .fill: return "Fill"
        case .zoom: return "Maximize"
        case .minimize: return "Minimize"
        case .doNothing: return "None"
        }
    }

    /// What System Events calls this, or `nil` where it has no word for it.
    ///
    /// `nil` is not a failure — it is the signal to write the domain directly, and the
    /// reason `applyDoubleClickBehavior` has two paths at all.
    public var scriptValue: String? {
        switch self {
        case .fill: return nil
        case .zoom: return "zoom"
        case .minimize: return "minimize"
        case .doNothing: return "off"
        }
    }

    public init?(systemValue: String) {
        guard let match = Self.allCases.first(where: { $0.systemValue == systemValue }) else {
            return nil
        }
        self = match
    }
}

// MARK: - Dock Configuration

/// Full set of Dock preferences for a given mode (external / built-in).
/// Sizes use the same 0.0–1.0 scale as macOS System Events / dock preferences.
/// This avoids pixel→scale→pixel rounding issues.
public struct DockConfiguration: Equatable, Sendable {
    public let autohide: Bool
    public let position: DockPosition
    public let iconSize: Double  // 0.0...1.0, default ~0.29 (48px)
    public let magnification: Bool
    public let magnificationSize: Double  // 0.0...1.0, default ~0.43 (64px)
    public let minimizeEffect: MinimizeEffect
    /// "Animate opening applications" — `animate` in System Events, `launchanim`
    /// in `com.apple.dock`. Named as an assertion rather than copying either, since
    /// a bare `animate` says nothing about what is animated.
    public let animatesLaunch: Bool
    /// "Show suggested and recent apps in Dock" — `show recents` in System Events,
    /// `show-recents` in `com.apple.dock`. macOS ships with it **on**, so an absent
    /// key means `true`.
    public let showsRecents: Bool
    /// "Show indicators for open applications" — `show indicators` in System Events,
    /// `show-process-indicators` in `com.apple.dock`. On by default; an absent key
    /// means `true` (measured: with the key deleted, System Events reports `true`).
    public let showsIndicators: Bool
    /// "Minimize windows into application icon" — `minimize into application` in
    /// System Events, `minimize-to-application` in `com.apple.dock`. Off by default;
    /// an absent key means `false`.
    public let minimizesToApplication: Bool
    /// "Automatically hide and show the menu bar" — the four-position popup, not a
    /// checkbox. Neither of the two keys behind it lives in `com.apple.dock`, which is
    /// why the controller opens two further domains and watches them. `inFullScreen` is
    /// the default: measured on an account that had never touched the setting.
    public let menuBarAutoHide: MenuBarAutoHide
    /// "Double-click a window's title bar to" — `double click behavior` in System
    /// Events, `AppleActionOnDoubleClick` in the global domain. The third store this
    /// app reaches outside `com.apple.dock`, and the only setting whose scripting
    /// enumeration is missing a value the system can hold.
    ///
    /// `doNothing` is the default, and it was measured rather than assumed: with
    /// `AppleActionOnDoubleClick` deleted, a double-click on a title bar does nothing
    /// at all. The machine this was found on *held* `Fill`, which is a different
    /// question and the one a first guess answers wrongly — a struct default copied
    /// from whatever the developer's Mac happens to store is not the absent-key
    /// default, and the two disagreed here.
    public let doubleClickBehavior: DoubleClickBehavior

    public init(
        autohide: Bool = false,
        position: DockPosition = .bottom,
        iconSize: Double = 0.2857,
        magnification: Bool = false,
        magnificationSize: Double = 0.4286,
        minimizeEffect: MinimizeEffect = .genie,
        animatesLaunch: Bool = true,
        showsRecents: Bool = true,
        showsIndicators: Bool = true,
        minimizesToApplication: Bool = false,
        menuBarAutoHide: MenuBarAutoHide = .inFullScreen,
        doubleClickBehavior: DoubleClickBehavior = .doNothing
    ) {
        self.autohide = autohide
        self.position = position
        self.iconSize = iconSize.clamped(to: 0.0...1.0)
        self.magnification = magnification
        self.magnificationSize = magnificationSize.clamped(to: 0.0...1.0)
        self.minimizeEffect = minimizeEffect
        self.animatesLaunch = animatesLaunch
        self.showsRecents = showsRecents
        self.showsIndicators = showsIndicators
        self.minimizesToApplication = minimizesToApplication
        self.menuBarAutoHide = menuBarAutoHide
        self.doubleClickBehavior = doubleClickBehavior
    }

    /// A copy with some properties replaced and the rest carried over.
    ///
    /// Exists because rebuilding the struct field by field at a call site silently
    /// drops whatever that site has not heard of yet: the auto-hide toggle did
    /// exactly that to `minimizeEffect` and `animatesLaunch` the day they were
    /// added, resetting both every time someone hid the Dock. Anything omitted here
    /// keeps its current value, so a property added later is preserved by default
    /// instead of being lost by default.
    public func with(
        autohide: Bool? = nil,
        position: DockPosition? = nil,
        iconSize: Double? = nil,
        magnification: Bool? = nil,
        magnificationSize: Double? = nil,
        minimizeEffect: MinimizeEffect? = nil,
        animatesLaunch: Bool? = nil,
        showsRecents: Bool? = nil,
        showsIndicators: Bool? = nil,
        minimizesToApplication: Bool? = nil,
        menuBarAutoHide: MenuBarAutoHide? = nil,
        doubleClickBehavior: DoubleClickBehavior? = nil
    ) -> DockConfiguration {
        DockConfiguration(
            autohide: autohide ?? self.autohide,
            position: position ?? self.position,
            iconSize: iconSize ?? self.iconSize,
            magnification: magnification ?? self.magnification,
            magnificationSize: magnificationSize ?? self.magnificationSize,
            minimizeEffect: minimizeEffect ?? self.minimizeEffect,
            animatesLaunch: animatesLaunch ?? self.animatesLaunch,
            showsRecents: showsRecents ?? self.showsRecents,
            showsIndicators: showsIndicators ?? self.showsIndicators,
            minimizesToApplication: minimizesToApplication ?? self.minimizesToApplication,
            menuBarAutoHide: menuBarAutoHide ?? self.menuBarAutoHide,
            doubleClickBehavior: doubleClickBehavior ?? self.doubleClickBehavior
        )
    }

    /// `self` with each of `properties` taken from `other`, everything else untouched.
    ///
    /// The merge the sync-from-system path needs. Assigning the whole live config was
    /// the corner the Principles left open: once macOS has refused something the Dock
    /// carries the refusal, so an edit to one setting in System Settings arrived with
    /// the refused value alongside it and `prefs[activeProfile] = config` wrote both.
    /// Taking only what moved leaves the refusal where the apply path already leaves
    /// it — in the profile, waiting for conditions that allow it.
    ///
    /// Exhaustive on purpose, and it is the second place that needed this shape: the
    /// test mock had its own copy, deciding which properties a refusal takes back. Two
    /// hand-written lists of the same twelve properties is the drift this codebase keeps
    /// paying for, so there is one, and a property added without a line here does not
    /// compile.
    public func with(
        _ properties: [DockProperty], from other: DockConfiguration
    ) -> DockConfiguration {
        properties.reduce(self) { result, property in
            switch property {
            case .position: result.with(position: other.position)
            case .autohide: result.with(autohide: other.autohide)
            case .iconSize: result.with(iconSize: other.iconSize)
            case .magnification: result.with(magnification: other.magnification)
            case .magnificationSize: result.with(magnificationSize: other.magnificationSize)
            case .minimizeEffect: result.with(minimizeEffect: other.minimizeEffect)
            case .animatesLaunch: result.with(animatesLaunch: other.animatesLaunch)
            case .showsRecents: result.with(showsRecents: other.showsRecents)
            case .showsIndicators: result.with(showsIndicators: other.showsIndicators)
            case .minimizesToApplication:
                result.with(minimizesToApplication: other.minimizesToApplication)
            case .menuBarAutoHide: result.with(menuBarAutoHide: other.menuBarAutoHide)
            case .doubleClickBehavior:
                result.with(doubleClickBehavior: other.doubleClickBehavior)
            }
        }
    }

    /// Convert pixel value (16–128) to scale (0.0–1.0).
    public static func pixelsToScale(_ pixels: Int) -> Double {
        let clamped = Double(Swift.max(16, Swift.min(128, pixels)))
        return (clamped - 16.0) / (128.0 - 16.0)
    }

    /// Convert scale (0.0–1.0) to approximate pixel value (16–128).
    /// For display purposes only — the canonical value is the scale.
    public static func scaleToPixels(_ scale: Double) -> Int {
        Int((scale * 112.0 + 16.0).rounded())
    }

    /// How far two size values may drift and still count as the same setting.
    ///
    /// Sizes round-trip through the Dock as integer pixels, so a value written as
    /// 0.2857 reads back slightly different. 0.01 scale ≈ 1px. Defined once because
    /// `approximatelyEquals` and `differences(from:)` must agree exactly — one says
    /// "nothing changed", the other says "nothing to apply", and a mismatch between
    /// them makes the app mistake its own no-op for someone else's edit.
    public static let sizeTolerance = 0.01

    /// Compare with tolerance for size fields.
    /// Used by system sync to detect real changes vs rounding noise.
    ///
    /// Asks `differences(from:)` rather than comparing the fields itself. It used to
    /// spell out nine equalities, the size tolerance and the magnification guard —
    /// a second copy of the list `differences` already holds, which `sizeTolerance`
    /// above says must agree with it *exactly*. It drifted the day a twelfth property
    /// arrived: `doubleClickBehavior` reached the diff and not this list, so the
    /// observer took a real System Settings edit for SmartDock's own echo and dropped
    /// it, and the next apply would have pushed the profile's old value back over it.
    /// Nothing warned — the note saying the two must agree was the only guard, and a
    /// note cannot fail a build. One list now, so there is nothing left to drift.
    public func approximatelyEquals(_ other: DockConfiguration) -> Bool {
        differences(from: other).isEmpty
    }
}

// MARK: - Dock Property

/// A single Dock setting that can be pushed to the system.
///
/// Each is applied by its own AppleScript block, so one failing does not stop
/// the others — which is why this is a list of independent properties rather
/// than one all-or-nothing write.
public enum DockProperty: String, CaseIterable, Sendable {
    case position
    case autohide
    case iconSize
    case magnification
    case magnificationSize
    case minimizeEffect
    case animatesLaunch
    case showsRecents
    case showsIndicators
    case minimizesToApplication
    case menuBarAutoHide
    case doubleClickBehavior

    /// How to name this setting to a person. The raw values are camelCase keys
    /// meant for logs and diagnostics; `iconSize` in a menu would read as a typo.
    public var displayName: String {
        switch self {
        case .position: return "position"
        case .autohide: return "auto-hide"
        case .iconSize: return "icon size"
        case .magnification: return "magnification"
        case .magnificationSize: return "magnification size"
        case .minimizeEffect: return "minimize effect"
        case .animatesLaunch: return "launch animation"
        case .showsRecents: return "recent applications"
        case .showsIndicators: return "app indicators"
        case .minimizesToApplication: return "minimize into application"
        case .menuBarAutoHide: return "menu bar auto-hide"
        case .doubleClickBehavior: return "title bar double-click"
        }
    }
}

// MARK: - Diffing

public extension DockConfiguration {

    /// The properties of this config that differ from `current`, in the order they
    /// should be applied.
    ///
    /// An empty result means the Dock already matches and no AppleScript needs to
    /// run at all — which is what keeps frequent re-applies (wake, refresh, display
    /// change) from making the Dock flash.
    ///
    /// Kept pure and separate from the AppleScript that carries it out: the decision
    /// of *what* to change is the part with edge cases worth testing, and it cannot
    /// be exercised through a controller that talks to the real System Events.
    func differences(from current: DockConfiguration) -> [DockProperty] {
        var changed: [DockProperty] = []

        if position != current.position { changed.append(.position) }
        if autohide != current.autohide { changed.append(.autohide) }
        if abs(iconSize - current.iconSize) > Self.sizeTolerance { changed.append(.iconSize) }
        if magnification != current.magnification { changed.append(.magnification) }

        // Only meaningful while magnification is on. Setting it otherwise would
        // make the Dock flash for a value the user cannot see.
        if magnification, abs(magnificationSize - current.magnificationSize) > Self.sizeTolerance {
            changed.append(.magnificationSize)
        }

        if minimizeEffect != current.minimizeEffect { changed.append(.minimizeEffect) }
        if animatesLaunch != current.animatesLaunch { changed.append(.animatesLaunch) }
        if showsRecents != current.showsRecents { changed.append(.showsRecents) }
        if showsIndicators != current.showsIndicators { changed.append(.showsIndicators) }
        if minimizesToApplication != current.minimizesToApplication {
            changed.append(.minimizesToApplication)
        }
        if menuBarAutoHide != current.menuBarAutoHide { changed.append(.menuBarAutoHide) }
        if doubleClickBehavior != current.doubleClickBehavior {
            changed.append(.doubleClickBehavior)
        }

        return changed
    }

    /// The value this config carries for `property`, rendered for logs.
    func describe(_ property: DockProperty) -> String {
        switch property {
        case .position: return "position=\(position.rawValue)"
        case .autohide: return "autohide=\(autohide)"
        case .iconSize: return "size=\(String(format: "%.3f", iconSize))"
        case .magnification: return "magnification=\(magnification)"
        case .magnificationSize: return "magSize=\(String(format: "%.3f", magnificationSize))"
        case .minimizeEffect: return "minimizeEffect=\(minimizeEffect.rawValue)"
        case .animatesLaunch: return "animatesLaunch=\(animatesLaunch)"
        case .showsRecents: return "showsRecents=\(showsRecents)"
        case .showsIndicators: return "showsIndicators=\(showsIndicators)"
        case .minimizesToApplication: return "minimizesToApplication=\(minimizesToApplication)"
        case .menuBarAutoHide: return "menuBarAutoHide=\(menuBarAutoHide.rawValue)"
        case .doubleClickBehavior:
            return "doubleClickBehavior=\(doubleClickBehavior.rawValue)"
        }
    }
}

// MARK: - Hotkey Binding

/// Stores a keyboard shortcut: modifier flags + virtual key code + display name.
public struct HotkeyBinding: Equatable, Sendable {
    public let keyCode: UInt16
    public let modifiers: UInt  // NSEvent.ModifierFlags.rawValue
    public let displayName: String  // from charactersIgnoringModifiers, e.g. "H"

    public init(keyCode: UInt16, modifiers: UInt, displayName: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.displayName = displayName
    }
}

// MARK: - Hotkey Matching & Display

public extension HotkeyBinding {

    /// The only modifiers a binding ever stores or matches against.
    ///
    /// CapsLock, Fn and numeric-pad ride along on ordinary key events, so a
    /// binding recorded while one of them was set would never match once it
    /// cleared. Recording and matching must reduce flags through this same
    /// mask — that is why it lives here instead of at each call site.
    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    /// Reduces raw event flags to the modifiers a binding stores.
    static func normalize(_ flags: NSEvent.ModifierFlags) -> UInt {
        flags.intersection(relevantModifiers).rawValue
    }

    /// Whether the flags carry a modifier strong enough to bind to.
    /// Shift alone is rejected — a bare (or shifted) letter would swallow typing.
    static func hasRequiredModifier(_ flags: NSEvent.ModifierFlags) -> Bool {
        !flags.intersection([.command, .option, .control]).isEmpty
    }

    /// Whether this binding fires for the given key event values.
    func matches(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        self.keyCode == keyCode && self.modifiers == Self.normalize(modifiers)
    }

    /// Human-readable form in standard macOS modifier order, e.g. `⌃⌥H`.
    var displayString: String {
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        var parts: [String] = []
        if flags.contains(.control) { parts.append("⌃") }
        if flags.contains(.option) { parts.append("⌥") }
        if flags.contains(.shift) { parts.append("⇧") }
        if flags.contains(.command) { parts.append("⌘") }
        parts.append(displayName)
        return parts.joined()
    }
}

// MARK: - User Preferences

/// Persists user preferences for both modes using UserDefaults.
@MainActor
public final class UserPreferences {

    public static let shared = UserPreferences()

    private let defaults: UserDefaults
    private let prefix = "com.smartdock"

    /// The store this reads and writes.
    ///
    /// Injectable — and deliberately `internal`, so the app can only ever reach
    /// `shared` while tests can hand each case its own scratch domain. Sharing
    /// `UserDefaults.standard` is what made tests trample each other and forced
    /// the whole suite to run sequentially; with a domain per test there is no
    /// shared state left to serialize around.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Backfill

    /// Fills settings a saved profile predates, taking them from the Dock as it is
    /// right now instead of from `DockConfiguration`'s defaults.
    ///
    /// Without this, upgrading restyles the Dock: a profile written before
    /// `minimizeEffect` and `animatesLaunch` existed reads back as genie with
    /// animation on, and the first apply pushes both at a user who had deliberately
    /// chosen Scale with animation off. Only absent keys are written — a profile
    /// that already carries a choice keeps it, otherwise every launch would
    /// overwrite the profile with whatever the Dock happened to hold.
    ///
    /// Every property is covered because the loop walks `DockProperty.allCases` and
    /// seeds through the same exhaustive `store` that `save` uses. It used to name five
    /// of the ten by hand, which meant the next property added would arrive at an
    /// existing profile as a struct default — the exact restyling this exists to stop,
    /// and nothing would have failed to build. `DiagnosticReport` had the same fault
    /// with the same property, `showsRecents`, and went two releases unreported.
    ///
    /// Separate from `initializeDefaultsIfNeeded`, which only ever runs before the
    /// first profile exists and so can never reach an upgrading install.
    public func backfillMissingSettings(from systemConfig: DockConfiguration) {
        guard isConfigured else { return }

        for profile in ["external", "builtin"] {
            guard defaults.object(forKey: storageKey(profile, .autohide)) != nil else { continue }

            for property in DockProperty.allCases {
                let storage = storageKey(profile, property)
                guard defaults.object(forKey: storage) == nil else { continue }
                store(property, of: systemConfig, forKey: storage)
            }
        }
    }

    // MARK: - First Launch

    /// On first launch (no saved preferences), both profiles become the Dock
    /// exactly as the person has it. Nothing changes until they edit one.
    ///
    /// This used to force auto-hide off for the external profile and on for the
    /// built-in one, so the first thing SmartDock did on a machine was move a Dock
    /// nobody had asked it to — a value the user never chose has to come from
    /// their system, not from our defaults. The first apply is now a no-op: the
    /// profile equals the Dock, so there is no diff and no script runs.
    public func initializeDefaultsIfNeeded(from systemConfig: DockConfiguration) {
        guard !isConfigured else { return }

        for profile in DockProfile.allCases {
            self[profile] = systemConfig
        }

        Log.info(
            "First launch — both profiles seeded from the Dock as it is: "
                + "position=\(systemConfig.position.rawValue) autohide=\(systemConfig.autohide) "
                + "size=\(systemConfig.iconSize)")
    }

    /// Whether any preferences have been saved (either mode).
    public var isConfigured: Bool {
        defaults.object(forKey: "\(prefix).external.autohide") != nil
            || defaults.object(forKey: "\(prefix).builtin.autohide") != nil
    }

    // MARK: - External Monitor Config

    public var externalConfig: DockConfiguration {
        get { load(key: "external") ?? DockConfiguration(autohide: false) }
        set { save(newValue, key: "external") }
    }

    // MARK: - Built-in Display Config

    public var builtinConfig: DockConfiguration {
        get { load(key: "builtin") ?? DockConfiguration(autohide: true) }
        set { save(newValue, key: "builtin") }
    }

    /// The profile's configuration by name, so a caller holding a `DockProfile`
    /// never has to spell `if external { externalConfig } else { builtinConfig }`
    /// — that branch was written in four files before this existed.
    public subscript(profile: DockProfile) -> DockConfiguration {
        get {
            switch profile {
            case .external: externalConfig
            case .builtin: builtinConfig
            }
        }
        set {
            switch profile {
            case .external: externalConfig = newValue
            case .builtin: builtinConfig = newValue
            }
        }
    }

    // MARK: - Notifications

    public var notificationsEnabled: Bool {
        get { defaults.bool(forKey: "\(prefix).notificationsEnabled") }
        set { defaults.set(newValue, forKey: "\(prefix).notificationsEnabled") }
    }

    // MARK: - System Sync

    public var syncFromSystemEnabled: Bool {
        get {
            // Default true — sync enabled unless explicitly disabled.
            defaults.object(forKey: "\(prefix).syncFromSystem") == nil
                ? true
                : defaults.bool(forKey: "\(prefix).syncFromSystem")
        }
        set { defaults.set(newValue, forKey: "\(prefix).syncFromSystem") }
    }

    // MARK: - Onboarding

    public var hasSeenOnboarding: Bool {
        get { defaults.bool(forKey: "\(prefix).hasSeenOnboarding") }
        set { defaults.set(newValue, forKey: "\(prefix).hasSeenOnboarding") }
    }

    public var hasPromptedAccessibility: Bool {
        get { defaults.bool(forKey: "\(prefix).hasPromptedAccessibility") }
        set { defaults.set(newValue, forKey: "\(prefix).hasPromptedAccessibility") }
    }

    /// Set after Reset Permission flow — tells next launch to open Shortcuts tab,
    /// open System Settings, and watch for Accessibility grant to auto-restart.
    public var pendingAccessibilityGrant: Bool {
        get { defaults.bool(forKey: "\(prefix).pendingAccessibilityGrant") }
        set { defaults.set(newValue, forKey: "\(prefix).pendingAccessibilityGrant") }
    }

    // MARK: - Hotkeys

    public func hotkey(for action: String) -> HotkeyBinding? {
        let keyCodeKey = "\(prefix).hotkey.\(action).keyCode"
        guard defaults.object(forKey: keyCodeKey) != nil else { return nil }
        return HotkeyBinding(
            keyCode: UInt16(defaults.integer(forKey: keyCodeKey)),
            modifiers: UInt(defaults.integer(forKey: "\(prefix).hotkey.\(action).modifiers")),
            displayName: defaults.string(forKey: "\(prefix).hotkey.\(action).displayName") ?? "?"
        )
    }

    public func setHotkey(_ binding: HotkeyBinding?, for action: String) {
        let keyCodeKey = "\(prefix).hotkey.\(action).keyCode"
        let modifiersKey = "\(prefix).hotkey.\(action).modifiers"
        let displayNameKey = "\(prefix).hotkey.\(action).displayName"
        if let binding {
            defaults.set(Int(binding.keyCode), forKey: keyCodeKey)
            defaults.set(Int(binding.modifiers), forKey: modifiersKey)
            defaults.set(binding.displayName, forKey: displayNameKey)
        } else {
            defaults.removeObject(forKey: keyCodeKey)
            defaults.removeObject(forKey: modifiersKey)
            defaults.removeObject(forKey: displayNameKey)
        }
    }

    // MARK: - Migration

    /// Migrate old integer pixel values to new scale format.
    public func migrateIfNeeded() {
        migrateMode("external")
        migrateMode("builtin")
    }

    private func migrateMode(_ key: String) {
        // Old format stored pixels (16–128). New format stores a 0.0–1.0 scale, so
        // anything above 1 is still in the old units and needs converting.
        //
        // Reading as `Double` covers both spellings: UserDefaults keeps numbers as
        // `NSNumber`, which bridges to `Double` whether the value was written as an
        // integer or not. A separate `as? Int` branch used to sit here and could
        // never run.
        for property in [DockProperty.iconSize, .magnificationSize] {
            let storage = storageKey(key, property)
            guard let pixels = defaults.object(forKey: storage) as? Double, pixels > 1.0 else {
                continue
            }
            defaults.set(DockConfiguration.pixelsToScale(Int(pixels)), forKey: storage)
        }

        // 2.9.0 stored the menu bar as a checkbox, under `autohideMenuBar`. The setting
        // it stood for turned out to be four-way, so the property was renamed and that
        // key is no longer read by anything — remove it rather than leave a value in
        // someone's preferences that nothing will ever look at again. Its replacement is
        // absent afterwards, so `backfillMissingSettings` seeds it from the live system,
        // which is the right source for a position the person was never offered.
        defaults.removeObject(forKey: "\(prefix).\(key).autohideMenuBar")
    }

    // MARK: - Persistence

    /// Where one property of one profile lives.
    ///
    /// Every read and write of a profile goes through here, so the stored key is
    /// spelled once instead of in each of `save`, `load`, `backfillMissingSettings`
    /// and `migrateMode`. The spelling happens to equal `DockProperty.rawValue`, and
    /// `storedKeysStillMatchTheirPropertyNames` pins that — but this stays a function
    /// rather than becoming `property.rawValue` at the call sites, because those raw
    /// values are also log and diagnostic text. Renaming a case to read better in a
    /// report must not orphan every key already written to disk.
    private func storageKey(_ profile: String, _ property: DockProperty) -> String {
        "\(prefix).\(profile).\(property.rawValue)"
    }

    /// Writes one property's value.
    ///
    /// Exhaustive on `DockProperty`, so a new setting does not compile until this
    /// knows how to store it — and saving a profile and backfilling one share the
    /// single switch rather than each carrying its own list. `backfillMissingSettings`
    /// used to carry a list of its own, five of the ten properties long.
    private func store(
        _ property: DockProperty, of config: DockConfiguration, forKey storage: String
    ) {
        switch property {
        case .autohide: defaults.set(config.autohide, forKey: storage)
        case .position: defaults.set(config.position.rawValue, forKey: storage)
        case .iconSize: defaults.set(config.iconSize, forKey: storage)
        case .magnification: defaults.set(config.magnification, forKey: storage)
        case .magnificationSize: defaults.set(config.magnificationSize, forKey: storage)
        case .minimizeEffect: defaults.set(config.minimizeEffect.rawValue, forKey: storage)
        case .animatesLaunch: defaults.set(config.animatesLaunch, forKey: storage)
        case .showsRecents: defaults.set(config.showsRecents, forKey: storage)
        case .showsIndicators: defaults.set(config.showsIndicators, forKey: storage)
        case .minimizesToApplication:
            defaults.set(config.minimizesToApplication, forKey: storage)
        case .menuBarAutoHide: defaults.set(config.menuBarAutoHide.rawValue, forKey: storage)
        case .doubleClickBehavior:
            defaults.set(config.doubleClickBehavior.rawValue, forKey: storage)
        }
    }

    /// Reads one property back onto `config`, leaving it untouched when the key is
    /// absent so the struct default stands.
    ///
    /// That guard is the whole absent-key rule, in one place rather than restated per
    /// field. The loader used to spell it out ten times and got two of them wrong: the
    /// sizes were recovered with `value > 0`, which cannot tell a Dock someone
    /// deliberately set to its 16px minimum (scale 0.0) from a key that was never
    /// written, so the smallest Dock macOS offers could not be kept.
    ///
    /// A value that no longer decodes — a position or effect from a future version —
    /// passes `nil` to `with`, which keeps the default for the same reason.
    private func restore(
        _ property: DockProperty, into config: DockConfiguration, from profile: String
    ) -> DockConfiguration {
        let storage = storageKey(profile, property)
        guard defaults.object(forKey: storage) != nil else { return config }

        switch property {
        case .autohide:
            return config.with(autohide: defaults.bool(forKey: storage))
        case .position:
            return config.with(
                position: DockPosition(rawValue: defaults.string(forKey: storage) ?? ""))
        case .iconSize:
            return config.with(iconSize: defaults.double(forKey: storage))
        case .magnification:
            return config.with(magnification: defaults.bool(forKey: storage))
        case .magnificationSize:
            return config.with(magnificationSize: defaults.double(forKey: storage))
        case .minimizeEffect:
            return config.with(
                minimizeEffect: MinimizeEffect(rawValue: defaults.string(forKey: storage) ?? ""))
        case .animatesLaunch:
            return config.with(animatesLaunch: defaults.bool(forKey: storage))
        case .showsRecents:
            return config.with(showsRecents: defaults.bool(forKey: storage))
        case .showsIndicators:
            return config.with(showsIndicators: defaults.bool(forKey: storage))
        case .minimizesToApplication:
            return config.with(minimizesToApplication: defaults.bool(forKey: storage))
        case .menuBarAutoHide:
            return config.with(
                menuBarAutoHide: MenuBarAutoHide(rawValue: defaults.string(forKey: storage) ?? ""))
        case .doubleClickBehavior:
            return config.with(
                doubleClickBehavior: DoubleClickBehavior(
                    rawValue: defaults.string(forKey: storage) ?? ""))
        }
    }

    private func save(_ config: DockConfiguration, key: String) {
        for property in DockProperty.allCases {
            store(property, of: config, forKey: storageKey(key, property))
        }
    }

    private func load(key: String) -> DockConfiguration? {
        // `autohide` is the sentinel for "a profile was saved here": every save writes
        // it, so its absence means nothing was ever stored — not a Dock that happens
        // to be visible.
        guard defaults.object(forKey: storageKey(key, .autohide)) != nil else { return nil }

        // Starting from the struct defaults and letting each present key overwrite its
        // own field is what makes an absent key mean *default* rather than `false` or
        // zero. The same shape as `DockProfileForm`, which reduces over `allCases` to
        // load its controls.
        return DockProperty.allCases.reduce(DockConfiguration()) { config, property in
            restore(property, into: config, from: key)
        }
    }
}

// MARK: - Helpers

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
