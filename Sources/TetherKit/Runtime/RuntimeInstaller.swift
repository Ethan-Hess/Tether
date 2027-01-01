import CryptoKit
import Foundation

public enum RuntimeInstallError: Error, LocalizedError, Equatable {
    case alreadyInstalled(String)
    case unsupportedURL(String)
    case unsupportedOS(required: String, current: String)
    case hashMismatch(expected: String, actual: String)
    case unsafeArchiveEntry(String)
    case extractionFailed(String)
    case missingBinary(String)

    public var errorDescription: String? {
        switch self {
        case .alreadyInstalled(let v): return "Runtime \(v) is already installed."
        case .unsupportedURL(let u): return "Refusing to download from \(u): only https URLs are allowed."
        case .unsupportedOS(let required, let current): return "This runtime needs macOS \(required) or newer (this Mac has \(current))."
        case .hashMismatch(let expected, let actual): return "Download failed verification: expected SHA-256 \(expected) but got \(actual). Nothing was installed."
        case .unsafeArchiveEntry(let e): return "The archive contains an unsafe path (\(e)). Nothing was installed."
        case .extractionFailed(let m): return "Could not unpack the runtime: \(m)"
        case .missingBinary(let p): return "The unpacked runtime has no \(p)."
        }
    }
}

/// Progress reported while installing a runtime.
public enum RuntimeInstallProgress: Equatable, Sendable {
    case downloading(bytesReceived: Int64, totalBytes: Int64)
    case verifying
    case extracting
}

/// Downloads a runtime archive and returns the local file. The caller deletes the file.
public typealias RuntimeDownloader = @Sendable (URL) async throws -> URL
public typealias RuntimeProgressHandler = @Sendable (RuntimeInstallProgress) -> Void

/// Installs a pinned runtime into `Runtimes/<version>`: download, verify the pinned SHA-256,
/// unpack into a staging directory, write `runtime.json`, then move into place. Nothing is left
/// behind on failure, and an existing install is never overwritten.
public struct RuntimeInstaller: Sendable {
    public let paths: TetherPaths
    public let download: RuntimeDownloader
    public let downloadWithProgress: (@Sendable (URL, Int64, RuntimeProgressHandler?) async throws -> URL)?
    public let osVersion: OperatingSystemVersion

    public init(
        paths: TetherPaths = .default,
        osVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
        download: @escaping RuntimeDownloader = RuntimeInstaller.urlSessionDownload
    ) {
        self.paths = paths
        self.osVersion = osVersion
        self.download = download
        self.downloadWithProgress = nil
    }

