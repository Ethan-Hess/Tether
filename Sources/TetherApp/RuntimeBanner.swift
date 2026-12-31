import SwiftUI
import TetherKit

/// Shown above the bottle list until a Wine runtime is installed, or when a newer compatible
/// runtime (e.g. MetalSharp-Wine 0.3.0 on macOS 27+) is available in the catalog.
struct RuntimeBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.hasRuntime {
            VStack(alignment: .leading, spacing: 8) {
                Label("No Wine runtime installed", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                InstallRuntimeButton()
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            .padding([.horizontal, .top], 8)
        } else if let upgrade = model.newerCompatibleRuntime, model.dismissedUpgradeVersion != upgrade.version {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Runtime \(upgrade.version) available", systemImage: "arrow.down.circle.fill")
                        .font(.subheadline.bold())
                        .foregroundStyle(.blue)
                    Spacer()
                    Button {
                        model.dismissedUpgradeVersion = upgrade.version
                    } label: {
                        Image(systemName: "xmark").font(.caption)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss")
                }
                Text("Wine \(upgrade.wineVersion) · \(ByteCountFormatter.string(fromByteCount: upgrade.size, countStyle: .file)) download")
                    .font(.caption).foregroundStyle(.secondary)
                InstallRuntimeButton(source: upgrade, label: "Update to \(upgrade.version)…")
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            .padding([.horizontal, .top], 8)
        }
    }

    private var detail: String {
        let canRun = model.system.items.first { $0.name.hasPrefix("macOS ≥ 26.4") }?.ok ?? true
        if !canRun {
            return "This Mac is older than macOS 26.4, which the wrapped runtimes need. You can still set up bottles."
        }
        if let s = model.runtimeSource {
            let size = ByteCountFormatter.string(fromByteCount: s.size, countStyle: .file)
            return "Games need a runtime. Download \(s.version) (Wine \(s.wineVersion), \(size)) directly from upstream and verify its SHA-256."
        }
        return "Games need one. Tether downloads a pinned build and verifies it first."
    }
}

/// One-click runtime install with live progress, cancel, and a confirmation naming the download.
/// Used by the sidebar banner and the bottle page.
struct InstallRuntimeButton: View {
    @Environment(AppModel.self) private var model
    var source: RuntimeSource? = nil
    var label: String = "Download & Install Runtime…"
    @State private var confirming = false

    private var targetSource: RuntimeSource? { source ?? model.runtimeSource }
    private var isInstallingThis: Bool {
        guard model.isInstallingRuntime else { return false }
        guard let target = targetSource else { return true }
        return model.installingRuntimeVersion == target.version
    }

    var body: some View {
        Group {
            if isInstallingThis {
                RuntimeProgressLabel(progress: model.runtimeInstallProgress) {
                    model.cancelRuntimeInstall()
                }
            } else {
                Button(label) { confirming = true }
                    .disabled(targetSource == nil || model.isInstallingRuntime)
            }
        }
        .confirmationDialog("Install runtime \(targetSource?.version ?? "")?", isPresented: $confirming) {
            Button("Download and Install") { model.installRuntime(targetSource) }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let s = targetSource {
                Text(Self.confirmMessage(for: s))
            }
        }
    }

    static func confirmMessage(for s: RuntimeSource) -> String {
        let size = ByteCountFormatter.string(fromByteCount: s.size, countStyle: .file)
        var msg = "Downloads \(size) directly from \(s.url.host ?? "?") and verifies the pinned SHA-256 before unpacking."
        if s.features.contains(GraphicsBackends.bundledD3DMetalFeature) {
            msg += " Unpacks to ~3.6 GB. Includes Apple's Game Porting Toolkit 4.0 beta 4 (D3DMetal) for non-commercial use on Apple Silicon Macs."
        }
        return msg
    }
}

struct RuntimeProgressLabel: View {
    let progress: RuntimeInstallProgress?
    var onCancel: (() -> Void)? = nil

    var body: some View {
        switch progress {
        case .downloading(let received, let total) where total > 0:
            let fraction = min(max(Double(received) / Double(total), 0), 1)
            let got = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
            let all = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    ProgressView(value: fraction)
                    if let onCancel {
                        Button("Cancel", action: onCancel)
                            .buttonStyle(.borderless)
                            .font(.caption)
                    }
                }
                Text("Downloading… \(Int(fraction * 100))% (\(got) / \(all))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .verifying:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Verifying SHA-256…").font(.callout)
            }
        case .extracting:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Unpacking runtime…").font(.callout)
            }
        default:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Downloading…").font(.callout)
                if let onCancel {
                    Button("Cancel", action: onCancel)
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }
        }
    }
}
