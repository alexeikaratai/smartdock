import Testing

@testable import SmartDockCore

/// Covers the decision half of `DockController.apply` — which properties actually
/// need pushing to the Dock. The AppleScript that carries it out talks to System
/// Events and cannot be exercised here; this is the part with the edge cases.
@Suite("Config diffing")
struct DockDiffTests {

    // MARK: - Helpers

    /// 48px — the macOS default icon size, expressed the way the app stores it.
    private static let px48 = DockConfiguration.pixelsToScale(48)
    private static let px49 = DockConfiguration.pixelsToScale(49)
    private static let px50 = DockConfiguration.pixelsToScale(50)

    private func config(
        autohide: Bool = false,
        position: DockPosition = .bottom,
        iconSize: Double = DockDiffTests.px48,
        magnification: Bool = false,
        magnificationSize: Double = 0.4286
    ) -> DockConfiguration {
        DockConfiguration(
            autohide: autohide,
            position: position,
            iconSize: iconSize,
            magnification: magnification,
            magnificationSize: magnificationSize)
    }

    // MARK: - Nothing To Do

    /// The whole point of diffing: re-applying an unchanged config must run no
    /// AppleScript at all, or every wake and refresh would flash the Dock.
    @Test func identicalConfigsNeedNoWork() {
        #expect(config().differences(from: config()).isEmpty)
    }

    // MARK: - Single Property

    @Test func positionChangeIsDetected() {
        #expect(config(position: .left).differences(from: config(position: .bottom)) == [.position])
    }

    @Test func autohideChangeIsDetected() {
        #expect(config(autohide: true).differences(from: config(autohide: false)) == [.autohide])
    }

    @Test func iconSizeChangeIsDetected() {
        #expect(config(iconSize: Self.px50).differences(from: config(iconSize: Self.px48)) == [.iconSize])
    }

