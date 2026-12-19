# Vitrum

*vi·trum* (Lat. “pane of glass”) — a bare-glass, chromeless macOS WebKit viewport whose menus, URL normalization policy, zoom bounds, and navigation state machines are compiled from checked [Fari 4](https://github.com/WillBeebe/fari) sources via `faric swift`.

Part of the [Catena](https://github.com/WillBeebe/catena) ecosystem · Apache-2.0.

## Architecture

- [`fari/app_state.fari`](fari/app_state.fari) → `FariAppStateGen.swift` — URL scheme normalization, window title precedence, zoom step policy, navigation lifecycle, and floating URL bar overlay state machine.
- [`fari/menus.fari`](fari/menus.fari) → `FariMenusGen.swift` — Checked AppKit main menu bar (`Vitrum`, `File`, `Edit`, `View`, `Navigate`) and `MachineStore` state machine rendered via `FariMenus.buildNSMenu`.
- [`tools/farisync/`](tools/farisync/) — Pure Go tool to regenerate and verify byte-for-byte parity with `faric swift` (zero Python).
- [`VitrumCore.swift`](VitrumCore.swift) + [`main.swift`](main.swift) — Thin AppKit/WebKit shell (`Swift 6`, zero third-party dependencies).

## Build & Verify

```zsh
make fari-check
make test
./build.sh
```

`./build.sh` installs `~/Applications/Vitrum.app` (ad-hoc codesigned) and `~/.local/bin/vitrum`. Pass a custom `.app` destination as `$1` for isolated builds.
