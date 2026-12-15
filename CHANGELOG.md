# Changelog

All notable changes to SmartDock are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [3.0.4] — 2026-12-15

### Changed

- The second CI toolchain now gates the merge, and is pinned to Xcode 27.2 — the build a
  developer on this project actually compiles with. That entry exists to compile the Swift
  6.4 output layout the release toolchain never produces, and it was allowed to fail quietly
  for as long as the runner image behind it was a public preview. The image went generally
  available on 15 October, so the exemption had outlived its reason, and an exempt toolchain
  is worse than an absent one: it can sit broken for a week while every check still reads as
  passing.

- Every `make` target now has to appear in `make help` and in the command list in
  `CLAUDE.md`, and CI fails if one does not. Three of them — `deps`, `dmg` and
  `notarize` — were in neither, which meant the whole signed-DMG-and-notarise path
  looked, to anyone reading the documentation, like something the project did not have.
  `dmg` was also missing from `.PHONY` while `notarize`, which depends on it, was listed.
  Nothing about the app changes; the next target added simply cannot go unmentioned.

### Fixed

- Changing one Dock setting in System Settings no longer drags an unrelated refusal into
  the profile. macOS will not hide the Dock while an app is full screen, and 3.0.3 made
  SmartDock report that without altering the profile that asked for it — so the Dock sits
  visible while the profile still says auto-hide, which is correct and reversible. But the
  Dock was then *holding* the refusal, and the next real edit anywhere in Desktop & Dock
  was imported as a whole picture of the Dock, that refusal included. Nudge the icon size
  in that state and the auto-hide your profile was still asking for was silently thrown
  away; plugging the monitor back in no longer brought it back, because the profile had
  stopped asking. Only the settings that actually moved are imported now, and the log says
  which. Everything else in the profile is left exactly as you set it.
- The test guarding the 3.0.3 full-screen fix was passing without running the code it
  guards. Removing the guard from the app left the whole 498-test suite green, while the
  same test failed the moment it ran on its own — and the coverage report put zero hits on
  the branch it exists to exercise. The chain it depends on starts with a hop between
  threads of no fixed length, so under a full parallel run the other half of the fix always
  got there first and quietly covered for the missing half. The test now arranges both
  halves itself instead of racing them, and says so out loud when it cannot: an
  inconclusive run fails rather than passes. Breaking either half of the fix now fails the
  suite. The shipped behaviour was never affected — it was verified against a real monitor
  before 3.0.3 went out — but from here a regression would be caught by CI rather than by a
  person noticing their Dock.

## [3.0.3] — 2026-11-15

### Fixed

- Unplugging a monitor while an app was full screen left the Dock visible **and** quietly
  rewrote the profile that should have hidden it. macOS will not hide the Dock while an app
  is full screen; SmartDock notices that a second after applying and reports it without
  touching the stored profile. But half a second earlier, the watcher that imports changes
  made in System Settings read the Dock mid-apply, could not tell a refused setting from
  somebody else's edit, and wrote the refusal into the profile. From then on the profile and
  the Dock agreed, so Refresh found nothing to change and the only way back was to set
  auto-hide by hand. That watcher now stands down while an apply is still being verified,
  and verification reconciles what it compares against to what the Dock actually holds — so
  which of the two runs first no longer matters.
- An imported change now says in the log which properties moved. It is the one path that
  rewrites a stored profile wholesale and was the only one that did not record what it had
  written, which is why the fault above could not be established from a diagnostic report.

## [3.0.2] — 2026-11-05

### Added

- A twelfth Dock setting: what a double-click on a window's title bar does — Fill, Zoom,
  Minimize or Do Nothing — stored per profile like the rest. It is the last Dock preference
  macOS exposes that SmartDock did not manage.
- All four behaviours are offered, not the three AppleScript knows about. The scripting
  dictionary names `minimize`, `zoom` and `off`, while macOS itself also holds `Fill`, which
  arrived with window tiling. Offering only the three would have meant silently downgrading
  the setting of anyone already using Fill, so Fill is written to its preference directly and
  the other three keep the ordinary route, with its read-back and its refusal reporting.
- The Settings window is 40pt taller by default, so the twelfth setting and the Apply button
  still fit without scrolling.

### Fixed

- A Dock setting changed in System Settings could be ignored. Incoming changes are compared
  against what SmartDock last applied, to tell someone else's edit from the echo of its own,
  and that comparison was a second hand-written list of properties which had fallen out of
  step with the first. A property missing from it made a real edit look like an echo, so the
  edit was dropped without a word and the next apply pushed the old value back over it. The
  comparison now asks the list that decides what to apply, so there is no second list to
  drift.

### Security

- The release workflow no longer hands every job the right to write to the repository. The
  write access belongs to the single job that publishes the GitHub release, but it was
  declared for the whole file, so the jobs that only run tests, build the app and update the
  Homebrew tap all carried it without ever using it. The file now grants read access by
  default and that one job raises its own. `ci.yml` was narrowed the same way in 2.1.0; this
  is the other workflow.

## [3.0.1] — 2026-10-22

### Added

- CI now compiles the project on Xcode 27 as well as on Xcode 26.6. The toolchain that
  builds releases and the one this project is developed on lay their build output out
  differently, and CI only ever exercised the release side — so a break on the newer
  toolchain surfaced when somebody happened to build locally, or not at all. The second
  matrix entry runs on every push and cannot fail the workflow, because the Xcode 27 runner
  image is still published as a preview.

### Fixed

- Homebrew no longer installs SmartDock on an Intel Mac, where it could not open. The
  released app is built for Apple silicon only, and the cask said nothing about it — the
  install went through and the app simply never started. Homebrew declines it now and says
  why. Intel Macs can still build from source, or install the Homebrew *formula*, which
  compiles natively wherever it runs.
- A release can no longer publish a broken Homebrew tap. If GitHub had not finished
  serving a freshly uploaded release, the step that records its checksum quietly hashed
  the "Not Found" page instead and wrote that into the tap, which breaks `brew install`
  and `brew upgrade` for everyone until it is corrected by hand. The download now fails
  the release rather than succeeding with the wrong file, and retries instead of guessing
  how long GitHub needs.