    /// Initializer that uses a streaming `URLSession` download delegate with byte progress.
    public static func withLiveProgress(
        paths: TetherPaths = .default,
        osVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> RuntimeInstaller {
        RuntimeInstaller(paths: paths, osVersion: osVersion, customProgressDownload: { url, size, progress in
            try await Self.urlSessionDownloadWithProgress(url: url, expectedSize: size, onProgress: progress)
        })
    }

    init(
        paths: TetherPaths,
        osVersion: OperatingSystemVersion,
        customProgressDownload: @escaping @Sendable (URL, Int64, RuntimeProgressHandler?) async throws -> URL
    ) {
        self.paths = paths
        self.osVersion = osVersion
        self.download = { url in try await customProgressDownload(url, 0, nil) }
        self.downloadWithProgress = customProgressDownload
    }

    public static let urlSessionDownload: RuntimeDownloader = { url in
        try await urlSessionDownloadWithProgress(url: url, expectedSize: 0, onProgress: nil)
    }

    static func urlSessionDownloadWithProgress(
        url: URL,
        expectedSize: Int64,
        onProgress: RuntimeProgressHandler?
    ) async throws -> URL {
        let holder = DownloadTaskHolder()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let delegate = DownloadProgressDelegate(expectedSize: expectedSize, onProgress: onProgress, continuation: continuation)
                let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
                let task = session.downloadTask(with: url)
                holder.set(task)
                delegate.attach(session: session)
                if Task.isCancelled {
                    task.cancel()
                } else {
                    task.resume()
                }
            }
        } onCancel: {
            holder.cancel()
        }
    }

    @discardableResult
    public func install(_ source: RuntimeSource, onProgress: RuntimeProgressHandler? = nil) async throws -> WineRuntime {
        let fm = FileManager.default
        let destination = paths.runtimes.appendingPathComponent(source.version, isDirectory: true)
        if fm.fileExists(atPath: destination.path) { throw RuntimeInstallError.alreadyInstalled(source.version) }
        guard source.url.scheme == "https" else { throw RuntimeInstallError.unsupportedURL(source.url.absoluteString) }
        if let minimum = source.minimumMacOS, !Self.os(osVersion, isAtLeast: minimum) {
            throw RuntimeInstallError.unsupportedOS(
                required: minimum,
                current: "\(osVersion.majorVersion).\(osVersion.minorVersion)"
            )
        }

        try fm.createDirectory(at: paths.runtimes, withIntermediateDirectories: true)
        onProgress?(.downloading(bytesReceived: 0, totalBytes: source.size))
        let archive: URL
        if let downloadWithProgress {
            archive = try await downloadWithProgress(source.url, source.size, onProgress)
        } else {
            archive = try await download(source.url)
        }
        defer { try? fm.removeItem(at: archive) }

        onProgress?(.verifying)
        let actual = try Self.sha256Hex(of: archive)
        guard actual == source.sha256.lowercased() else {
            throw RuntimeInstallError.hashMismatch(expected: source.sha256.lowercased(), actual: actual)
        }

        onProgress?(.extracting)
        let staging = paths.runtimes.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        let isZip = source.url.pathExtension.lowercased() == "zip"
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            try Self.validateEntries(of: archive, isZip: isZip)
            if isZip {
                try Self.extractZip(archive, into: staging, stripComponents: source.stripComponents)
            } else {
                try Self.extract(archive, into: staging, stripComponents: source.stripComponents)
            }
            let unpacked = WineRuntime(root: staging, manifest: source.manifest)
            let wine = unpacked.wineBinary.path
            guard fm.isExecutableFile(atPath: wine) else { throw RuntimeInstallError.missingBinary("bin/wine") }
            let manifest = try JSONEncoder.pretty.encode(source.manifest)
            try manifest.write(to: staging.appendingPathComponent("runtime.json"))
            try fm.moveItem(at: staging, to: destination)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
        TetherLog.runtime.info("Installed runtime \(source.version, privacy: .public)")
        return WineRuntime(root: destination, manifest: source.manifest)
    }

    // MARK: - helpers

    public static func os(_ v: OperatingSystemVersion, isAtLeast minimum: String) -> Bool {
        let parts = minimum.split(separator: ".").compactMap { Int($0) }
        let required = OperatingSystemVersion(
            majorVersion: parts.first ?? 0,
            minorVersion: parts.count > 1 ? parts[1] : 0,
            patchVersion: parts.count > 2 ? parts[2] : 0
        )
        return (v.majorVersion, v.minorVersion, v.patchVersion) >= (required.majorVersion, required.minorVersion, required.patchVersion)
    }

    static func sha256Hex(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Rejects absolute paths and `..` components before anything is written.
    static func validateEntries(of archive: URL, isZip: Bool = false) throws {
        let listing = isZip
            ? try runTool("/usr/bin/unzip", ["-Z1", archive.path])
            : try runTool("/usr/bin/tar", ["-tf", archive.path])
        for entry in listing.split(separator: "\n").map(String.init) {
            let components = entry.split(separator: "/", omittingEmptySubsequences: false)
            if entry.hasPrefix("/") || components.contains("..") {
                throw RuntimeInstallError.unsafeArchiveEntry(entry)
            }
        }
    }

    static func extract(_ archive: URL, into directory: URL, stripComponents: Int) throws {
        _ = try runTool("/usr/bin/tar", ["-xf", archive.path, "-C", directory.path, "--strip-components", String(stripComponents), "--no-same-owner"])
    }

    /// Unpacks a `.zip` with `ditto -x -k` (preserving symlinks, exec bits, provision profiles,
    /// and upstream/Apple code signatures) and moves the directory at `stripComponents` depth into `directory`.
    static func extractZip(_ archive: URL, into directory: URL, stripComponents: Int) throws {
        let fm = FileManager.default
        let tempRoot = directory.deletingLastPathComponent().appendingPathComponent(".unzip-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        _ = try runTool("/usr/bin/ditto", ["-x", "-k", archive.path, tempRoot.path])

        var current = tempRoot
        for _ in 0..<stripComponents {
            let children = try fm.contentsOfDirectory(at: current, includingPropertiesForKeys: [.isDirectoryKey])
                .filter { url in
                    let name = url.lastPathComponent
                    guard name != "__MACOSX", !name.hasPrefix("._") else { return false }
                    return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                }
            guard children.count == 1, let next = children.first else {
                let names = children.map(\.lastPathComponent).joined(separator: ", ")
                throw RuntimeInstallError.extractionFailed("expected 1 directory while stripping zip root, found: [\(names)]")
            }
            current = next
        }

        // Replace empty staging dir atomically so symlinks, xattrs, and signatures are untouched.
        let items = try fm.contentsOfDirectory(at: current, includingPropertiesForKeys: nil)
            .filter { url in
                let name = url.lastPathComponent
                return name != "__MACOSX" && !name.hasPrefix("._")
            }
        for item in items {
            let target = directory.appendingPathComponent(item.lastPathComponent)
            try fm.moveItem(at: item, to: target)
        }
    }

    @discardableResult
    private static func runTool(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.environment = ["PATH": "/usr/bin:/bin"]
        try process.run()
        // Drain both pipes before waiting so a large listing can't block the child.
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw RuntimeInstallError.extractionFailed(message.isEmpty ? "\(URL(fileURLWithPath: executable).lastPathComponent) exited with \(process.terminationStatus)" : message)
        }
        return String(decoding: outData, as: UTF8.self)
    }
}

