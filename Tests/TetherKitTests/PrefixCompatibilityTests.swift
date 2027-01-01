import Foundation
import Testing
@testable import TetherKit

@Suite struct PrefixCompatibilityTests {
    let home = TempHome()

    private let mach9Inf = """
    [CurrentVersionWow64.ntamd64]
    HKLM,Software\\Microsoft\\Wow64\\x86,,2,"wow64cpu.dll"

    [CurrentVersionWow64.ntarm64]
    HKLM,%CurrentVersion%,"ProgramFilesDir (Arm)",,"C:\\Program Files (Arm)"
    HKLM,Software\\Microsoft\\Wow64\\amd64,,2,"xtajit64.dll"
    HKLM,Software\\Microsoft\\Wow64\\arm,,2,"wowarmhw.dll"
    HKLM,Software\\Microsoft\\Wow64\\x86,,2,"xtajit.dll"

    [CurrentVersionWow64.ntx86]
    HKLM,%CurrentVersion%,"ProgramFilesDir (x86)",,"%16422%"
    """

    private let metalSharpInf = """
    [CurrentVersionWow64.ntamd64]
    HKLM,Software\\Microsoft\\Wow64\\x86,,2,"wow64cpu.dll"

    [CurrentVersionWow64.ntarm64]
    HKLM,%CurrentVersion%,"ProgramFilesDir (Arm)",,"C:\\Program Files (Arm)"
    HKLM,Software\\Microsoft\\Wow64\\amd64,,2,"libarm64ecfex.dll"
    HKLM,Software\\Microsoft\\Wow64\\arm,,2,"wowarmhw.dll"
    HKLM,Software\\Microsoft\\Wow64\\x86,,2,"libwow64fex.dll"

    [CurrentVersionWow64.ntx86]
    HKLM,%CurrentVersion%,"ProgramFilesDir (x86)",,"%16422%"
    """

    private let sampleSystemReg = """
    WINE REGISTRY Version 2
    ;; All keys relative to \\\\Machine

    [Software\\\\Microsoft\\\\Wow64\\\\amd64] 1794151756
    #time=1dd6f95ea930264
    @="xtajit64.dll"

    [Software\\\\Microsoft\\\\Wow64\\\\x86] 1794151756
    #time=1dd6f95ea930480
    @="xtajit.dll"

    [System\\\\CurrentControlSet\\\\Control\\\\Session Manager\\\\KnownDLLs] 1794151756
    "xtajit"="xtajit.dll"
    "xtajit64"="xtajit64.dll"
    """

    private func makeRuntime(version: String, wineInf: String?, dlls: [String], wrappedInApp: Bool = false) throws -> WineRuntime {
        let fm = FileManager.default
        let root = home.paths.runtimes.appendingPathComponent(version, isDirectory: true)
        let contentRoot = wrappedInApp
            ? root.appendingPathComponent("Test.app/Contents", isDirectory: true)
            : root
        if wrappedInApp {
            try fm.createDirectory(at: contentRoot, withIntermediateDirectories: true)
            try "<plist/>".write(to: contentRoot.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)
        }
        if let wineInf {
            let infDir = contentRoot.appendingPathComponent("share/wine", isDirectory: true)
            try fm.createDirectory(at: infDir, withIntermediateDirectories: true)
            try wineInf.write(to: infDir.appendingPathComponent("wine.inf"), atomically: true, encoding: .utf8)
        }
        let winDir = contentRoot.appendingPathComponent("lib/wine/aarch64-windows", isDirectory: true)
        try fm.createDirectory(at: winDir, withIntermediateDirectories: true)
        for dll in dlls {
            try Data().write(to: winDir.appendingPathComponent(dll))
        }
        let manifest = RuntimeManifest(version: version, wineVersion: "12.0", features: ["msync"], components: [])
        return WineRuntime(root: root, manifest: manifest)
    }