- The Homebrew *formula* no longer accepts a build it cannot finish. It asked for Xcode
  16 or newer while the package needs Swift 6.2, which first shipped in Xcode 26, so on a
  machine in between the install started and then failed partway through `swift build`
  with a message about tools versions. It now says up front what it needs. This is the
  path an Intel Mac takes, so it is the path that had to work.

## [3.0.0] — 2026-10-14

### Changed

- **The Settings window is rebuilt in SwiftUI.** Every tab — Dock, General, Shortcuts,
  About — and the first-launch welcome are now native grouped forms, with switches in
  place of checkboxes and section headings in place of a plain column of controls. This
  is how System Settings presents the same kind of thing, which matters because
  SmartDock's Dock tab is read against the Dock pane right next to it. Nothing any of
  them does has changed.
- **The two profiles are tiles now, not a segmented control.** Each shows what it is for
  — an external display or a laptop — and the one your displays have put in force is
  ticked, the same mark the menu bar menu uses for it, while the one you are editing is
  outlined. Those are two
  different things: you can edit Built-in while External is what applies. They used to
  share a single dot in front of a name, which said neither clearly.
- The window opens 50pt taller to fit the tiles without scrolling.
- The Dock tab still fits without scrolling, Apply included. The grouped presentation
  System Settings uses was tried and measured 858pt against a 900pt maximum — it put the
  confirming button below the fold — so the tab is laid out compactly instead. All four
  tabs are measured, because three of them have no scroll view and anything that
  overflows them cannot be reached at all.

### Fixed

- Builds on Xcode 26, which is what the release is compiled with. A closure handed to
  SwiftUI as a value crashed the compiler's code generation there while compiling
  silently on Xcode 27, so the first build of this release never finished.
- Switching between the two profiles works again. The picker is a SwiftUI control now and
  does not move on its own, so choosing the other profile left the form showing one
  profile while the picker still claimed the other — and switching back then did nothing
  at all.
- Switching profiles no longer asks about a draft you never made. A slider hands back a
  value rounded to its own width, so merely drawing the tab counted as an edit: Apply lit
  up by itself and the next switch put up *Apply changes?* over nothing.
- The window follows the system's light and dark appearance instead of forcing a dark
  one. The old material was meant for small floating panels; through it the selected
  profile's name came out white on white and could not be read.
- The Shortcuts tab no longer clips its last line. A hosting view left to size itself
  reported less height than SwiftUI actually drew, so *Click to record, Esc to clear* was
  cut off against a frame that ended above it.
- Recording a second shortcut without finishing the first no longer leaves the first key
  monitor installed, where it went on swallowing keystrokes meant for the app.


## [2.11.5] — 2026-10-13

### Fixed

- SmartDock now calls the permission what your Mac calls it. macOS 27 renamed
  **Accessibility** to **Device Control and Data Access**, so the Shortcuts tab, both
  alerts and the README were pointing at a pane under a name it no longer uses. On macOS
  14–26 the wording is unchanged.
- Resetting the permission no longer asks for an administrator password. `tccutil reset
  Accessibility` needs none — it was being run through `do shell script … with
  administrator privileges`, which demanded one that macOS never wanted.
- The Shortcuts tab kept saying *Not allowed* after the permission had been granted.
  It read the permission once when the window was built and never again, so switching
  SmartDock on in System Settings and coming back to the open window changed nothing
  on screen — only closing the window did. It now re-reads whenever the window comes
  forward, which is exactly when you are back from System Settings.
- After the permission was reset, System Settings opened on a list SmartDock was not in,
  so there was nothing to switch on. macOS lists an app only once that app asks, and
  SmartDock never did — it opened the pane and waited. It now asks first, from the new
  process, which is the only one the list will accept it from.

### Changed

- The Shortcuts tab now always shows whether the permission is allowed, instead of
  showing nothing once it is granted. The previous release removed a 133pt blank band by
  building no banner at all, which left no way to tell from inside SmartDock whether
  hotkeys were allowed to work — a question that matters because ad-hoc signing
  invalidates the grant on every update, leaving the checkbox in System Settings switched
  on while hotkeys silently stop firing. The granted state is one line; the warning and
  its two buttons still appear only when something is wrong.
- **Grant Access…** replaces the two buttons that were there before. *Open System
  Settings* and *Reset Permission* asked you to know which of two problems you had —
  never granted, or granted and then invalidated by an app update — and nothing on screen
  could tell you which. One button now covers both: it clears whatever entry is there,
  restarts SmartDock and opens the list for you to switch it on. The confirmation dialog
  in front of the old Reset is gone with it; the button says what it does and the line
  above it says the app restarts.
- The manual command offered after a failed reset dropped its `sudo`, for the same reason
  the password prompt went.
- The built-in profile is called **Built-in Display** everywhere. The Settings tiles were
  the one place still calling it *Built-in Only*, while the menu, the tooltip, the switch
  banner, the diagnostic report and the Shortcuts action all used the other name.
- Internal, nothing moves on screen: the menu bar menu and the Settings window were each
  built by one function of over 150 lines and are now built in named pieces, and three
  more lists that could drift were collapsed into one apiece — the tab control reads its
  labels from the tab enum, the three tabs without a scroll view share one set of
  constraints, and the profile tiles take their names from the profile.

## [2.11.3] — 2026-10-06

### Fixed

- The Shortcuts tab no longer has a blank band above the shortcuts. The Accessibility
  warning is hidden once the permission is granted, but a hidden view still takes up the
  height its contents ask for, so it went on holding 133pt open for a banner nobody could
  see. It now builds nothing at all when there is nothing to warn about.

### Changed

- `make bump` redraws the README screenshot, and `make shot` does it on its own. The
  picture carries the version in the window header, so it was only ever right until the
  next release — and because re-taking it was a separate thing to remember, it once went
  five releases stale. The release workflow skips the redraw: it bumps in a working copy
  it never commits.

## [2.11.2] — 2026-10-05

### Changed