    @Test func magnificationToggleIsDetected() {
        #expect(
            config(magnification: true).differences(from: config(magnification: false)) == [.magnification])
    }

    @Test func magnificationSizeChangeIsDetectedWhenMagnificationIsOn() {
        let target = config(magnification: true, magnificationSize: 0.80)
        let current = config(magnification: true, magnificationSize: 0.40)

        #expect(target.differences(from: current) == [.magnificationSize])
    }

    // MARK: - Tolerance

    /// Sizes round-trip through the Dock as integer pixels, so an exact comparison
    /// would report a change on every single apply.
    @Test func onePixelOfRoundingNoiseIsAbsorbed() {
        #expect(config(iconSize: Self.px49).differences(from: config(iconSize: Self.px48)).isEmpty)
    }

    @Test func twoPixelsIsARealChange() {
        #expect(config(iconSize: Self.px50).differences(from: config(iconSize: Self.px48)) == [.iconSize])
    }

    // MARK: - Magnification Guard

    /// Magnified size is invisible while magnification is off. Pushing it would
    /// flash the Dock for a value nobody can see.
    @Test func magnificationSizeIsIgnoredWhileMagnificationIsOff() {
        let target = config(magnification: false, magnificationSize: 0.80)
        let current = config(magnification: false, magnificationSize: 0.40)

        #expect(
            target.differences(from: current).isEmpty,
            "magnificationSize must not be applied while magnification is off")
    }

    /// Turning magnification on must carry the size along in the same pass —
    /// otherwise the Dock magnifies to whatever size it last held.
    @Test func enablingMagnificationAlsoAppliesItsSize() {
        let target = config(magnification: true, magnificationSize: 0.80)
        let current = config(magnification: false, magnificationSize: 0.40)

        #expect(target.differences(from: current) == [.magnification, .magnificationSize])
    }

    // MARK: - The Invariant

    /// `approximatelyEquals` decides "was this our own change echoing back", and
    /// `differences` decides "is there anything to apply". They must answer the
    /// same question identically.
    ///
    /// They did not: `apply` skipped magnificationSize while magnification was off,
    /// but `approximatelyEquals` compared it anyway. A profile with magnification
    /// off and a non-default magnified size was therefore read back as an *external*
    /// edit after every apply, and the stored value was silently overwritten with
    /// the system's. This pins the two together.
    @Test func emptyDiffAlwaysAgreesWithApproximateEquality() {
        let matrix = [
            config(),
            config(autohide: true),
            config(position: .left),
            config(position: .right),
            config(iconSize: Self.px50),
            config(iconSize: Self.px49),
            config(magnification: true),
            config(magnification: true, magnificationSize: 0.80),
            config(magnification: false, magnificationSize: 0.80),
            config(autohide: true, position: .right, iconSize: Self.px50, magnification: true),
        ]

        for target in matrix {
            for current in matrix {
                #expect(
                    target.differences(from: current).isEmpty == target.approximatelyEquals(current),
                    """
                    Disagreement between "nothing to apply" and "nothing changed".
                    target=\(target)
                    current=\(current)
                    diff=\(target.differences(from: current))
                    """)
            }
        }
    }

    // MARK: - Ordering & Completeness

    /// Position first, then autohide, then sizes — the order `apply` pushes them.
    @Test func everyPropertyIsReportedInApplyOrder() {
        let target = config(
            autohide: true, position: .right, iconSize: Self.px50,
            magnification: true, magnificationSize: 0.80)
        let current = config(
            autohide: false, position: .bottom, iconSize: Self.px48,
            magnification: false, magnificationSize: 0.40)

        #expect(
            target.differences(from: current)
                == [.position, .autohide, .iconSize, .magnification, .magnificationSize])
    }

    /// A property that can be diffed but never described would log as a blank.
    @Test func everyPropertyHasADistinctDescription() {
        let descriptions = DockProperty.allCases.map { config().describe($0) }

        #expect(Set(descriptions).count == DockProperty.allCases.count)
        #expect(!descriptions.contains { $0.isEmpty })
    }

    // MARK: - Merging A Property List

    /// Two configs differing in **every** property, which is what makes the two tests
    /// below able to say anything: a field left equal cannot catch itself being skipped.
    ///
    /// `base` magnifies and `other` does not, on purpose — `differences(from:)` reports
    /// `magnificationSize` only while magnification is on, so with it off in `base` the
    /// one case that moves that property would be invisible to the assertion.
    private static let base = DockConfiguration(
        autohide: false, position: .bottom, iconSize: DockConfiguration.pixelsToScale(32),
        magnification: true, magnificationSize: DockConfiguration.pixelsToScale(64),
        minimizeEffect: .genie, animatesLaunch: true, showsRecents: true,
        showsIndicators: true, minimizesToApplication: false,
        menuBarAutoHide: .inFullScreen, doubleClickBehavior: .doNothing)

    private static let other = DockConfiguration(
        autohide: true, position: .left, iconSize: DockConfiguration.pixelsToScale(96),
        magnification: false, magnificationSize: DockConfiguration.pixelsToScale(112),
        minimizeEffect: .scale, animatesLaunch: false, showsRecents: false,
        showsIndicators: false, minimizesToApplication: true,
        menuBarAutoHide: .never, doubleClickBehavior: .fill)

    /// `with(_:from:)` takes the property it was handed and **nothing else**.
    ///
    /// The exhaustive switch makes the compiler demand a line per property; it cannot
    /// check that the line is the right one. Every case has the same shape, so
    /// `case .showsRecents: result.with(showsIndicators: other.showsIndicators)`
    /// compiles perfectly and silently imports the wrong setting. This is what the
    /// compiler cannot reach.
    @Test(arguments: DockProperty.allCases)
    func mergingOnePropertyMovesOnlyThatProperty(_ property: DockProperty) {
        let merged = Self.base.with([property], from: Self.other)

        #expect(merged.differences(from: Self.base) == [property])
    }

    /// And the value each case takes comes from the matching field.
    ///
    /// The test above cannot see a swap between two properties of the same type —
    /// `iconSize` reading `other.magnificationSize` still reports `iconSize` as the one
    /// that moved. Merging the whole list has to land on `other` exactly, so any
    /// cross-wiring of two fields shows up here.
    @Test func mergingEveryPropertyReproducesTheOtherConfigExactly() {
        #expect(Self.base.with(DockProperty.allCases, from: Self.other) == Self.other)
    }

    /// An empty list is the case the service hands over when a report turns out to carry
    /// nothing — it must not quietly reset the profile to the live Dock.
    @Test func mergingNothingChangesNothing() {
        #expect(Self.base.with([], from: Self.other) == Self.base)
    }
}
