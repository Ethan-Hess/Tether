import Foundation
import os

public enum TetherLog {
    static let subsystem = "dev.tether"
    public static let launch = Logger(subsystem: subsystem, category: "launch")
    public static let profiles = Logger(subsystem: subsystem, category: "profiles")
    public static let runtime = Logger(subsystem: subsystem, category: "runtime")
}

/// macOS's download-origin marker. Files carrying it are assessed by Gatekeeper when first run.
public enum Quarantine {
    public static let attribute = "com.apple.quarantine"

    public static func isQuarantined(_ url: URL) -> Bool {
        getxattr(url.path, attribute, nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    /// True when the runtime's loader app or its executable is quarantined.
    public static func isQuarantined(_ runtime: WineRuntime) -> Bool {
        [runtime.loaderApp, runtime.loaderApp.appendingPathComponent("Contents/MacOS/wine")].contains(where: isQuarantined)
    }
}

/// Host checks surfaced by `tether doctor` and the app's first-run screen.
public struct SystemCheck: Sendable {
    public struct Item: Sendable {
        public let name: String
        public let ok: Bool
        public let detail: String
    }

    public let items: [Item]

    public init(items: [Item]) {
        self.items = items
    }

    public static func run(paths: TetherPaths = .default, embeddedRoot: URL? = RuntimeStore.defaultEmbeddedRoot) -> SystemCheck {
        let fm = FileManager.default
        var items: [Item] = []

        #if arch(arm64)
        items.append(Item(name: "Apple Silicon", ok: true, detail: "arm64"))
        #else
        items.append(Item(name: "Apple Silicon", ok: false, detail: "Intel Macs are not a target platform"))
        #endif

        let v = ProcessInfo.processInfo.operatingSystemVersion
        items.append(Item(name: "macOS ≥ 14", ok: v.majorVersion >= 14, detail: "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"))

        // The arm64 + FEX runtime needs the cross-architecture entitlement path (ADR 0005).
        // MetalSharp-Wine 0.4.0 requires macOS 27+; Mach9 0.3.0 (v0.4.0) rollback requires macOS 26.4+.
        let canRunGames = RuntimeInstaller.os(v, isAtLeast: "26.4")
        let canRunLatest = RuntimeInstaller.os(v, isAtLeast: "27.0")
        items.append(Item(
            name: "macOS ≥ 26.4 (to run games)",
            ok: canRunGames,
            detail: canRunLatest
                ? "ok (macOS 27+ supported)"
                : (canRunGames
                    ? "ok for Mach9 0.3.0; MetalSharp-Wine 0.4.0 needs macOS 27+"
                    : "the app works, but the Wine runtime needs macOS 26.4 or newer")
        ))

        let runtimes = RuntimeStore(paths: paths, embeddedRoot: embeddedRoot).list()
        items.append(Item(
            name: "Wine runtime",
            ok: !runtimes.isEmpty,
            detail: runtimes.isEmpty ? "none installed (run: tether runtime install)" : runtimes.map(\.version).joined(separator: ", ")
        ))

        // A quarantined runtime is blocked by Gatekeeper when its loader is signed but not
        // notarized (arm64-11.19-1). A runtime with the `notarized-loader` feature (11.20-5 and
        // MetalSharp-Wine 18.0.1+) runs even when quarantined, so it is not flagged.
        let quarantined = runtimes.filter { !$0.isEmbedded && Quarantine.isQuarantined($0) && !$0.supports(feature: "notarized-loader") }
        if !runtimes.isEmpty {
            items.append(Item(
                name: "Runtime not quarantined",
                ok: quarantined.isEmpty,
                detail: quarantined.isEmpty
                    ? "ok"
                    : "macOS will block \(quarantined.map(\.version).joined(separator: ", ")); remove it and reinstall with `tether runtime install`"
            ))
        }

        let bundledD3DMetal = runtimes.last(where: {
            $0.supports(feature: GraphicsBackends.bundledD3DMetalFeature)
                && fm.fileExists(atPath: $0.bundledD3DMetalDirectory.path)
        })
        let gptk = fm.fileExists(atPath: paths.userComponents.appendingPathComponent("d3dmetal").path)
        let d3dDetail = bundledD3DMetal.map { "bundled in runtime \($0.version) (non-commercial)" }
            ?? (gptk ? "imported" : "not imported (optional; needed for D3D12)")
        items.append(Item(name: "D3DMetal (optional)", ok: true, detail: d3dDetail))

        return SystemCheck(items: items)
    }
}

/// A Markdown report a user can paste into a bug report.
///
/// Deliberately leaves out anything personal or secret: environment variable *values* and launch
/// argument contents are not included (only their names or counts), nothing is read from Steam,
/// and the home directory is replaced with `~` everywhere.
public enum DiagnosticsReport {
    public static func make(
        bottle: Bottle,
        runtime: WineRuntime?,
        system: SystemCheck,
        sessions: [LaunchLog.Session],
        appVersion: String? = nil,
        home: String = NSHomeDirectory(),
        tailLines: Int = 200
    ) -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        var out: [String] = ["# Tether diagnostics", ""]
        if let appVersion { out.append("- Tether: \(appVersion)") }
        out.append("- macOS: \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)")
        #if arch(arm64)
        out.append("- Architecture: arm64")
        #else
        out.append("- Architecture: x86_64")
        #endif
        if let runtime {
            out.append("- Runtime: \(runtime.version)\(runtime.isEmbedded ? " (built in)" : "") (Wine \(runtime.manifest.wineVersion), features: \(runtime.manifest.features.joined(separator: ", ")))")
        } else {
            out.append("- Runtime: none installed")
        }

        let c = bottle.config
        out += ["", "## Bottle `\(bottle.name)`", ""]
        out.append("- Backend: \(c.backend?.rawValue ?? "auto")")
        out.append("- Profile: \(c.profileID ?? "none")")
        out.append("- Windows version: \(c.windowsVersion.rawValue)")
        out.append("- Sync: \(c.sync?.rawValue ?? "default")")
        out.append("- Performance HUD: \(c.showPerformanceHUD)")
        out.append("- Launch arguments: \(c.launchArguments.count) (contents not included)")
        out.append("- Environment variables set: \(c.environment.keys.sorted().joined(separator: ", ").nilIfEmpty ?? "none") (values not included)")

        out += ["", "## System checks", ""]
        for item in system.items {
            out.append("- \(item.ok ? "OK" : "FAIL") \(item.name): \(item.detail)")
        }

        out += ["", "## Latest launch log", ""]
        if let last = sessions.last {
            let lines = last.text.split(separator: "\n", omittingEmptySubsequences: false).suffix(tailLines)
            out.append("`\(last.executable)` at \(last.start.map { ISO8601DateFormatter().string(from: $0) } ?? "unknown time")")
            out += ["", "```", lines.joined(separator: "\n"), "```"]
        } else {
            out.append("No log. Turn on \"Log Wine output\" and run again.")
        }

        var report = out.joined(separator: "\n") + "\n"
        if home.count > 1 { report = report.replacingOccurrences(of: home, with: "~") }
        return report
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
