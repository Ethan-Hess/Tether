# Tether

**Run Windows games on Apple Silicon Macs. Open source, low overhead, and no tricks.**

Tether is an open-source alternative to CrossOver for macOS. It pairs a native Swift/SwiftUI app with a curated [Wine](https://www.winehq.org/) runtime and Metal-native DirectX translation, so you can run Windows games, and the Steam launcher, in isolated "bottles."

> [!WARNING]
> **Pre-alpha.** The app, CLI, and Steam flow work in manual tests, and `scripts/package-app.sh` builds a `Tether.app` with the Wine runtime embedded, but there is no published release yet and builds are ad-hoc signed (one "Open Anyway"). See [Roadmap](#roadmap).

## Goals

1. **Minimal translation overhead.** Use the shortest path from DirectX to Metal (DXMT or D3DMetal, with no Vulkan hop where possible), Mach-semaphore sync (msync), persistent shader caches, and no logging in release launches.
2. **Behave like a plain compatibility layer.** Tether never injects into, hooks, or patches a game process, and never spoofs or hides anything. Online games see exactly what every Proton or CrossOver user runs: Wine plus standard translation DLLs. This is a deliberate design constraint, enforced in code. See [docs/ANTICHEAT.md](docs/ANTICHEAT.md).
3. **Native and boring.** A small Swift app with no Electron, no background daemons, and no telemetry.

## How it works

```
 Tether.app / tether CLI          (Swift: bottles, profiles, launch planning)
          │  posix_spawn + environment only. Never in the game's address space.
          ▼
 Wine (native arm64; FEX translates x86 code. See ADR 0005, in progress)
          │
          ▼
 Graphics backend (pluggable, chosen per game)
   ├─ Mullion/DXMT  D3D9–12 → Metal                  (default on MetalSharp-Wine 0.3.0)
   ├─ D3DMetal      D3D10–12 → Metal                 (Apple GPTK 4.0b4 in downloaded runtime, or user-imported)
   ├─ DXVK          D3D3–11 → Vulkan → MoltenVK → Metal
   └─ wined3d       → OpenGL / WineMetalGL           (fallback)
          │
          ▼
 Metal / macOS
```

The full design is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Requirements

- Apple Silicon Mac (M1 or newer)
- macOS 14 Sonoma or newer to build and run the app. Running games with the planned arm64 + FEX runtime needs macOS 26.4+ ([ADR 0005](docs/adr/0005-arm64-wine-with-fex.md)). Rosetta 2 is only needed for the earlier x86_64 runtime.
- Xcode 16+ or the Swift 6 command line tools, to build

## Install

Installs work once a release is published.

**Homebrew (recommended)**

```sh
brew tap ethan-hess/tether https://github.com/Ethan-Hess/Tether
brew install --cask ethan-hess/tether/tether
```

Homebrew 6 and later only load casks from taps you have trusted. Installing by the full name trusts just this one cask; if Homebrew still refuses, run `brew trust --cask ethan-hess/tether/tether` first.

**DMG**

Download the DMG from the [Releases](https://github.com/Ethan-Hess/Tether/releases) page and drag Tether to Applications.

**First launch.** Tether isn't notarized yet, so macOS asks you to approve it once, whichever way you installed: open System Settings → Privacy & Security and click "Open Anyway". If you'd rather use the terminal, `xattr -dr com.apple.quarantine /Applications/Tether.app` has the same effect.

**Updates.** Tether updates itself (Tether menu → Check for Updates…). Updates installed this way don't ask for approval again. `brew upgrade --cask tether` also works once the release's cask pull request has been merged; pick one method and stick with it so the two don't disagree about the installed version.

**Uninstall.** `brew uninstall --cask tether`, or see [docs/UNINSTALL.md](docs/UNINSTALL.md).

## Quick start (developers)

```sh
git clone https://github.com/Ethan-Hess/Tether.git
cd Tether
./scripts/bootstrap.sh        # checks toolchain, Rosetta, build deps
swift build
./scripts/test.sh             # runs the test suite (works with the CLT or Xcode)

swift run tether doctor       # check this Mac
swift run tether runtime install   # pinned arm64 runtime (needs macOS 26.4+)
swift run tether bottle create steam
swift run tether bottle list
swift run TetherApp           # SwiftUI app
```

Install Steam into the bottle and launch a game (Steam's installer is Valve's `SteamSetup.exe`, downloaded separately):

```sh
swift run tether run --wait steam ~/Downloads/SteamSetup.exe /S
swift run tether run steam 'C:\Program Files (x86)\Steam\Steam.exe'   # log in, install a game
swift run tether steam list steam                                     # installed games and app IDs
swift run tether steam launch steam <appid>
swift run tether bottle set steam --arg=-silent                       # extra launch arguments for this bottle (use the = form)
swift run tether env steam 'C:\Program Files (x86)\Steam\Steam.exe'   # inspect the exact launch env
```

To install Tether as an app, see [Install](#install). Build the app (a real `Tether.app` with the runtime inside, and a DMG) with [scripts/package-app.sh](docs/BUILDING.md#tetherapp-and-the-dmg); remove Tether with [docs/UNINSTALL.md](docs/UNINSTALL.md).

Set `TETHER_HOME=/some/dir` to keep bottles and runtimes somewhere other than `~/Library/Application Support/Tether`.

## Game profiles

Profiles are small JSON files that choose a backend order, sync mode, Windows version, and safe tweaks for a game. Built-in profiles live in [Sources/TetherKit/Resources/Profiles](Sources/TetherKit/Resources/Profiles). User profiles in `~/Library/Application Support/Tether/Profiles` override them by `id`.

```json
{
  "id": "overwatch",
  "name": "Overwatch 2",
  "executables": ["Overwatch.exe"],
  "steamAppIDs": [2357570],
  "backendPreference": ["dxmt", "d3dmetal", "dxvk"],
  "sync": "msync",
  "windowsVersion": "win10"
}
```

Profiles can't override arbitrary DLLs or set injection-capable variables (`DYLD_*`, `WINEDLLOVERRIDES`, and others). The launcher drops those and warns about them.

| Game / app  | Profile     | Status      |
|-------------|-------------|-------------|
| Steam       | `steam`     | Installs, logs in and launches a game in one manual test (macOS 26.6.2) |
| Overwatch 2 | `overwatch` | Untested (via Steam) |

## Anti-cheat

Short version: Tether makes no attempt to evade anti-cheat, and its architecture makes evasion impossible to add by accident. It runs games unmodified in a clean prefix, with nothing injected. Whether a publisher allows play through a compatibility layer is their call, so check their policy. Details are in [docs/ANTICHEAT.md](docs/ANTICHEAT.md).

## Roadmap

The full plan, with 1.0 exit criteria and risks, is in **[ROADMAP.md](ROADMAP.md)**.

- [x] **M0 Foundations:** TetherKit, CLI, app skeleton, launch policy
- [ ] **M1 First light:** reproducible Wine + DXMT/DXVK runtime, built in CI
- [ ] **M2 Launchers:** Steam end to end
- [ ] **M3 Graphics coverage:** D3D9 through D3D12, Vulkan, OpenGL
- [ ] **M4 Performance:** `tether bench`, msync, shader caches, input latency
- [ ] **M5 Product UX:** library, one-click launcher setup, shortcuts
- [ ] **M6 Distribution:** app bundle, embedded runtime, DMG, Sparkle updates, rollback, notices and uninstall are built; notarization is waiting on a Developer ID certificate
- [ ] **M7 1.0:** compatibility database, 50+ Gold titles

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Design decisions are recorded in [docs/adr](docs/adr).

## Credits

Tether is glue. The hard work is done by:
[Wine](https://gitlab.winehq.org/wine/wine) (including CodeWeavers' extensive upstream contributions),
[DXMT](https://github.com/3Shain/dxmt),
[DXVK](https://github.com/doitsujin/dxvk),
[MoltenVK](https://github.com/KhronosGroup/MoltenVK),
[vkd3d-proton](https://github.com/HansKristian-Work/vkd3d-proton),
Apple's [Game Porting Toolkit](https://developer.apple.com/games/game-porting-toolkit/),
and prior art from [Whisky](https://github.com/Whisky-App/Whisky).

## License

[LGPL-2.1](LICENSE), the same license as Wine. `Tether.app` does **not** bundle a Wine runtime by default; users download the unmodified signed upstream runtime (`MetalSharp-Wine v18.0.1`, or Mach9 `0.2.0` for rollback / macOS 26.x) on demand. Bundled components inside the downloaded runtime keep their own licenses — including AGPL-3.0 glue and Apple's non-commercial terms for GPTK 4.0 beta 4 `D3DMetal` and Metal Shader Converter. If Tether ever becomes commercial/paid, auto-fetched Apple binaries must be removed and replaced with user-imported GPTK. See [docs/THIRD-PARTY.md](docs/THIRD-PARTY.md).

Tether is not affiliated with CodeWeavers, Apple, Blizzard, or any game publisher. CrossOver is a trademark of CodeWeavers, Inc.
