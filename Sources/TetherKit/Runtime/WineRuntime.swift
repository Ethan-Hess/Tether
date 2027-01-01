import Foundation

/// Describes a runtime build, stored as `runtime.json` at the runtime root.
/// Written by `runtime/scripts/package-runtime.sh`.
public struct RuntimeManifest: Codable, Hashable, Sendable {
    public struct Component: Codable, Hashable, Sendable {
        public var name: String       // "wine", "dxmt", "dxvk", "moltenvk", ...
        public var version: String
        public var source: String?    // upstream URL or git revision
    }

    public var version: String        // Tether runtime version, e.g. "0.4.0"
    public var wineVersion: String    // e.g. "12.0-rc1"
    public var features: [String]     // e.g. ["msync", "fex", "graphics-env"]
    public var components: [Component]
    /// Upstream Apple Developer TeamIdentifier expected on `wine.app`, when known.
    public var upstreamTeamIdentifier: String?

    public init(
        version: String,
        wineVersion: String,
        features: [String],
        components: [Component],
        upstreamTeamIdentifier: String? = nil
    ) {
        self.version = version
        self.wineVersion = wineVersion
        self.features = features
        self.components = components
        self.upstreamTeamIdentifier = upstreamTeamIdentifier
    }
}

/// An installed Wine runtime: Wine itself plus its graphics translation layers.
///
/// Expected layout (native arm64 Wine with FEX, see ADR 0005 & ADR 0007):
/// ```
/// Runtimes/<version>/
///   runtime.json
///   bin/wine, bin/wineserver         (in MetalSharp-Wine, `bin` is a symlink to `MacOS`)
///   lib/wine/{aarch64-unix,aarch64-windows,x86_64-windows,i386-windows}/
///   lib/wine/aarch64-unix/wine.app   signed loader carrying the cross-architecture entitlement
///   backends/<backend-id>/...        only for runtimes where Tether bundles backends itself
/// ```
/// MetalSharp-Wine (`0.4.0`) also carries its own built-in graphics lanes under `lib/{mullion,dxvk,vkd3d-proton}/`,
/// Apple's unmodified `D3DMetal.framework` under `share/metalsharp/runtime/d3dmetal-gptk4-beta4/`, and
/// `lib/libmetalirconverter.dylib`.
/// Mach9 (`0.3.0` rollback) ships DXMT and wined3d under `lib/wine/` and picks them via `WINE_COMPATDB_FILE`.
public struct WineRuntime: Hashable, Sendable {
    public let root: URL
    public let manifest: RuntimeManifest
    /// True for a runtime shipped inside Tether.app (read-only, sealed by the app's signature).
    public let isEmbedded: Bool

    public init(root: URL, manifest: RuntimeManifest, isEmbedded: Bool = false) {
        self.root = root
        self.manifest = manifest
        self.isEmbedded = isEmbedded
    }

    public var version: String { manifest.version }

    /// A top-level signed `.app` bundle kept intact under `root` (e.g. `MetalSharp-Wine.app`).
    /// Keeping the bundle untouched preserves macOS code-signature validation for restricted
    /// entitlements (`com.apple.developer.cross-architecture-support`), while `runtime.json`
    /// lives outside the bundle at `root/runtime.json`.
    public var appBundle: URL? {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        return entries
            .filter { $0.pathExtension == "app" }
            .first {
                FileManager.default.fileExists(atPath: $0.appendingPathComponent("Contents/Info.plist").path)
            }
    }

    /// The directory holding `bin/` (or `MacOS/`), `lib/`, and `share/`.
    public var contentRoot: URL {
        appBundle?.appendingPathComponent("Contents", isDirectory: true) ?? root
    }

    /// The directory holding `wine` and `wineserver` (prefers `bin`, falls back to `MacOS`).
    public var binDirectory: URL {
        let bin = contentRoot.appendingPathComponent("bin", isDirectory: true)
        if FileManager.default.fileExists(atPath: bin.path) { return bin }
        return contentRoot.appendingPathComponent("MacOS", isDirectory: true)
    }