- The one piece of untested logic left in the app is tested: rebuilding the hotkey
  monitors when SmartDock comes forward, which is what makes hotkeys start working after
  Accessibility is granted. It had no test because it listened on a process-wide
  notification centre; that is now a parameter, so each test hands over its own and a real
  activation during a test run can no longer install real event monitors.

### Fixed

- The README screenshot shows the settings window as it is. It was taken at 2.9.0, before
  the menu bar became a four-position popup, so it still pictured the checkbox that
  replaced — and was itself replaced — two releases ago.
- The source tree in the README lists every file again. `DockApplyOutcome`, `RateLimiter`
  and `PendingCommandQueue` were missing from it although the listing ends in a `└──` and
  so claims to be complete.

## [2.11.1] — 2026-09-30

### Fixed

- **The menu bar menu has its icons back, in shape and in colour.** macOS 26 stopped
  drawing the image on a status menu item, so every entry had been rendering as bare text
  since the OS update — nothing in SmartDock had changed, and a thirty-line test app that
  set nothing else lost its icons too. They are drawn inside the item's title now, which
  macOS still honours: each keeps its own proportions, they line up in a column, and they
  follow the highlight and the light/dark theme the way they always did.
- The settings item shows one gear rather than two. macOS draws its own on the item it
  recognises as the app's settings, so SmartDock no longer adds one there.

## [2.11.0] — 2026-09-30

### Fixed

- **The menu bar menu has its icons back.** macOS 26 stopped drawing the image on a status
  menu item, so every entry — Disable, Refresh Now, the two profiles, Dock Position, Hide
  Dock, Settings, Shortcuts, About, Quit — had been rendering as bare text since the OS
  update. Nothing in SmartDock had changed: the images were still being set, and a
  thirty-line test app that set nothing else lost its icons too. They are drawn inside the
  item's title now, which macOS still honours, and they follow the highlight and the
  greyed-out state the way they always did.

## [2.10.0] — 2026-09-29

### Changed

- **The menu bar setting is the same four positions macOS offers** — Always, On Desktop
  Only, In Full Screen Only, Never — instead of the checkbox 2.9.0 shipped. The checkbox
  could reach only two of the four and named neither of them correctly: switching it off
  did not mean "the menu bar stays put", and System Settings went on showing a position
  that contradicted what the menu bar was actually doing.
- Picking a position now writes both halves macOS keeps this setting in. One of them
  hides the menu bar and the other is what the System Settings popup displays, and macOS
  never reconciles them — writing either alone is how the app and the system came to tell
  different stories. Where they are already out of step, the next apply puts them back.
- A menu bar value saved by 2.9.0 is discarded rather than guessed at: it was a yes/no
  answer to a question with four answers, so the position is re-read from the system, the
  way any setting a profile predates is.

## [2.9.0] — 2026-09-28

### Added

- **The menu bar is part of a profile.** Hide it on the laptop and keep it on the
  external screen, or the other way round — the same switch that moves the Dock now
  carries "Auto-hide the menu bar". It completes what macOS lets us reach: of the twelve
  settings System Events exposes under `dock preferences`, eleven are now covered, and
  the twelfth (double-click behaviour) cannot be read at all on current macOS — System
  Events throws on the "Fill" value Apple added without adding it to the dictionary.
- Menu bar changes made in System Settings are imported like every other setting. They
  come from a different preferences domain than the Dock's, so they need a watcher of
  their own; without it the app would have ignored the change and then undone it on the
  next refresh.

### Fixed

- The source tree in the README called `DockProfileForm` "the eight profile controls"
  when it has carried ten since 2.7.2 — the same two toggles that had left the
  screenshot out of date. It now says one control per Dock setting, with no count to
  fall behind the next one.

## [2.8.4] — 2026-09-26

### Fixed

- The README showed a settings window that has not existed for five versions. The
  screenshot was taken by hand at 1.8.1 and still had three tabs and a merged Settings
  pane; the text beside it described the same three. Both now show the four tabs the app
  has — Dock, General, Shortcuts, About — along with the minimize effect, the launch,
  recents and indicator toggles, and Use Current Dock / Discard / Apply. Re-taking the
  picture is now one command (`ShotTool`), which is what it cost the last time nothing
  was retaken.

## [2.8.3] — 2026-09-25

### Fixed

- The smallest Dock stays the smallest. Dragging either size slider all the way left
  stores a scale of exactly zero — 16px, the smallest macOS offers — and the loader
  used "greater than zero" to tell a saved value from a key that was never written, so
  a deliberate minimum came back as the 48px default and could not be kept. Whether
  someone chose a value is answered by the key being there, never by the value itself.
- A setting a saved profile predates is taken from the Dock as it stands — all of them
  now, not five of them. The backfill named half the properties by hand, so the next
  setting added would have reached every existing profile as SmartDock's own default
  and restyled a Dock nobody had touched, which is the one thing that backfill exists
  to prevent. Nothing would have failed to build. For a profile saved before 1.1.0,
  which predates the magnification size, that value now comes from the person's own
  Dock rather than from ours.

### Changed

- **One list of Dock settings instead of four.** Saving, loading, backfilling and
  migrating a profile now walk `DockProperty.allCases` through a single exhaustive
  switch, so a new Dock setting does not compile until both storing and reading it are
  in place. `readSystemConfig` is held to every property by a test, since a config
  built from an initialiser with all-default arguments accepts a forgotten one in
  silence. The same drift kept `showsRecents` out of the diagnostic report for two
  releases.

## [2.8.2] — 2026-09-23

### Added

- A release now carries its notes. The GitHub release body is this version's
  `CHANGELOG` section instead of an auto-generated compare link, on both paths that
  publish — `make release` and the tag-triggered workflow.
- A release can no longer be published without notes at all. The check that refuses
  an empty `CHANGELOG` section is its own `make changelog-check` target, called from
  both paths; it used to live inside `make release`, which the tag-triggered workflow
  never reaches — which is why 2.8.1 went out with an empty body. One `awk` produces
  the notes and answers the check, so what is verified is what gets published.

### Fixed

