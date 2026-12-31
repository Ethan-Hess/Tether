import SwiftUI
import TetherKit

/// Shown above the bottle list until a Wine runtime is installed.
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

/// One-click runtime install with live progress and a confirmation naming the download.
/// Used by the sidebar banner and the bottle page.
struct InstallRuntimeButton: View {
    @Environment(AppModel.self) private var model
    @State private var confirming = false

    var body: some View {
        Group {
            if model.isInstallingRuntime {
                RuntimeProgressLabel(progress: model.runtimeInstallProgress)
            } else {
                Button("Download & Install Runtime…") { confirming = true }
                    .disabled(model.runtimeSource == nil)
            }
        }
        .confirmationDialog("Install runtime \(model.runtimeSource?.version ?? "")?", isPresented: $confirming) {
            Button("Download and Install") { model.installRuntime() }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let s = model.runtimeSource {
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

    var body: some View {
        switch progress {
        case .downloading(let received, let total) where total > 0:
            let fraction = min(max(Double(received) / Double(total), 0), 1)
            let got = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
            let all = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: fraction)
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
            }
        }
    }
}