    private func makeBottle(systemReg: String?) throws -> Bottle {
        let store = BottleStore(paths: home.paths)
        let bottle = try store.create(name: "test-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: bottle.prefixURL, withIntermediateDirectories: true)
        if let systemReg {
            try systemReg.write(to: bottle.prefixURL.appendingPathComponent("system.reg"), atomically: true, encoding: .utf8)
        }
        return bottle
    }

    @Test func parsesWineInfForBothRuntimes() {
        #expect(PrefixCompatibility.expectedEmulators(inWineInf: mach9Inf) == Wow64Emulators(amd64: "xtajit64.dll", x86: "xtajit.dll"))
        #expect(PrefixCompatibility.expectedEmulators(inWineInf: metalSharpInf) == Wow64Emulators(amd64: "libarm64ecfex.dll", x86: "libwow64fex.dll"))
    }

    @Test func readsAndRewritesSystemRegInBothDirections() {
        let initial = PrefixCompatibility.currentEmulators(inSystemReg: sampleSystemReg)
        #expect(initial == Wow64Emulators(amd64: "xtajit64.dll", x86: "xtajit.dll"))

        // Matching is a strict no-op.
        #expect(PrefixCompatibility.updatedSystemReg(sampleSystemReg, expected: initial) == nil)

        // Mach9 -> MetalSharp-Wine
        let fex = Wow64Emulators(amd64: "libarm64ecfex.dll", x86: "libwow64fex.dll")
        let upgraded = PrefixCompatibility.updatedSystemReg(sampleSystemReg, expected: fex)
        #expect(upgraded != nil)
        #expect(PrefixCompatibility.currentEmulators(inSystemReg: upgraded!) == fex)
        // KnownDLLs entries outside Wow64 sections remain untouched.
        #expect(upgraded!.contains(#""xtajit"="xtajit.dll""#))
        #expect(upgraded!.contains(#""xtajit64"="xtajit64.dll""#))

        // MetalSharp-Wine -> Mach9
        let downgraded = PrefixCompatibility.updatedSystemReg(upgraded!, expected: initial)
        #expect(downgraded == sampleSystemReg)
    }

    @Test func syncsBottleAcrossWrappedAndUnwrappedRuntimes() throws {
        let bottle = try makeBottle(systemReg: sampleSystemReg)
        let metalSharp = try makeRuntime(
            version: "0.4.0",
            wineInf: metalSharpInf,
            dlls: ["libarm64ecfex.dll", "libwow64fex.dll"],
            wrappedInApp: true
        )
        let mach9 = try makeRuntime(
            version: "0.2.0",
            wineInf: mach9Inf,
            dlls: ["xtajit64.dll", "xtajit.dll"],
            wrappedInApp: false
        )

        let changedToFex = try PrefixCompatibility.syncWow64Emulators(for: bottle, runtime: metalSharp)
        #expect(changedToFex == ["amd64", "x86"])
        #expect(try PrefixCompatibility.syncWow64Emulators(for: bottle, runtime: metalSharp).isEmpty)

        let changedBack = try PrefixCompatibility.syncWow64Emulators(for: bottle, runtime: mach9)
        #expect(changedBack == ["amd64", "x86"])
        let finalReg = try String(contentsOf: bottle.prefixURL.appendingPathComponent("system.reg"), encoding: .utf8)
        #expect(PrefixCompatibility.currentEmulators(inSystemReg: finalReg) == Wow64Emulators(amd64: "xtajit64.dll", x86: "xtajit.dll"))
    }

    @Test func skipsRewriteWhenTargetDLLIsMissing() throws {
        let bottle = try makeBottle(systemReg: sampleSystemReg)
        let incomplete = try makeRuntime(version: "0.9.0", wineInf: metalSharpInf, dlls: ["libarm64ecfex.dll"])

        let changed = try PrefixCompatibility.syncWow64Emulators(for: bottle, runtime: incomplete)
        #expect(changed == ["amd64"])
        let reg = try String(contentsOf: bottle.prefixURL.appendingPathComponent("system.reg"), encoding: .utf8)
        #expect(PrefixCompatibility.currentEmulators(inSystemReg: reg) == Wow64Emulators(amd64: "libarm64ecfex.dll", x86: "xtajit.dll"))
    }

    @Test func skipsGracefullyWhenSystemRegOrWineInfMissing() throws {
        let noRegBottle = try makeBottle(systemReg: nil)
        let rt = try makeRuntime(version: "0.4.0", wineInf: metalSharpInf, dlls: ["libarm64ecfex.dll", "libwow64fex.dll"])
        #expect(try PrefixCompatibility.syncWow64Emulators(for: noRegBottle, runtime: rt).isEmpty)

        let bottle = try makeBottle(systemReg: sampleSystemReg)
        let noInfRuntime = try makeRuntime(version: "0.5.0", wineInf: nil, dlls: [])
        #expect(try PrefixCompatibility.syncWow64Emulators(for: bottle, runtime: noInfRuntime).isEmpty)
    }
}
