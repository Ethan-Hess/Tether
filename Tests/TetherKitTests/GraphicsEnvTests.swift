import Foundation
import Testing
@testable import TetherKit

/// Runtimes that select built-in graphics lanes via `GRAPHICS_BACKEND` (MetalSharp-Wine v18.0.1).
@Suite struct GraphicsEnvTests {
    let home = TempHome()
    let runtime: WineRuntime
    let bottle: Bottle

    init() throws {
        runtime = WineRuntime(
            root: home.paths.runtimes.appendingPathComponent("0.4.0"),
            manifest: RuntimeManifest(
                version: "0.4.0",
                wineVersion: "12.0-rc1",
                features: ["msync", "fex", "arm64ec", "graphics-env", "notarized-loader", "bundled-d3dmetal"],
                components: [],
                upstreamTeamIdentifier: "TQK8H7V7RP"
            )
        )
        try FileManager.default.createDirectory(at: runtime.root, withIntermediateDirectories: true)
        try JSONEncoder().encode(runtime.manifest).write(to: runtime.root.appendingPathComponent("runtime.json"))
        bottle = try BottleStore(paths: home.paths).create(name: "ms")
    }

    @Test func resolvesDirectBackendsWithoutManagedMode() {
        #expect(GraphicsBackends.resolve(bottleChoice: nil, profile: nil, runtime: runtime, paths: home.paths).id == .dxmt)
        #expect(GraphicsBackends.resolve(bottleChoice: .dxvk, profile: nil, runtime: runtime, paths: home.paths).id == .dxvk)
        #expect(GraphicsBackends.resolve(bottleChoice: .wined3d, profile: nil, runtime: runtime, paths: home.paths).id == .wined3d)
        // Without D3DMetal.framework on disk, d3dmetal falls through to dxmt.
        #expect(GraphicsBackends.resolve(bottleChoice: .d3dmetal, profile: nil, runtime: runtime, paths: home.paths).id == .dxmt)
    }

    @Test func selectsBundledD3DMetalWhenPresent() throws {
        try FileManager.default.createDirectory(at: runtime.bundledD3DMetalDirectory, withIntermediateDirectories: true)
        let backend = GraphicsBackends.resolve(bottleChoice: .d3dmetal, profile: nil, runtime: runtime, paths: home.paths)
        #expect(backend.id == .d3dmetal)
        let env = LaunchEnvironment(bottle: bottle, runtime: runtime, backend: backend, profile: nil, paths: home.paths)
        #expect(env.variables["GRAPHICS_BACKEND"] == "d3dmetal")
        #expect(env.variables["WINEDLLPATH"] == nil)
        #expect(env.variables["WINEDLLOVERRIDES"] == "winemenubuilder.exe=")
        #expect(env.variables["WINE_COMPATDB_FILE"] == nil)
        #expect(env.variables["WINEMSYNC"] == "1")
        #expect(env.variables["WINEDEBUG"] == "-all")
        #expect(env.variables["FEX_SILENTLOG"] == "1")
    }

    @Test func dxmtSetsSilentLoggingAndGraphicsBackend() {
        let backend = DXMTBackend()
        let env = LaunchEnvironment(bottle: bottle, runtime: runtime, backend: backend, profile: nil, paths: home.paths)
        #expect(env.variables["GRAPHICS_BACKEND"] == "dxmt")
        #expect(env.variables["DXMT_LOG_LEVEL"] == "none")
        #expect(env.variables["MULLION_LOG_LEVEL"] == "none")
        #expect(env.variables["VKD3D_DEBUG"] == "none")
        #expect(env.variables["FEX_SILENTLOG"] == "1")
        #expect(env.variables["WINEDLLOVERRIDES"] == "winemenubuilder.exe=")
    }

    @Test func hudSetsMetalHUDOnAllGraphicsEnvLanes() {
        var b = bottle
        b.config.showPerformanceHUD = true
        for backend in [DXMTBackend(), DXVKBackend(), D3DMetalBackend(), WineD3DBackend()] as [any GraphicsBackend] {
            let env = LaunchEnvironment(bottle: b, runtime: runtime, backend: backend, profile: nil, paths: home.paths)
            #expect(env.variables["MTL_HUD_ENABLED"] == "1", "\(backend.id) should enable Metal HUD")
        }
    }

    @Test func planDoesNotIgnoreSupportedBackendsAndWritesNoCompatRules() throws {
        var b = bottle
        b.config.backend = .dxvk
        let plan = try Launcher(paths: home.paths, profiles: ProfileLibrary(profiles: []))
            .plan(LaunchRequest(bottle: b, executable: "C:\\game.exe"))
        #expect(plan.ignoredBackendChoice == nil)
        #expect(plan.compatRules.rules.isEmpty)
        #expect(plan.environment.variables["GRAPHICS_BACKEND"] == "dxvk")
        #expect(plan.environment.variables["WINE_COMPATDB_FILE"] == nil)
    }

    @Test func debugDisablesSilentLoggingFlags() {
        let dxmtDebug = LaunchEnvironment(
            bottle: bottle, runtime: runtime, backend: DXMTBackend(), profile: nil, paths: home.paths,
            options: .init(debug: true)
        )
        #expect(dxmtDebug.variables["DXMT_LOG_LEVEL"] == nil)
        #expect(dxmtDebug.variables["MULLION_LOG_LEVEL"] == nil)
        #expect(dxmtDebug.variables["VKD3D_DEBUG"] == nil)
        #expect(dxmtDebug.variables["FEX_SILENTLOG"] == nil)

        let dxvkDebug = LaunchEnvironment(
            bottle: bottle, runtime: runtime, backend: DXVKBackend(), profile: nil, paths: home.paths,
            options: .init(debug: true)
        )
        #expect(dxvkDebug.variables["DXVK_LOG_LEVEL"] == nil)
        #expect(dxvkDebug.variables["MVK_CONFIG_LOG_LEVEL"] == nil)
        #expect(dxvkDebug.variables["VKD3D_DEBUG"] == nil)
        #expect(dxvkDebug.variables["FEX_SILENTLOG"] == nil)
    }

    @Test func bestSourceMatchesMacOSVersion() {
        let catalog = RuntimeCatalog.bundled()
        let mac26 = OperatingSystemVersion(majorVersion: 26, minorVersion: 6, patchVersion: 2)
        let mac27 = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 1)
        #expect(catalog.bestSource(for: mac26)?.version == "0.3.0")
        #expect(catalog.bestSource(for: mac27)?.version == "0.4.0")
    }
}