- Hiding the Dock while an app is fullscreen, then changing your mind, no longer
  leaves the setting flipped. macOS declines auto-hide in fullscreen, and the menu
  item, the hotkey and `smartdock://toggle-autohide` all read back what the Dock was
  actually doing rather than what the profile asked for — so the second press
  re-requested the same thing instead of undoing the first. The Dock Position tick
  had the same fault. Controls now follow the profile; the menu bar icon and the
  "macOS declined auto-hide" line still show what the Dock really holds.

## [2.8.1] — 2026-09-22

### Changed

- The AppKit layer is a library target, `SmartDockUI`, and the test suite builds the
  real views. The profile form now has the test the compiler could not give it — every
  setting, off its default, goes into the controls and comes back — and the Dock tab's
  buttons, draft state and refusal notice are exercised by clicking them. The
  executable keeps only `@main`, the App Intents and the scripting commands, so
  nothing a Shortcut or a script refers to changes its name. Nothing changes for a
  person using the app.
- The whole AppKit layer is now tested for real — 83 test declarations build the menu, the
  Settings window, the onboarding window and every tab, click their controls, fire
  menu items and feed them keystrokes. Covered: every menu item and what it shows
  (checkmarks, greyed items, the refusal line, the tooltip); every draft rule of the
  Settings window with each answer to the Apply / Discard / Cancel question; ⌘0 and
  Escape; hotkey dispatch including the rate limit and CapsLock; recording a shortcut,
  clearing it with Escape, refusing Shift alone. What is deliberately not exercised is
  what would leave the test process — registering a login item, prompting for
  Accessibility, opening a browser, resetting a permission, posting a notification.
- The menu reflects the service the moment it is built, not only on its first open —
  a test read a fresh menu and found no checkmark; a person never could, since the
  menu refreshes as it opens.
- Tests that wait for a debounced report wait for the report rather than a fixed
  time; with view tests in the same run, the fixed sleeps had become a coin toss.
- The last untested corner of the app — the code that talks to macOS — is covered
  too: what the switch banner says and when it stays quiet, what a refused
  notification permission does to the checkbox, the Homebrew-update prompt and its
  "Later", Launch at Login including a refused registration, the one-time
  Accessibility prompt, and the Accessibility reset with its cancel and failure
  paths. Each of those calls now travels through a parameter whose default is the
  real system call, so the app behaves exactly as before while the decisions around
  the call are tested.

### Fixed

- The "Reset Failed" alert in the Accessibility banner is now reachable as code
  rather than only as a dialog — writing a test for the reset flow hung on it,
  which is the same wall a future change would have hit.

## [2.7.2] — 2026-09-19

### Added

- Two more Dock settings per profile: **Show indicators for open applications** and
  **Minimize windows into application icon**. Both apply the way the others do — one
  System Events call each, no Dock restart (measured) — and both are read from the
  live Dock for profiles saved before they existed, so updating changes nothing until
  you edit a profile. The Settings window opens at 720pt so the taller form still
  does not scroll.

### Fixed

- **Copy Diagnostic Info** left "Show recent applications" out of the profile lines
  since 2.6.0 while claiming to list every setting. The line is now generated from the
  same property list the apply uses, so a setting cannot be left out again.

## [2.7.1] — 2026-09-19

### Changed

- The Dock tab of Settings is its own view, and the profile form reads and writes
  every field through one binding table instead of two hand-kept lists. Nothing
  looks or behaves differently — the tab measures the same 552pt as before — but a
  Dock property added in Core now fails to compile until the form has a control
  for it, the same way a forgotten hotkey mapping or Shortcuts intent already did.

## [2.7.0] — 2026-09-18

### Added

- The menu bar is now a control panel, not just a status line. **External
  Monitor** and **Built-in Display** switch the profile in force, with a
  checkmark on the one applied; a **Dock Position** submenu moves the Dock
  without opening Settings. All of it runs through the same path as the hotkeys,
  `smartdock://` URLs and AppleScript — Refresh Now included, which used to be
  the one item calling the service directly.
- SmartDock now knows which profile is *applied*, separately from which display
  is connected. Switch to the built-in profile while a monitor is attached and
  the menu says so ("Built-in profile · external monitor connected"), the
  Settings picker marks that profile as live, and the diagnostic report shows
  both facts instead of deriving one from the other.
- `make app` now proves two things it used to take on trust. `entitlements-check`
  reads the entitlements back out of the signed bundle and compares them with
  `Resources/SmartDock.entitlements` — a build that lost the Apple Events
  entitlement (the one that lets SmartDock change the Dock at all) fails on the
  PR instead of shipping. `sdef-check` verifies every scripting class the
  AppleScript dictionary names actually exists, so a typo can no longer surface
  as "unrecognised command" in Script Editor.
- A new `URLCommand` no longer compiles in the test suite until it names its
  AppleScript command, and the suite then checks the dictionary declares it — in
  both directions, so a command left in the dictionary after its Swift
  counterpart is gone also fails.

### Changed

- A fresh install no longer touches the Dock. Both profiles start as your Dock
  exactly as it is — auto-hide included — so the first launch changes nothing;
  edit a profile when you want the two setups to differ. Previously the external
  profile was forced visible and the built-in one hidden, and the first thing
  SmartDock did was move a Dock nobody had asked it to. Existing installs keep
  their profiles.

### Fixed

- Toggling auto-hide (menu, hotkey, URL or script) after switching profiles on
  request used to write the change into the wrong profile: it took the applied
  built-in values, flipped auto-hide, and stored the lot as the external profile.
  Edits made "in place" — auto-hide, position, and settings imported from System
  Settings — now go to the profile that is actually applied.
- The profile-switch banner named the profile by which display was connected.
  After a switch on request, unplugging the monitor could announce a switch that
  never happened, or stay silent about one that did. It now names what is
  applied, so a switch made from the menu, a hotkey or a script is announced too.
- Applying an edited profile from Settings no longer drops a switch made on
  request; it re-applies the profile by name instead of re-deriving it from the
  displays.

## [2.6.2] — 2026-09-16