private final class DownloadTaskHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDownloadTask?
    private var cancelled = false

    func set(_ task: URLSessionDownloadTask) {
        let shouldCancel = lock.withLock {
            self.task = task
            return cancelled
        }
        if shouldCancel { task.cancel() }
    }

    func cancel() {
        let toCancel = lock.withLock { () -> URLSessionDownloadTask? in
            cancelled = true
            return task
        }
        toCancel?.cancel()
    }
}

private final class DownloadProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let expectedSize: Int64
    private let onProgress: RuntimeProgressHandler?
    private var continuation: CheckedContinuation<URL, Error>?
    private var downloadedFile: URL?
    private var session: URLSession?
    private var lastReportedPercent: Int = -1

    init(expectedSize: Int64, onProgress: RuntimeProgressHandler?, continuation: CheckedContinuation<URL, Error>) {
        self.expectedSize = expectedSize
        self.onProgress = onProgress
        self.continuation = continuation
    }

    func attach(session: URLSession) {
        lock.withLock { self.session = session }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let onProgress else { return }
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedSize
        let percent = total > 0 ? Int((Double(totalBytesWritten) / Double(total)) * 100) : -1
        let shouldReport = lock.withLock {
            if percent != lastReportedPercent || percent == -1 {
                lastReportedPercent = percent
                return true
            }
            return false
        }
        if shouldReport {
            onProgress(.downloading(bytesReceived: totalBytesWritten, totalBytes: total))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let fm = FileManager.default
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finish(.failure(URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) from \(downloadTask.originalRequest?.url?.host ?? "server")"])))
            return
        }
        // Move to a temp location we own before this delegate method returns (URLSession deletes `location` afterwards).
        let dest = fm.temporaryDirectory.appendingPathComponent("tether-runtime-\(UUID().uuidString)")
        do {
            try fm.moveItem(at: location, to: dest)
            lock.withLock { downloadedFile = dest }
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            if let file = lock.withLock({ downloadedFile }) {
                try? FileManager.default.removeItem(at: file)
            }
            finish(.failure(error))
            return
        }
        guard let file = lock.withLock({ downloadedFile }) else {
            finish(.failure(URLError(.cannotCreateFile)))
            return
        }
        finish(.success(file))
    }

    private func finish(_ result: Result<URL, Error>) {
        let (cont, sess) = lock.withLock { () -> (CheckedContinuation<URL, Error>?, URLSession?) in
            let c = continuation
            let s = session
            continuation = nil
            session = nil
            return (c, s)
        }
        sess?.finishTasksAndInvalidate()
        cont?.resume(with: result)
    }
}

private extension JSONEncoder {
    static var pretty: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}
