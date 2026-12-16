# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project
uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.9.5] - 2026-12-16

### Added
- Dial-in: settings and results per coffee and profile, shot by shot
- Finish the bag: doses that use up a nearly empty bag, with its own switch
- Meticulous: pairing, for firmware that requires authorization
- Meticulous: software and firmware version, update progress
- Filters: stock counts down per shot and brew, "Filters low" alert
- Pour Over Auto: step for a Melodrip / distributor
- Statistics: bags open their bean, "Not brewed yet", counter for unlocked countries

### Changed
- Beans: used-up bags as compact rows
- Espresso style: turbo also by pressure
- Pre Shot: takes over the profile loaded on the machine
- Pre Brew: a profile brings the coffee of its last pour over

### Fixed
- Deleted shots no longer count against the bag
- Empty bag reopens when a shot moves to another bean
- Pour Over Auto: no reaction while weighing in My Coffee Desk

## [0.9.4] - 2026-11-30

### Added
- Statistics: activity, beans, gear, profiles
- Coffee origins: countries, regions, varieties
- Espresso mode for machines without app connection
- Espresso style per profile and shot
- Pressure sensors: Pressensor, Bookoo Espresso Monitor
- Scales: DiFluid Microbalance, Varia AKU, Eureka Precisa / Solobarista, Timemore (not yet tested)
- Drag rating: seven axes, auto stars
- Quick setup for shots brewed while the app was closed
- Pour over profiles: up to ten pours
- History: machine badge per view
- Own name for the Espresso view

### Changed
- Compare: cursor across the longer shot
- Post card: empty after Save, with Undo
- Shot chart: no trailing retraction
- Snackbars: hide after 3 s

### Fixed
- Grind display for rotary grinders
- Pour over grind restored
- Freeze when connecting to the Meticulous
- Bean link import: retry when rate-limited

## [0.9.3] - 2026-11-17

### Changed
- Introduction: every screen it opens has Continue at the bottom (also on
  the Meticulous, GaggiMate and Scales pages); the back arrow returns to the
  same introduction page.
- Value ruler: drag anywhere on the panel, including the big number; the
  keyboard icon still opens the input.
- Beans: the currency moved to Settings → Beans → Form, under Cost.
- Grinders: clicks read either as plain clicks (Comandante, "45") or as
  rotations, now also rotation.number.click (1Zpresso K-Ultra). With
  rotations you pick how many the dial turns instead of From/To; with one
  the reading leaves the rotation out ("4.6"), with more it leads ("1.4.6")
  and Pre-Shot offers the rotations above the grind ruler.

### Fixed
- Pre Shot: a profile started on the machine now brings its bean, dose and
  grind even when the Pre Shot card was not in view.
- iOS: bean photos no longer disappear after an app update.

## [0.9.2] - 2026-11-14

### Added
- Beans: choose the currency of bean prices.

### Changed
- Pre Shot: switching the profile brings back the last coffee used with it,
  with its dose and grind.
- Profiles: the list follows changes made on the Meticulous, and the Add
  profile dialog reloads it from the machine.
- Sync: appearance settings stay per device.
- Android: camera, Bluetooth and location are optional, so Google Play no
  longer hides the app on devices without them.

### Fixed
- Live: the machine's water check counts as preparation, not as a running
  brew.
- Backup: password fields stay out of autofill, and Next moves to the repeat
  field.

## [0.9.1] - 2026-11-12

First public release (pre-release).

[0.9.5]: https://github.com/tangenzzz/beand/releases/tag/v0.9.5
[0.9.4]: https://github.com/tangenzzz/beand/releases/tag/v0.9.4
[0.9.3]: https://github.com/tangenzzz/beand/releases/tag/v0.9.3
[0.9.2]: https://github.com/tangenzzz/beand/releases/tag/v0.9.2
[0.9.1]: https://github.com/tangenzzz/beand/releases/tag/v0.9.1