### Changed
- **Nothing in the Dock tab is applied without pressing Apply.** A draft used to be
  applied silently by three different things — switching tabs, switching between the
  External and Built-in profiles, and any display change while the window was open — so
  "let me look at Shortcuts for a second" or plugging in a monitor mid-edit committed
  whatever the sliders happened to be at. Closing the window, meanwhile, threw the draft
  away without a word. Now a draft survives a tab switch and a display change untouched,
  and the two places where it really would be lost — switching profiles and closing the
  window — ask: Apply, Discard or Cancel.
- **Discard** sits between Use Current Dock and Apply. Until now the only way out of an
  experiment was to close the window.
- **A refused setting is named right under the Apply button.** The menu bar has said
  "macOS declined auto-hide" since 2.5.3, but that is not where anyone is looking a
  second after pressing Apply; the settings window itself said nothing at all.
- **Sliders show the size in pixels** — "48 px" — instead of a static "Small ◀─▶ Large"
  hint. Pixels are the unit System Settings uses, so a size seen there can be matched,
  and two profiles can be made to agree, without guessing at a thumb position. This
  reverses an earlier design choice; the number is what people compare against.
- **The active profile is marked in the picker** with ● on its segment, and the picker is
  labelled "Editing profile". The status line at the bottom said which profile was live,
  but the picker — the thing being looked at while editing — gave no hint, and nothing
  said that switching it changes which profile the form edits.
- The window opens at 680pt (measured: the Dock tab now needs 552) so nothing scrolls at
  the default size.

## [2.6.1] — 2026-09-16

### Fixed
- **Builds on Xcode 27 / Swift 6.4.** SPM now builds through swift-build, which moves the
  compiled module from `.build/release/Modules/` to an Xcode-style bundle directory under
  `.build/release` itself. App Intents extraction reached in by the old path, found no
  module, and produced nothing — the only symptom was the metadata processor listing
  twelve missing files, because the recipe chained its steps with `;` and let it run after
  `swiftc` had already failed. Both search paths are passed now (CI is still on Xcode 26.6
  and needs the old one), and the recipe stops at the first failure so the next toolchain
  change reports its real cause.
- `make coverage` works on Xcode 27. The same SPM move renamed the test bundle from
  `SmartDockPackageTests.xctest` (after the package) to `SmartDockTests.xctest` (after
  the target), and the recipe named it by hand. It now finds whichever `*.xctest` the
  build produced and derives the binary from that, so both toolchains are served.
- `make lint` works on Xcode 27. Its `swift-format` now requires
  `orderedImports.shouldGroupImports` and refuses to load a `.swift-format` without it,
  failing every file at once. Set to `true` — the value that changes no existing file —
  and ignored by the Xcode 26 formatter, so CI and a developer on the newer toolchain
  share one config.

Verified on macOS 27.0 with Xcode 27.0: all eight Dock properties still answer through
System Events, the app launches and applies, Apple Events reach it, the suite passes with
no compiler warnings. GitHub ships no `macos-27` runner image yet, so CI stays on
`macos-26` / Xcode 26.6 until one exists.

## [2.6.0] — 2026-09-06

### Changed
- **The Settings window has four tabs: Dock, General, Shortcuts, About.** What the Dock
  looks like and how the app behaves were sharing one tab, so "Launch at Login" sat
  directly under a Dock profile picker as though it were part of the profile. General now
  holds the three app switches and Refresh Now / Quit; the Dock tab keeps everything that
  belongs to a profile. The first tab is called **Dock** rather than Settings, which had
  meant a Settings tab inside a Settings window.
- **Sync from System stayed on the Dock tab**, against the original plan. It writes the
  live Dock into whichever profile the mode control above it has selected — moving it to
  General would have left a button whose effect depends on a control on another tab.
- The window opens at 640pt instead of 740. Measured after the split, not guessed: the
  Dock tab needs 512pt and General 116, with 120 for the header and tabs above them.
- The wording of the active profile is defined once in `SmartDockService`. The menu bar
  said "Status: External monitor connected" and the settings window "Current: External
  monitor connected" — the same fact written out in two files, both of which would have
  had to be found and edited together the moment a third state exists. It is now covered
  by tests, which the two copies never were.

## [2.5.7] — 2026-09-06

### Fixed
- `brew install alexeikaratai/tap/smartdock` works again. The release workflow updated
  the Homebrew formula's `sha256` on every release but never its `url`: the pattern it
  matched on required a slash after the version, and the tarball url ends `v1.2.1.tar.gz`
  instead. The formula therefore pointed at the v1.2.1 source with the current release's
  checksum, and every install failed on a checksum mismatch. The url line is now rewritten
  whole rather than pattern-matched, and the workflow greps its own output afterwards and
  fails the release if either the formula or the cask was left stale — a `sed` that
  matches nothing is otherwise completely silent. The cask was unaffected; it derives its
  url from the `version` stanza.

## [2.5.6] — 2026-09-06

### Fixed
- **Use Current Dock** and **Apply** are centred as a pair. Each was pinned to the
  card's centre separately, which centres the *gap* between them rather than the group:
  with labels of different widths — 150pt against 110 — the pair sat 20pt to the left of
  centre. They now share a stack view that is centred as one unit, so the labels can
  differ in width without pulling the row off centre.

## [2.5.5] — 2026-09-06

### Added
- **Show recent applications** is part of a profile. Like every other Dock setting it
  goes through its own AppleScript block and the diff-based apply, so nothing is pushed
  that already matches. macOS ships with recents **on** and writes `show-recents` only
  once it is turned off, so an absent key reads as `true` — reading it the way a normal
  flag is read would have made every apply push a script to re-enable something that was
  never off.

### Fixed
- The Settings tab scrolls instead of clipping. Its container was pinned top and sides
  but never to the bottom, so its height came from its content and anything past the
  window edge was simply cut off — no constraint conflicted, so Auto Layout never
  reported it and the window's own resizing hid the problem until the card grew.
  Settings is the only tab that can scroll: its height is fully defined from the inside,
  while Shortcuts and About end in `lessThanOrEqualTo` and rely on the window stretching
  them, which a scroll view would take away.
