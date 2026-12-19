# Vitrum

*vi·trum* (Lat. “pane of glass”) — a bare-glass, chromeless macOS WebKit viewport where **menus, keyboard shortcuts, AppKit responder routing, layout geometry, typography, URL normalization, zoom bounds, and browser/URL-bar state machines** are all compiled from checked [Fari 4](https://github.com/WillBeebe/fari) sources via `faric swift`.

Part of the [Catena](https://github.com/WillBeebe/catena) ecosystem · Apache-2.0.

## Architecture

- [`fari/app_state.fari`](fari/app_state.fari) → `FariAppStateGen.swift` — Unified `BrowserState` record, closed `ZoomStep` (`Z50`..`Z300`) machine, navigation & URL-bar state machines, URL-bar command projection, URL scheme policy & prefixes, window title strings, keyboard shortcuts, and AppKit effect/responder selector routing.
- [`fari/menus.fari`](fari/menus.fari) → `FariMenusGen.swift` — Checked AppKit main menu bar (`Vitrum`, `File`, `Edit`, `View`, `Navigate`) and `MachineStore` rendered via `FariMenus.buildNSMenu`.
- [`fari/theme.fari`](fari/theme.fari) → `FariThemeGen.swift` — Checked stylesheet tokens compiled to `CGFloat` / `Color` constants for window dimensions, URL bar geometry, shadow blur/offset/alpha, corner radius, and font size.
- [`tools/farisync/`](tools/farisync/) — Pure Go tool to regenerate and verify byte-for-byte parity with `faric swift` (zero Python).
- [`VitrumCore.swift`](VitrumCore.swift) + [`main.swift`](main.swift) — Minimal AppKit/WebKit OS shell (`Swift 6`, zero third-party dependencies).

## Build & Verify

```zsh
make fari-check
make test
./build.sh
```

`./build.sh` installs `~/Applications/Vitrum.app` (ad-hoc codesigned) and `~/.local/bin/vitrum`. Pass a custom `.app` destination as `$1` for isolated builds.
