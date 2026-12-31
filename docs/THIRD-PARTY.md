# Third-party components in the runtimes

What Tether's pinned Wine runtimes contain and under which licences, as far as could be verified. This is an engineering inventory, **not legal advice**. Its source of truth for the app is [`Sources/TetherKit/Resources/Notices/components.json`](../Sources/TetherKit/Resources/Notices/components.json) with the licence texts beside it; the app's Notices screen and `Contents/Resources/Notices` are generated from that, and a test checks that every entry has its licence text.

> [!CAUTION]
> **Redistribution & commercial-use constraints**
> - **Download-on-demand (default):** `Tether.app` does **not** bundle MetalSharp-Wine, Apple's `D3DMetal`, `CrossArchitecture`, or `libmetalirconverter.dylib`. When the user clicks **Download & Install Runtime…**, Tether fetches the unmodified signed upstream archive (`MetalSharp-Wine-18.0.1-arm64.zip`) directly from GitHub, verifies its pinned SHA-256, and unpacks it into `~/Library/Application Support/Tether/Runtimes/0.4.0`.
> - **Non-commercial only / unmodified / in-its-entirety / Apple beta terms:** Apple's Game Porting Toolkit `4.0 beta 4` (`D3DMetal.framework` & `CrossArchitecture.framework`) restricts distribution to **non-commercial purposes** (section 2A(iii)), **Apple-branded hardware only** (section 2C), **framework in its entirety** (section 2C), **unmodified** with Apple signatures intact (section 2D), and with notices retained (section 2A). Apple's Metal Shader Converter `4.0 beta 3` (`libmetalirconverter.dylib`) restricts use to the **sole purpose of shader conversion** (section 2B), **Apple hardware only**, **unmodified**, with notices retained. **If Tether ever becomes commercial/paid (or if Apple changes or revokes beta terms), bundled/auto-fetched Apple binaries must be removed and replaced with user-imported GPTK.**
> - **AGPL-3.0 boundary:** MetalSharp-Wine's own scripts, build glue, launcher, and Steam bridge are **AGPL-3.0-or-later**. Tether copies **zero** AGPL-3.0 source code into this repository. It only downloads, hash-verifies, unpacks, and spawns the unmodified signed release archive via `posix_spawn`, preserving Tether's LGPL-2.1 host boundary.

## Runtimes in `catalog.json`

- **Runtime `0.4.0` (default on macOS 27+):** MetalSharp-Wine `v18.0.1` (`MetalSharp-Wine-18.0.1-arm64.zip`, `TeamIdentifier=TQK8H7V7RP`, Notarized Developer ID, SHA-256 `debcdafb7d8a2085d58361025a7e893eec62556f6784e4f39ba5ebb3fee9b4a8`).
- **Runtime `0.3.0` (rollback / macOS 26.4–26.x):** Mach9 `v0.4.0` (`athei/mach9`, Wine `wine-11.21-54`, `TeamIdentifier=WLKUUJD25W`, Notarized Developer ID).

## MetalSharp-Wine `v18.0.1` engine components

| Component | Source | Licence | Notes |
|-----------|--------|---------|-------|
| MetalSharp-Wine glue/scripts/launcher | [metalsharp/MetalSharp-Wine](https://github.com/metalsharp/MetalSharp-Wine/releases/tag/v18.0.1) | AGPL-3.0-or-later | Separate unmodified archive; zero source copied into Tether |
| Wine (`12.0-rc1` / `wine-11.22-537-g64208c074e5`) | [source/wine](https://github.com/metalsharp/MetalSharp-Wine/tree/source/wine) | LGPL-2.1-or-later | Includes WineForge fixes and msync (USync 6) |
| FEX (`2610`) | [source/fex](https://github.com/metalsharp/MetalSharp-Wine/tree/source/fex) | MIT | Linked helpers retain their own permissive licences in `share/licenses/fex` |
| Mullion (`metalsharp-2.1-main`, DXMT fork) | [aaf2tbz/mullion](https://github.com/aaf2tbz/mullion) | LGPL-2.1-or-later | D3D9–12 → Metal |
| DXVK (`3.2.1` with d7vk) | [metalsharp/MetalVulkan](https://github.com/metalsharp/MetalVulkan) | Zlib | `dxbc-spirv` (MIT) beside it |
| vkd3d-proton (`MetalVulkan 14.1`) | [metalsharp/MetalVulkan](https://github.com/metalsharp/MetalVulkan) | LGPL-2.1-or-later | D3D12 → Vulkan |
| MoltenVK (`1.4.3`) | [metalsharp/MetalVulkan](https://github.com/metalsharp/MetalVulkan) | Apache-2.0 | Vulkan 1.4 → Metal |
| WineMetalGL (`4.10.0`) | [metalsharp/WineMetalGL](https://github.com/metalsharp/WineMetalGL) | LGPL-3.0-only | OpenGL 1.0–4.6 → Metal |
| MetalCL (`1.4.0`) | [metalsharp/MetalCL](https://github.com/metalsharp/MetalCL) | LGPL-3.0-or-later | OpenCL 3.1 → Metal |
| `libmetalsharp-cache.dylib`, `cabextract`, `OpenComposite`, `lib/linuxhost` | [v18.0.1](https://github.com/metalsharp/MetalSharp-Wine/tree/v18.0.1) | GPL-3.0 / mixed | Present inside downloaded archive; `linuxhost` is unused by Tether |

## Proprietary components (inside downloaded MetalSharp-Wine `v18.0.1` only)

| Component | Owner | Terms |
|-----------|-------|-------|
| `D3DMetal.framework` & `CrossArchitecture.framework` (`4.0b4`) | Apple | GPTK 4.0 beta 4 license (`Apple-GPTK-4.0b4.txt`): non-commercial only, Apple hardware only, unmodified, framework in its entirety |
| `libmetalirconverter.dylib` (`4.0b3`) | Apple | Metal Shader Converter SLA (`Apple-Metal-Shader-Converter.txt`): shader conversion only, Apple hardware only, unmodified |
| DXC, `d3dcompiler_47.dll`, VC++ 2015–2022, Core Fonts, Edge WebView2 | Microsoft | Microsoft redistribution terms (`Notice-Microsoft.txt`) |
| `SteamSetup.exe`, `lsteamclient` / `libsteam_api.dylib` | Valve | Steam Subscriber Agreement & Steamworks SDK license (`Notice-Valve.txt`, `Valve-Steamworks-SDK.txt`) |
| FMOD Engine & Studio | Firelight Technologies | FMOD license (`Notice-FMOD.txt`) |

## Mach9 `0.2.0` rollback engine components

| Component | Source | Licence |
|-----------|--------|---------|
| Mach9 own code | [athei/mach9](https://github.com/athei/mach9) | Zlib |
| Wine (`11.20-33-g10f3ccc905`) | [athei/wine](https://github.com/athei/wine) | LGPL-2.1-or-later |
| FEX, DXMT, vkd3d-proton, Mesa/KosmicKrisp | `athei/{FEX,dxmt,vkd3d-proton,mesa}` | MIT / LGPL-2.1-or-later |

## Libraries (shared dylibs)

The downloaded `MetalSharp-Wine-18.0.1-arm64.zip` ships full upstream license texts for 55+ components inside `share/licenses/` (including `share/licenses/README.md`). Rows marked unverified in `components.json` (`GMP`, `libidn2`, `libintl`, `libtasn1`, `libunistring`) still rest on metadata and are marked with `?` in the Notices screen.