- The Settings window opens tall enough not to scroll at all: 740pt instead of 660. The
  number is measured, not guessed — the tab's content is 608pt and the header and tab
  control above it take another 120, which is why 660 had stopped being enough. The
  scroll view stays as the safety net for a shrunk window, not as a substitute for a
  size that fits.

**Auto-hide the menu bar was considered and left out.** It is offered by the same
scripting dictionary, but it is stored in `NSGlobalDomain` as `_HIHideMenuBar`, not in
`com.apple.dock` — measured by toggling it and watching which key moved. `DockController`
reads and observes a single domain, so half-support would mean the setting is applied but
changes made in System Settings are never noticed, and the next apply would silently undo
them. Fighting the user is worse than not offering the setting; it needs two-domain
support first.

## [2.5.4] — 2026-09-06

### Added
- **Use Current Dock** in Settings — fills the form from the Dock as it is right now,
  so a profile can start from what is already on screen instead of being rebuilt from
  scratch through a position picker, two sliders, three toggles and a popup. It applies
  nothing: the fields are seeded and Apply lights up, leaving the change to confirm.
  Reads the Dock through the controller rather than the last profile SmartDock asked
  for — the two differ whenever macOS refused a setting, and what is on screen is the
  thing worth copying.

## [2.5.3] — 2026-09-03

### Added
- **Minimize effect and launch animation are part of a profile.** Genie or Scale, and
  whether opening applications animate, now switch with the display like every other
  Dock setting. Both go through the same per-property AppleScript and the same
  diff-based apply, so nothing is pushed that already matches.
- The menu bar names a setting macOS refused: **⚠️ macOS declined auto-hide** appears
  under the status line when the last apply did not fully land, and hides itself again
  when it does. The app has verified applies since 2.2.0, but the answer only ever
  reached the diagnostic report and the log — so the common case, macOS declining
  auto-hide while an app is fullscreen, looked exactly like the app doing nothing.

### Fixed
- A **disabled** SmartDock no longer changes the Dock. `refresh()` reached
  `applyCurrentState()` without checking `isEnabled`, so "Refresh Now" and the menu's
  auto-hide toggle both went through while the service was switched off — the three
  other paths into the same method had always checked. The power icon now means what
  it says.
- Upgrading keeps launch animation on. The two new settings are absent from profiles
  saved by earlier versions, and reading the flag the way the others are read would
  have answered `false` — quietly turning the animation off on the next refresh for
  anyone with a saved profile.

## [2.5.0] — 2026-08-29

### Added
- **App Intents for Shortcuts and Spotlight — built, and deliberately not shipped yet.**
  Four native actions — Refresh Dock, Switch Dock Profile, Toggle Dock Auto-Hide and Open
  SmartDock Settings — with the profile as a real parameter, plus five App Shortcuts with
  Spotlight phrases. They are **left out of the released bundle on purpose**: macOS opens
  the intent connection only to a bundle it can validate, and SmartDock is ad-hoc signed,
  so `linkd` rejects the process at launch (`Rejecting invalid client due to
  requiresValidatedBundle`) and every action fails with "couldn't communicate with the
  app". Shipping them would advertise commands that can never run. `make app` generates
  and verifies the metadata; `make sign` is what puts it in the bundle. The feature turns
  on by itself the day a Developer ID certificate exists — nothing else to write.
- Intents route through `AppDelegate.performCommand`, the same path as hotkeys, URLs and
  AppleScript, so Shortcuts is a fourth front door rather than a fourth implementation.
  `ShortcutCoverage` makes that structural: adding a case to `URLCommand` fails the build
  until an intent carries it.
- `make appintents` rebuilds the App Intents metadata that Xcode would normally generate in
  a build phase SPM does not have, and `make appintents-check` verifies every declared
  intent reached the bundle. Both run as part of `make app`, which CI already exercises —
  without them the intents compile, link and are invisible to Shortcuts.

## [2.4.2] — 2026-08-28

### Added
- **Hide Dock / Show Dock** in the menu bar (⌘D). The title names what the click will
  do rather than what the state is, and the eye icon follows the Dock's actual state,
  so both are refreshed each time the menu opens instead of being set once. The item
  runs through `HotkeyManager.perform`, joining the hotkey, `smartdock://` URLs and
  AppleScript on one execution path rather than becoming a fourth implementation.

## [2.4.1] — 2026-08-28

### Fixed
- The menu bar no longer claims a state the Dock does not have. `currentConfig` — which
  drives the menu bar icon and its tooltip — was recorded optimistically when a profile
  was applied. That is deliberate for the moment right after a change, when the Dock
  passes through transient states, but a **refused** setting is not transient: the icon
  went on showing a hidden Dock while the Dock sat in plain view. The verification pass
  already establishes what actually landed, so it now reconciles the reported state too.
  The stored profile is left alone — the user still wants auto-hide, macOS simply would
  not do it at that moment.

### Added
- README documents that macOS refuses to change auto-hide while an app is fullscreen,
  now that this is measured rather than suspected: with nothing fullscreen the setting
  is verified as applied; with a fullscreen app it is verified as refused, on the same
  machine seconds apart.

## [2.4.0] — 2026-08-27

### Changed
- The test suite moved from XCTest to **Swift Testing** — 15 suites, `@Test` and
  `#expect` throughout. Failures now name the expression that failed and the line it
  is on, and cases that only differed by their input became parameterised tests.
- Tests **run in parallel** again. They could not before: `UserPreferences.shared` is a
  singleton, and suites that reset it wiped state out from under each other, so the
  project banned `--parallel` outright. `UserPreferences` now takes its `UserDefaults`
  as an argument, and each test owns a throwaway domain — the shared state is gone
  rather than scheduled around.
- 18 tests covering the settings store, which had none: first-launch seeding, the
  guard that stops it overwriting configured profiles, and the pixel→scale migration.
  `DockConfiguration.swift` went from 73% to 97% covered.
