import Foundation

/// Expected Wow64 CPU emulation DLLs for an arm64 Wine runtime.
public struct Wow64Emulators: Equatable, Sendable {
    public var amd64: String?
    public var x86: String?

    public init(amd64: String? = nil, x86: String? = nil) {
        self.amd64 = amd64
        self.x86 = x86
    }

    public var isEmpty: Bool { amd64 == nil && x86 == nil }
}

/// Keeps an initialized prefix's Wow64 CPU emulator registry keys aligned with the runtime
/// launching it.
///
/// Mach9 (`0.2.0`/`0.3.0`) writes `xtajit64.dll` / `xtajit.dll` into
/// `HKLM\Software\Microsoft\Wow64\{amd64,x86}`, while MetalSharp-Wine (`0.4.0`) expects
/// `libarm64ecfex.dll` / `libwow64fex.dll` and ships only a stub `xtajit64.dll`.
/// Because `wine.inf` uses no-clobber flag `2`, switching an existing prefix between the two
/// leaves the old emulator DLLs registered and fails with `err:xtajit:ExitToX64`.
public enum PrefixCompatibility {
    private static let amd64SectionHeader = "[Software\\\\Microsoft\\\\Wow64\\\\amd64]"
    private static let x86SectionHeader = "[Software\\\\Microsoft\\\\Wow64\\\\x86]"

    /// Parses `[CurrentVersionWow64.ntarm64]` in the runtime's `share/wine/wine.inf`
    /// for `amd64` and `x86` default DLL values.
    public static func expectedEmulators(for runtime: WineRuntime) -> Wow64Emulators? {
        let infURL = runtime.contentRoot.appendingPathComponent("share/wine/wine.inf")
        guard let text = try? String(contentsOf: infURL, encoding: .utf8) else { return nil }
        return expectedEmulators(inWineInf: text)
    }

    /// Parses `[CurrentVersionWow64.ntarm64]` from raw `wine.inf` content.
    public static func expectedEmulators(inWineInf text: String) -> Wow64Emulators? {
        var inSection = false
        var result = Wow64Emulators()

        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                if inSection { break }
                inSection = line.caseInsensitiveCompare("[CurrentVersionWow64.ntarm64]") == .orderedSame
                continue
            }
            guard inSection, !line.isEmpty, !line.hasPrefix(";") else { continue }