    public var wineBinary: URL { binDirectory.appendingPathComponent("wine") }
    public var wineserverBinary: URL { binDirectory.appendingPathComponent("wineserver") }
    public var libDirectory: URL { contentRoot.appendingPathComponent("lib", isDirectory: true) }
    /// The signed loader bundle that carries the cross-architecture entitlement. Never modify or re-sign it.
    public var loaderApp: URL {
        appBundle ?? contentRoot.appendingPathComponent("lib/wine/aarch64-unix/wine.app", isDirectory: true)
    }
    /// Apple's unmodified D3DMetal bundle shipped inside MetalSharp-Wine (GPTK 4.0 beta 4), if present.
    public var bundledD3DMetalDirectory: URL {
        contentRoot.appendingPathComponent("share/metalsharp/runtime/d3dmetal-gptk4-beta4/external/D3DMetal.framework", isDirectory: true)
    }
    /// Apple's unmodified Metal Shader Converter library shipped inside MetalSharp-Wine, if present.
    public var metalShaderConverterLibrary: URL {
        contentRoot.appendingPathComponent("lib/libmetalirconverter.dylib")
    }

    public func backendDirectory(for id: GraphicsBackendID) -> URL {
        root.appendingPathComponent("backends/\(id.rawValue)", isDirectory: true)
    }

    public func supports(feature: String) -> Bool { manifest.features.contains(feature) }
}

public enum RuntimeStoreError: Error, LocalizedError, Equatable {
    case noRuntimesInstalled
    case notFound(String)

    public var errorDescription: String? {
        switch self {
        case .noRuntimesInstalled: return "No Wine runtime installed. Run `tether runtime install`."
        case .notFound(let v): return "Runtime '\(v)' is not installed."
        }
    }
}

public struct RuntimeStore: Sendable {
    public let paths: TetherPaths
    /// Runtimes shipped inside the app, one folder per version. Nil outside an `.app`.
    public let embeddedRoot: URL?

    /// `Tether.app/Contents/Resources/EmbeddedRuntimes`, or nil when not running from an app.
    public static var defaultEmbeddedRoot: URL? {
        TetherResources.mainResources?.appendingPathComponent("EmbeddedRuntimes", isDirectory: true)
    }

    public init(paths: TetherPaths = .default, embeddedRoot: URL? = RuntimeStore.defaultEmbeddedRoot) {
        self.paths = paths
        self.embeddedRoot = embeddedRoot
    }

    /// Embedded and installed runtimes, oldest first. If a version is both embedded and installed,
    /// the embedded copy is used: it is sealed by the app's signature.
    public func list() -> [WineRuntime] {
        var byVersion: [String: WineRuntime] = [:]
        for runtime in Self.scan(paths.runtimes, embedded: false) { byVersion[runtime.version] = runtime }
        if let embeddedRoot {
            for runtime in Self.scan(embeddedRoot, embedded: true) { byVersion[runtime.version] = runtime }
        }
        return byVersion.values.sorted { $0.version.compare($1.version, options: .numeric) == .orderedAscending }
    }

    static func scan(_ directory: URL, embedded: Bool) -> [WineRuntime] {
        guard let entries = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return []
        }
        return entries.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("runtime.json")),
                  let manifest = try? JSONDecoder().decode(RuntimeManifest.self, from: data)
            else { return nil }
            return WineRuntime(root: dir, manifest: manifest, isEmbedded: embedded)
        }
    }

    /// Resolves the runtime for a bottle: its pinned version, or the newest available.
    public func resolve(version: String?) throws -> WineRuntime {
        let all = list()
        if let version {
            guard let match = all.first(where: { $0.version == version }) else {
                throw RuntimeStoreError.notFound(version)
            }
            return match
        }
        guard let latest = all.last else { throw RuntimeStoreError.noRuntimesInstalled }
        return latest
    }

    /// Removes an installed (non-embedded) runtime directory safely.
    public func remove(version: String) throws {
        guard !version.isEmpty, version != ".", version != "..",
              !version.contains("/"), !version.contains("\\")
        else {
            throw RuntimeStoreError.notFound(version)
        }
        let target = paths.runtimes.appendingPathComponent(version, isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: target.path) else {
            throw RuntimeStoreError.notFound(version)
        }
        try fm.removeItem(at: target)
    }
}
