# ADR 0007: Migrate default runtime to MetalSharp-Wine `v18.0.1` (download-on-demand)

**Status:** Accepted

## Context
Tether previously wrapped Mach9 `arm64-11.20-5` (`0.2.0`, Wine 11.20), which lacked arm64 `D3DMetal` (GPTK 4.0 beta 4), Mullion, and newer Wine 12 / FEX fixes. To maximize Overwatch 2 (`2357570`) FPS and eliminate Cmd+Tab visual freezes without maintaining a Wine fork, we evaluated `metalsharp/MetalSharp-Wine` `v18.0.1` on macOS `27.3.1` (`26C91`).

Key inspection findings:
- `metalsharp-wine-18.0.1-arm64.tar.xz` (1.26 GB) is unsigned and omits `wine.app` and its `com.apple.developer.cross-architecture-support` provisioning profile (32-bit Windows apps cannot run).
- `MetalSharp-Wine-18.0.1-arm64.zip` (1.63 GB, SHA-256 `debcdafb7d8a2085d58361025a7e893eec62556f6784e4f39ba5ebb3fee9b4a8`, `TeamIdentifier=TQK8H7V7RP`) is **Notarized Developer ID**, carries the entitled `wine.app` (`CDHash=1aa66d49c19b931aeaa31384e99fa510578ac37d`), and includes Apple-signed GPTK 4.0 beta 4 `D3DMetal.framework` (`4.0b4`), `CrossArchitecture.framework`, `libd3dshared.dylib`, `libcrossarchitecture.so`, and `libmetalirconverter.dylib`.
- Unpacked size is **3.6 GB** — embedding it in `Tether.app` would bloat the app/DMG past GitHub Releases' 2 GiB single-asset limit.
- MetalSharp-Wine selects graphics lanes via `GRAPHICS_BACKEND` (`dxmt`, `d3dmetal`, `vkd3d`, `dxvk`, `wine`), not Mach9's `WINE_COMPATDB_FILE`.

## Decisions
1. **Add MetalSharp-Wine `v18.0.1` as runtime `0.4.0` (`minimumMacOS: "27.0"`).** Keep Mach9 `0.3.0` (`v0.4.0`, `minimumMacOS: "26.4"`) in `catalog.json` for rollback and macOS 26.x hosts.
2. **Download-on-demand by default (supersedes ADR 0006's embedding default).** `scripts/package-app.sh` defaults to `--no-runtime` so `Tether.app` remains a few MB. Users click **Download & Install Runtime…** in-app (with live byte progress, SHA-256 verification, and `ditto -x -k` extraction preserving symlinks and signatures). `--embed-runtime` remains available for offline/local testing and guards `wine.app` plus all Apple-signed binaries from re-signing.
3. **Option A for Steam per-game backend selection.** Tether sets `GRAPHICS_BACKEND` via the launch environment only and writes zero files inside Steam game directories (avoiding `.metalsharp/launch.env` side effects inside game folders).
4. **Strict legal & anti-cheat boundaries.**
   - **AGPL-3.0 boundary:** Zero scripts or glue source copied from MetalSharp-Wine. Tether only downloads, hash-verifies, unpacks, and spawns the unmodified signed archive via `posix_spawn` (LGPL-2.1 host boundary).
   - **Apple proprietary / beta terms:** GPTK 4.0 beta 4 (`D3DMetal`, `CrossArchitecture`) is limited to **non-commercial distribution**, Apple-branded hardware, unmodified, and in its entirety; Metal Shader Converter `4.0b3` is limited to shader conversion only, unmodified, on Apple hardware.
   - **Anti-cheat (ADR 0003):** `HideWineExports`, `GRAPHICS_BACKEND`, and `D3DMETAL_RUNTIME_DIR` are added to `LaunchEnvironment.isProtected(_:)`.

## Exit Trigger
If Tether ever becomes **commercial or paid**, or if Apple modifies or revokes the GPTK 4.0 beta / Metal Shader Converter license terms, remove MetalSharp-Wine `0.4.0`'s bundled/auto-fetched Apple binaries and revert to user-imported GPTK (`UserComponents/d3dmetal`) plus open-source backends only.

## Consequences
- `Tether.app` and release DMGs stay tiny and well below GitHub Releases' 2 GiB limit.
- Tether does not directly redistribute Apple proprietary binaries or AGPL-3.0 archives; users download the notarized upstream archive directly from GitHub.
- Steam child games share the bottle's `GRAPHICS_BACKEND` until a future opt-in per-game mechanism is chosen.
- Requires macOS 27+ for `0.4.0` (`0.3.0` serves macOS 26.4–26.x).
