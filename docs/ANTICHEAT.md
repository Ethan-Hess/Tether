# Anti-cheat policy

Tether's goal for online games such as Overwatch 2 is to be **an ordinary, transparent compatibility layer**. We don't try to make Tether invisible. We make it *uninteresting*: games run unmodified, and nothing is added to their process beyond Wine and standard DirectX translation DLLs. That's the same setup millions of Steam Deck/Proton and CrossOver users run.

## What Tether will never do

These are hard project rules. PRs that add any of them will be closed.

- Inject code into game processes (`DYLD_INSERT_LIBRARIES`, `task_for_pid`, `mach_vm_write`, DLL injection, hook DLLs).
- Read or write game memory.
- Modify, patch, or replace game or anti-cheat files.
- Spoof hardware identifiers, serial numbers, or MAC addresses, or otherwise misrepresent the machine.
- Hide or disguise Wine. Wine's registry keys, exports such as `wine_get_version`, and similar markers stay as upstream ships them.
- Bypass, stub, or disable anti-cheat drivers or services.
- Ship or integrate third-party overlays, FPS unlockers, trainers, or macro tools.

## What Tether does instead

- **Clean prefixes.** We recommend one bottle per game or launcher, with no leftover tools or DLLs from other software.
- **Unmodified installs.** Games are installed and updated by their own launcher (Steam).
- **Minimal process surface.** The game process contains Wine and the selected graphics backend, and nothing else.
- **Enforced in code.** `OverridePolicy` only allows translation-surface DLL overrides (Direct3D, DXGI, shader compilers, XAudio). `LaunchEnvironment` drops `DYLD_*` and Wine-owned variables from profiles, bottles, and the host shell. Both are covered by tests.
- **Performance overlays are backend-native only:** the Metal Performance HUD (`MTL_HUD_ENABLED`) or `DXVK_HUD`. These are drawn by the translation layer, not injected.

## Honest caveats

- Publishers decide what's allowed on their services. Some explicitly support or tolerate compatibility layers, and some kernel-level anti-cheats (which can't run under Wine at all) block them outright. **Tether can't guarantee that any account is safe.** Check the game's terms and support articles.
- If a game's anti-cheat refuses to run under Wine, the answer is to mark it **Unsupported**, not to work around it.
- Report anti-cheat incidents (kicks, warnings, bans) in an issue using the `anti-cheat` label, with the runtime version, backend, and profile, so we can document them.

## Per-game notes

### Overwatch 2 (via Steam)

- Use the Steam bottle: install Overwatch 2 (Steam app 2357570) through Steam and launch it with `tether steam launch <bottle> 2357570`. The `overwatch` profile is matched by Steam app ID or executable name.
- Open question: whether the Steam version needs the Battle.net app installed or only a Battle.net account login. Not yet checked.
- Default backend order is `dxmt → d3dmetal → dxvk`. On MetalSharp-Wine `0.3.0` (`v18.0.1`), `GRAPHICS_BACKEND` selects Mullion (`dxmt`), Apple GPTK 4.0 beta 4 D3DMetal (`d3dmetal`), or DXVK (`dxvk`) directly with zero files written inside the game folder (Option A: Steam's child games inherit the bottle's `GRAPHICS_BACKEND`). `HideWineExports` is blocked by `LaunchEnvironment.isProtected`.
- Status: **pending live test on macOS `27.3.1` with MetalSharp-Wine `v18.0.1`**. Test results comparing `d3dmetal` (DX12) vs `dxmt` (Mullion, DX11/DX12), FPS, shader stutter, and Cmd+Tab visual freezes (Borderless Windowed and Exclusive Fullscreen) will be recorded here.