- The AppleScript sent for each dock property is now asserted. Only `screen edge` was
  ever exercised; a typo in `set magnification size to` would have run, reported
  success and changed nothing — the same silent failure that took a full session to
  diagnose for `autohide`. Each of the five is pinned, along with the rule that every
  property goes in its own `tell` block so one refusal cannot take the others down.
- The KVO path that imports changes made in System Settings is covered end to end,
  against a scratch preferences domain rather than the developer's real Dock. That
  includes the loop guard — the check that tells SmartDock's own writes, echoed back
  through the observer, from a genuine edit. `DockController.swift` went from 44% to
  96% covered, and the suite overall from 75% to 90%.
- `DisplayMonitor` takes its display count and settle delays as arguments, so the
  debounce and change filter around the CoreGraphics callback are covered without a
  monitor to plug in: a burst of callbacks collapsing into one check, transient counts
  mid-transition being ignored, and the wake re-check surviving a stream of unrelated
  callbacks. 53% to 99% — including the CoreGraphics callback itself, which decides
  whether an event is worth reacting to and recovers the monitor from an opaque
  pointer. The suite overall reached 98%.
- Tests keep their preferences in memory instead of in throwaway `UserDefaults`
  suites. A real suite domain belongs to `cfprefsd`, a separate daemon that flushes
  it on its own schedule — including after the test process has exited — so no
  in-process cleanup could win the race, and a few hundred runs left thousands of
  plists in `~/Library/Preferences`. A run now leaves nothing behind.
- The migration from pixel sizes to the 0.0–1.0 scale lost a branch that could never
  run. It read the stored value as `Int` when the `Double` cast failed, but
  UserDefaults keeps numbers as `NSNumber`, which bridges to `Double` whichever way
  the value was written — so the fallback was unreachable.
- `LogExport.defaultFileName` reads date fields directly instead of unwrapping an
  optional `DateComponents`. The five `?? 0` fallbacks it needed could not be reached
  for a real date, and would have produced `SmartDock-log-0000-00-00-0000.txt` if they
  ever were.

Coverage across `SmartDockCore` finished at 98% of lines, with nine of twelve files
complete. What remains is the AppleScript call into live System Events and the branch
that runs only if CoreGraphics refuses to register a callback — neither reachable
without driving the real system.

### Fixed
- A stopped `DisplayMonitor` no longer reports display changes. `handleWake` had always
  checked `isRunning`; `handleReconfiguration` had not, so a CoreGraphics callback
  already queued when `stop()` ran could still fire afterwards. The service's own
  `isEnabled` check absorbed it, so nothing was visibly wrong — but the monitor did not
  honour its own state.

## [2.3.0] — 2026-08-23

### Added
- **Export Logs…** in the About tab — writes SmartDock's own log of the last 24 hours
  to a file. Pairs with **Copy Diagnostic Info**: that says what the settings are,
  this says what actually happened, including whether the Dock honoured each change.
  The user's home directory is replaced with `~` before the file is written, so an
  exported log can be attached to a public issue without carrying the account name.

### Fixed
- Log messages are recorded at **notice** level instead of info, so they survive to
  be read back. macOS keeps info-level messages in a memory buffer and never writes
  them to the persistent store — `log show` and the new export returned almost
  nothing but errors, which read as though the app had barely logged at all.

## [2.2.0] — 2026-08-17

### Added
- SmartDock now checks whether the Dock actually accepted a change, instead of
  trusting AppleScript. `NSAppleScript` reports success as soon as the script *runs* —
  System Events can accept it and quietly not honour it, and the two are
  indistinguishable at the call site. The Dock is read back a second later and any
  setting that did not land is logged and shown in **Copy Diagnostic Info**, flagged
  the way a missing permission is. Without this, "the app says it applied but nothing
  happened" was undiagnosable from a bug report.

### Fixed
- A profile switch suppressed by the notification cooldown no longer counts as
  announced. The state was recorded before the cooldown check, so a switch the user
  was never shown was treated as already delivered — and the next genuine switch back
  to it was dismissed as a duplicate, leaving them never told at all.

### Changed
- Timing and queueing logic moved from the app target into `SmartDockCore`, where
  tests can reach it: hotkey rate limiting, the notification cooldown, and the queue
  that holds commands arriving before launch finishes. All three take the current time
  as an argument, so the interval edges are asserted exactly rather than by sleeping.

## [2.1.1] — 2026-08-16

### Fixed
- Forcing a profile now sticks. "Apply Built-in Profile" applied the requested profile
  and then immediately re-derived one from the connected displays, undoing it within the
  same call — so forcing built-in while an external monitor was attached did nothing,
  which is the only situation where forcing is useful. Affected all three entry points
  equally: hotkey, `smartdock://switch/builtin` and `tell application "SmartDock" to
  switch to builtin`. The override now holds until the next display change or refresh.
- A profile with magnification **off** no longer loses its magnified-size setting.
  `apply` deliberately skips that property while magnification is off — the value is
  invisible and writing it makes the Dock flash — but the system-sync check compared
  it anyway. Every apply therefore read the system back as an *external* edit and
  overwrote the stored value. The two now share one definition, and a test pins them
  together so they cannot drift again.

### Changed
- The "which settings actually differ" decision moved out of `DockController` into
  `DockConfiguration.differences(from:)`. It is the part with the edge cases, and it
  could not be tested through a controller that talks to the live System Events.
- `DockController` takes its preferences domain as an argument, so tests read and
  write a scratch domain instead of the developer's real `com.apple.dock`.
- The 0.01 size tolerance is now `DockConfiguration.sizeTolerance`, defined once
  rather than written out at three call sites.

## [2.1.0] — 2026-08-09

### Added
- URL scheme for automation — `smartdock://refresh`, `smartdock://switch/external`,
  `smartdock://switch/builtin`, `smartdock://toggle-autohide`, `smartdock://settings`.
  Works from Raycast, Alfred, Shortcuts.app and shell (`open smartdock://refresh`).
- **Copy Diagnostic Info** button in the About tab — version, macOS build, permission
  status and display state to the clipboard for bug reports.
