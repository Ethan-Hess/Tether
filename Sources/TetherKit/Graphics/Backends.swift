import Foundation

public struct DXMTBackend: GraphicsBackend {
    public init() {}
    public let id = GraphicsBackendID.dxmt
    public let displayName = "DXMT / Mullion (D3D9–12 → Metal)"
    /// Covers Mullion (D3D9–12) on `graphics-env` runtimes; plain DXMT covers D3D10/11.
    public let supportedAPIs: Set<DirectXAPI> = [.d3d9, .d3d10, .d3d11, .d3d12]
    // winemetal.dll is DXMT's PE↔unix bridge; its unix side (winemetal.so) lives in the runtime lib dir.
    public let providedDLLs = ["d3d11", "dxgi", "d3d10core", "winemetal"]
    public var dllOverrides: [DLLOverride] {
        ["d3d11", "dxgi", "d3d10core"].map { DLLOverride($0, .nativeThenBuiltin) }
    }
    public let graphicsEnvValue: String? = "dxmt"

    public func isAvailable(runtime: WineRuntime, paths: TetherPaths) -> Bool {
        if runtime.supports(feature: GraphicsBackends.graphicsEnvFeature) { return true }
        return FileManager.default.fileExists(atPath: sourceDirectory(runtime: runtime, paths: paths).path)
    }

    public func environment(options: BackendOptions) -> [String: String] {
        var env: [String: String] = [:]
        if !options.debug {
            env["DXMT_LOG_LEVEL"] = "none"
            env["MULLION_LOG_LEVEL"] = "none"
        }
        if options.showHUD { env["MTL_HUD_ENABLED"] = "1" }
        return env
    }
}

public struct DXVKBackend: GraphicsBackend {
    public init() {}
    public let id = GraphicsBackendID.dxvk
    public let displayName = "DXVK + MoltenVK (D3D9–11 → Vulkan → Metal)"
    public let supportedAPIs: Set<DirectXAPI> = [.d3d9, .d3d10, .d3d11]
    public let providedDLLs = ["d3d9", "d3d10core", "d3d11", "dxgi"]
    public var dllOverrides: [DLLOverride] {
        providedDLLs.map { DLLOverride($0, .nativeThenBuiltin) }
    }
    public let graphicsEnvValue: String? = "dxvk"

    public func isAvailable(runtime: WineRuntime, paths: TetherPaths) -> Bool {
        if runtime.supports(feature: GraphicsBackends.graphicsEnvFeature) { return true }
        return FileManager.default.fileExists(atPath: sourceDirectory(runtime: runtime, paths: paths).path)
    }

    public func environment(options: BackendOptions) -> [String: String] {
        var env: [String: String] = [
            "DXVK_STATE_CACHE_PATH": options.cacheDirectory.appendingPathComponent("dxvk").path,
            // Prefer recovering over crashing when Metal reports a lost device.
            "MVK_CONFIG_RESUME_LOST_DEVICE": "1",
        ]
        if !options.debug {
            env["DXVK_LOG_LEVEL"] = "none"
            env["MVK_CONFIG_LOG_LEVEL"] = "0"
        }
        if options.showHUD {
            env["DXVK_HUD"] = "fps,frametimes,gpuload"
            env["MTL_HUD_ENABLED"] = "1"
        }
        return env
    }
}

/// Apple's D3DMetal from the Game Porting Toolkit.
///
/// Tether itself does not redistribute D3DMetal in `Tether.app`. On MetalSharp-Wine (`0.3.0`),
/// the user downloads the unmodified upstream release on demand, which includes GPTK 4.0 beta 4
/// arm64 D3DMetal for non-commercial use. On other runtimes, users import it themselves into
/// `UserComponents/d3dmetal`.
public struct D3DMetalBackend: GraphicsBackend {
    public init() {}
    public let id = GraphicsBackendID.d3dmetal
    public let displayName = "D3DMetal (Apple GPTK, D3D10–12 → Metal)"
    public let supportedAPIs: Set<DirectXAPI> = [.d3d10, .d3d11, .d3d12]
    // GPTK's DLLs are Wine-builtin modules: loaded from the runtime itself (MetalSharp-Wine)
    // or from WINEDLLPATH (user import), so nothing is copied into system32.
    public let providedDLLs: [String] = []
    public var dllOverrides: [DLLOverride] {
        ["d3d11", "d3d12", "dxgi"].map { DLLOverride($0, .builtin) }
    }
    public let graphicsEnvValue: String? = "d3dmetal"

    public func isAvailable(runtime: WineRuntime, paths: TetherPaths) -> Bool {
        if runtime.supports(feature: GraphicsBackends.graphicsEnvFeature) {
            return FileManager.default.fileExists(atPath: runtime.bundledD3DMetalDirectory.path)
        }
        return FileManager.default.fileExists(atPath: sourceDirectory(runtime: runtime, paths: paths).path)
    }

    public func sourceDirectory(runtime: WineRuntime, paths: TetherPaths) -> URL {
        if runtime.supports(feature: GraphicsBackends.graphicsEnvFeature) {
            return runtime.bundledD3DMetalDirectory
        }
        return paths.userComponents.appendingPathComponent("d3dmetal", isDirectory: true)
    }

    public func builtinSearchPath(runtime: WineRuntime, paths: TetherPaths) -> URL? {
        // MetalSharp-Wine loads D3DMetal from its own share/metalsharp/runtime directory.
        if runtime.supports(feature: GraphicsBackends.graphicsEnvFeature) { return nil }
        return sourceDirectory(runtime: runtime, paths: paths)
    }

    public func environment(options: BackendOptions) -> [String: String] {
        var env: [String: String] = [:]
        if options.showHUD { env["MTL_HUD_ENABLED"] = "1" }
        return env
    }
}

/// Graphics chosen by the runtime, not by Tether (e.g. Mach9, whose compatibility database
/// selects DXMT or wined3d per executable). Passive: no DLLs are copied, no overrides are set,
/// so the runtime's own selection is never disturbed.
public struct RuntimeManagedBackend: GraphicsBackend {
    public init() {}
    public let id = GraphicsBackendID.runtimeManaged
    public let displayName = "Runtime-managed (DXMT or wined3d, chosen per game by the runtime)"
    public let supportedAPIs: Set<DirectXAPI> = [.d3d9, .d3d10, .d3d11]
    public let providedDLLs: [String] = []
    public let dllOverrides: [DLLOverride] = []

    public func isAvailable(runtime: WineRuntime, paths: TetherPaths) -> Bool {
        runtime.supports(feature: GraphicsBackends.managedFeature)
    }

    /// No environment: the HUD goes through Mach9's `metal_hud` rule (CompatRules.swift),
    /// which its authors ask launchers to use instead of `MTL_HUD_` variables.
    public func environment(options: BackendOptions) -> [String: String] { [:] }
}

public struct WineD3DBackend: GraphicsBackend {
    public init() {}
    public let id = GraphicsBackendID.wined3d
    public let displayName = "wined3d (Wine built-in / WineMetalGL fallback)"
    public let supportedAPIs: Set<DirectXAPI> = [.d3d9, .d3d10, .d3d11]
    public let providedDLLs: [String] = []
    public let dllOverrides: [DLLOverride] = []
    public let graphicsEnvValue: String? = "wine"

    /// Built into Wine, so it's always available.
    public func isAvailable(runtime: WineRuntime, paths: TetherPaths) -> Bool { true }

    public func environment(options: BackendOptions) -> [String: String] {
        var env: [String: String] = [:]
        if options.showHUD { env["MTL_HUD_ENABLED"] = "1" }
        return env
    }
}