            let lower = line.lowercased()
            if lower.hasPrefix(#"hklm,software\microsoft\wow64\amd64,"#) {
                result.amd64 = lastQuotedValue(in: line)
            } else if lower.hasPrefix(#"hklm,software\microsoft\wow64\x86,"#) {
                result.x86 = lastQuotedValue(in: line)
            }
        }
        return result.isEmpty ? nil : result
    }

    /// Reads the current `@="..."` values under `[Software\\Microsoft\\Wow64\\amd64]`
    /// and `[Software\\Microsoft\\Wow64\\x86]` in `prefix/system.reg`.
    public static func currentEmulators(inSystemReg text: String) -> Wow64Emulators {
        enum Section { case none, amd64, x86 }
        var section: Section = .none
        var result = Wow64Emulators()

        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                if line.hasPrefix(amd64SectionHeader) {
                    section = .amd64
                } else if line.hasPrefix(x86SectionHeader) {
                    section = .x86
                } else {
                    section = .none
                }
                continue
            }
            guard section != .none, line.hasPrefix(#"@=""#), line.hasSuffix(#"""#) else { continue }
            let value = String(line.dropFirst(3).dropLast(1))
            switch section {
            case .amd64: result.amd64 = value
            case .x86: result.x86 = value
            case .none: break
            }
        }
        return result
    }

    /// Returns updated `system.reg` text if either emulator value differs from `expected`,
    /// or `nil` when no change is needed (exact no-op).
    public static func updatedSystemReg(_ text: String, expected: Wow64Emulators) -> String? {
        guard !expected.isEmpty else { return nil }
        enum Section { case none, amd64, x86 }

        var section: Section = .none
        var changed = false
        var outLines: [String] = []

        // Split preserving whether lines end with \n (or \r\n).
        let segments = splitPreservingLineEndings(text)
        outLines.reserveCapacity(segments.count)

        for (content, ending) in segments {
            let trimmed = content.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") {
                if trimmed.hasPrefix(amd64SectionHeader) {
                    section = .amd64
                } else if trimmed.hasPrefix(x86SectionHeader) {
                    section = .x86
                } else {
                    section = .none
                }
                outLines.append(content + ending)
                continue
            }

            if section != .none, trimmed.hasPrefix(#"@=""#), trimmed.hasSuffix(#"""#) {
                let current = String(trimmed.dropFirst(3).dropLast(1))
                let desired = section == .amd64 ? expected.amd64 : expected.x86
                if let desired, current != desired {
                    outLines.append(#"@="\#(desired)""# + ending)
                    changed = true
                    continue
                }
            }
            outLines.append(content + ending)
        }

        return changed ? outLines.joined() : nil
    }

    /// Updates `bottle.prefixURL/system.reg` atomically when the runtime's expected Wow64
    /// emulators differ from what is currently registered.
    ///
    /// - Returns: Keys that were updated (e.g. `["amd64", "x86"]`), or empty when unchanged.
    @discardableResult
    public static func syncWow64Emulators(for bottle: Bottle, runtime: WineRuntime) throws -> [String] {
        let fm = FileManager.default
        let systemRegURL = bottle.prefixURL.appendingPathComponent("system.reg")
        guard fm.fileExists(atPath: systemRegURL.path) else { return [] }
        guard var expected = expectedEmulators(for: runtime) else { return [] }

        // Never point the prefix at a DLL that isn't present in this runtime.
        let winDir = runtime.libDirectory.appendingPathComponent("wine/aarch64-windows", isDirectory: true)
        if let amd64 = expected.amd64, !fm.fileExists(atPath: winDir.appendingPathComponent(amd64).path) {
            expected.amd64 = nil
        }
        if let x86 = expected.x86, !fm.fileExists(atPath: winDir.appendingPathComponent(x86).path) {
            expected.x86 = nil
        }
        guard !expected.isEmpty else { return [] }

        let original = try String(contentsOf: systemRegURL, encoding: .utf8)
        let current = currentEmulators(inSystemReg: original)

        var updatedKeys: [String] = []
        if let amd64 = expected.amd64, current.amd64 != nil, current.amd64 != amd64 {
            updatedKeys.append("amd64")
        }
        if let x86 = expected.x86, current.x86 != nil, current.x86 != x86 {
            updatedKeys.append("x86")
        }
        guard !updatedKeys.isEmpty, let rewritten = updatedSystemReg(original, expected: expected) else {
            return []
        }

        try Data(rewritten.utf8).write(to: systemRegURL, options: .atomic)
        return updatedKeys
    }

    // MARK: - Helpers

    private static func lastQuotedValue(in line: String) -> String? {
        guard let end = line.lastIndex(of: "\"") else { return nil }
        guard let start = line[..<end].lastIndex(of: "\"") else { return nil }
        let value = line[line.index(after: start)..<end]
        return value.isEmpty ? nil : String(value)
    }

    private static func splitPreservingLineEndings(_ text: String) -> [(String, String)] {
        var result: [(String, String)] = []
        var lineStart = text.startIndex
        var idx = text.startIndex
        while idx < text.endIndex {
            let ch = text[idx]
            if ch == "\r\n" {
                result.append((String(text[lineStart..<idx]), "\r\n"))
                idx = text.index(after: idx)
                lineStart = idx
            } else if ch == "\n" || ch == "\r" {
                result.append((String(text[lineStart..<idx]), String(ch)))
                idx = text.index(after: idx)
                lineStart = idx
            } else {
                idx = text.index(after: idx)
            }
        }
        if lineStart < text.endIndex {
            result.append((String(text[lineStart..<text.endIndex]), ""))
        }
        return result
    }
}