- Clicking a profile-switch notification now opens Settings.
- **AppleScript support** — SmartDock ships a scripting dictionary, so it can be
  driven from Script Editor, `osascript`, Shortcuts.app and Automator:
  ```applescript
  tell application "SmartDock"
      refresh
      switch to external
      toggle autohide
      show settings
  end tell
  ```
- `CONTRIBUTING.md` and a pull request template.
- 21 tests covering hotkey normalisation, matching and display formatting, plus 8
  covering the AppleScript profile vocabulary — including a check that the four-character
  codes in `SmartDock.sdef` and in Swift still agree.

### Changed
- Code formatting is now enforced by `swift-format` (bundled with Xcode — still no
  external dependencies). `make format` fixes, `make lint` checks, and CI fails on any
  deviation. Hand-aligned columns are gone as a result; the formatter is the style guide.
- `make coverage` prints a per-file coverage table, and CI publishes it to the run
  summary.
- AppleScript, `smartdock://` URLs and global hotkeys now enter through a single
  `AppDelegate.performCommand(_:)`. Commands that arrive before launch finishes are
  queued rather than dropped — previously only URLs were, and only after a crash fix.
- Hotkey matching and recording now share one definition in `SmartDockCore`
  (`HotkeyBinding.relevantModifiers` / `normalize` / `matches` / `displayString`).
  Previously the modifier mask was written out separately in `HotkeyManager` and
  `HotkeyRecorder`; if the two had drifted apart, recorded shortcuts would have
  silently stopped firing.
- `ExistentialAny` and `MemberImportVisibility` are enabled package-wide. Both become
  the default in a later language mode, so the migration is done rather than pending —
  and a bare existential now breaks the build instead of accumulating silently.

### Security
- `ci.yml` declares `permissions: contents: read`. It previously inherited the
  repository default, which can include write access — more than a job that runs
  code from pull requests should ever hold.

## [2.0.1] — 2026-08-02

### Added
- CI now runs `make version-check` and builds the signed `.app` bundle, so icon
  generation, entitlements and ad-hoc signing break on the PR instead of mid-release.
- Dependabot watches GitHub Actions and opens one grouped PR per month.

## [2.0.0] — 2026-07-26

### Changed
- Settings UI split into reusable components under `Sources/SmartDock/Views/`:
  `AboutTabView`, `AccessibilityWarningView`, `PositionPicker`, `PositionIcon`, `UI`.
- Hotkey capture extracted from `SettingsWindow` into a dedicated `HotkeyRecorder`.

### Added
- Accessibility warning banner on the Shortcuts tab with **Open System Settings**
  and **Reset Permission** actions.

## [1.9.3] — 2026-07-14

### Added
- Menu bar tooltip shows the active profile, dock position and visibility.
- `make logs` streams live app logs.

### Changed
- Escape closes the Settings window (skipped while recording a hotkey).

## [1.9.0] — 2026-05-22

### Fixed
- `externalDisplayCount()` now skips sleeping and inactive displays, so clamshell
  mode and phantom USB-C hub connections no longer count as an external monitor.

## [1.8.9] — 2026-05-09

### Added
- `AppUpdateWatcher` detects a replaced binary (Homebrew upgrade) and offers to relaunch.
- `AppRelauncher` waits for the current process to exit before starting the new one,
  so an update or permission reset never leaves two instances running.
- Guided Accessibility recovery: after **Reset Permission** the app reopens on the
  Shortcuts tab, opens System Settings, and relaunches itself once permission is granted.

## [1.8.5] — 2026-05-03

### Fixed
- Global hotkeys stopped working after a Homebrew upgrade because ad-hoc re-signing
  resets the Accessibility grant. Monitors are now rebuilt whenever the app becomes
  active, picking up permission changes without a manual restart.

## [1.8.1] — 2026-04-12

### Changed
- Settings redesigned as a tabbed window: **Settings**, **Shortcuts**, **About**.
  The standalone About window was removed.

## [1.7.0] — 2026-04-07

### Added
- Onboarding screen on first launch.
- About window with version and project links.

### Changed
- Accessibility is prompted only on first launch, so Homebrew updates no longer
  re-trigger the system dialog.

## [1.6.0] — 2026-04-05

### Added
- Global keyboard shortcuts (`HotkeyManager`) for toggling autohide, refreshing,
  applying either profile and opening Settings.
- macOS banner notifications on profile switch, with a 3-second cooldown.
- Two-way sync with System Settings via KVO on `com.apple.dock`, guarded against
  feedback loops by comparing against the last applied configuration.

## [1.5.0] — 2026-04-01

### Changed
- Dock sizes stored on the native 0.0–1.0 scale instead of pixels, removing
  pixel → scale → pixel rounding drift. Existing preferences are migrated.

### Removed
- Space-change observer — AppleScript dock changes trigger space notifications,
  which caused an infinite feedback loop.

---

Releases before 1.5.0 are listed on the
[GitHub Releases page](https://github.com/alexeikaratai/smartdock/releases).

[Unreleased]: https://github.com/alexeikaratai/smartdock/compare/v2.0.1...HEAD
[2.0.1]: https://github.com/alexeikaratai/smartdock/compare/v2.0.0...v2.0.1
[2.0.0]: https://github.com/alexeikaratai/smartdock/compare/v1.9.3...v2.0.0
[1.9.3]: https://github.com/alexeikaratai/smartdock/compare/v1.9.0...v1.9.3
[1.9.0]: https://github.com/alexeikaratai/smartdock/compare/v1.8.9...v1.9.0
[1.8.9]: https://github.com/alexeikaratai/smartdock/compare/v1.8.5...v1.8.9
[1.8.5]: https://github.com/alexeikaratai/smartdock/compare/v1.8.1...v1.8.5
[1.8.1]: https://github.com/alexeikaratai/smartdock/compare/v1.7.0...v1.8.1
[1.7.0]: https://github.com/alexeikaratai/smartdock/compare/v1.6.0...v1.7.0
[1.6.0]: https://github.com/alexeikaratai/smartdock/compare/v1.5.0...v1.6.0
[1.5.0]: https://github.com/alexeikaratai/smartdock/releases/tag/v1.5.0
