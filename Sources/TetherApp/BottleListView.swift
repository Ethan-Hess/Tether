import SwiftUI
import TetherKit

struct BottleListView: View {
    @Environment(AppModel.self) private var model
    @State private var showingCreate = false
    @State private var bottleToDelete: Bottle?

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            VStack(spacing: 0) {
                RuntimeBanner()
                List(selection: $model.selection) {
                    ForEach(model.bottles) { bottle in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(bottle.name, systemImage: "shippingbox")
                                Text(subtitle(for: bottle))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 22)
                            }
                            Spacer()
                            if model.isRunning(bottle) {
                                Circle().fill(.green).frame(width: 8, height: 8).help("Running")
                            }
                        }
                        .tag(bottle.id)
                        .contextMenu {
                            if model.isRunning(bottle) {
                                Button("Stop") { model.stop(bottle) }
                            }
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([bottle.root]) }
                            Divider()
                            Button("Delete…", role: .destructive) { bottleToDelete = bottle }
                                .disabled(model.isRunning(bottle) || model.isBusy(bottle))
                        }
                    }
                    if !model.problems.isEmpty {
                        Section("Can't open") {
                            ForEach(model.problems) { problem in
                                Label(problem.name, systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .help(problem.message)
                                    .selectionDisabled()
                            }
                        }
                    }
                }
                .overlay {
                    if model.bottles.isEmpty && model.problems.isEmpty {
                        ContentUnavailableView("No Bottles", systemImage: "shippingbox", description: Text("Create a bottle for each game or launcher."))
                    }
                }
            }
            .navigationTitle("Bottles")
            .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 380)
        } detail: {
            if let bottle = model.bottle(model.selection) {
                BottleDetailView(bottle: bottle)
                    .id(bottle.id)
            } else {
                ContentUnavailableView("Select a Bottle", systemImage: "sidebar.left")
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showingCreate = true } label: { Label("New Bottle", systemImage: "plus") }
                    .help("Create a new bottle")
            }
        }
        .sheet(isPresented: $showingCreate) { CreateBottleSheet() }
        .confirmationDialog(
            "Delete '\(bottleToDelete?.name ?? "")'?",
            isPresented: Binding(get: { bottleToDelete != nil }, set: { if !$0 { bottleToDelete = nil } })
        ) {
            Button("Delete Bottle and Everything in It", role: .destructive) {
                if let b = bottleToDelete { model.delete(b) }
                bottleToDelete = nil
            }
            Button("Cancel", role: .cancel) { bottleToDelete = nil }
        } message: {
            Text("This permanently deletes the Wine prefix, installed games and saves inside this bottle. It can't be undone.")
        }
        .alert(
            model.alert?.title ?? "",
            isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })
        ) {
            Button("OK") { model.alert = nil }
        } message: {
            Text(model.alert?.message ?? "")
        }
    }

    private func subtitle(for bottle: Bottle) -> String {
        let backend = bottle.config.backend?.rawValue ?? "auto"
        let runtime = bottle.config.runtimeVersion ?? "latest"
        return "\(backend) · \(runtime)"
    }
}

struct CreateBottleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var profileID: String?
    @State private var backend: GraphicsBackendID?
    @State private var windows: WindowsVersion = .win10
    @State private var loadedDefaults = false

    private var problem: String? { NameCheck.problem(name, store: model.store) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Bottle").font(.title2.bold())
            Form {
                TextField("Name", text: $name)
                Picker("Profile", selection: $profileID) {
                    Text("None").tag(String?.none)
                    ForEach(model.profiles.profiles) { p in Text(p.name).tag(Optional(p.id)) }
                }
                Picker("Graphics backend", selection: $backend) {
                    Text("Automatic").tag(GraphicsBackendID?.none)
                    ForEach(model.availableBackends(for: model.runtimes.last), id: \.id) { b in
                        Text(b.displayName).tag(Optional(b.id))
                    }
                }
                Picker("Windows version", selection: $windows) {
                    ForEach(WindowsVersion.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            .formStyle(.grouped)
            if !name.isEmpty, let problem {
                Text(problem).font(.callout).foregroundStyle(.red)
            }
            Text("One game or launcher per bottle keeps the prefix clean. The Wine prefix is created the first time you run something.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") {
                    var config = model.settings.newBottleConfig(profileID: profileID)
                    config.backend = backend
                    config.windowsVersion = windows
                    model.create(name: name, config: config)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.isEmpty || problem != nil)
            }
        }
        .padding()
        .frame(width: 420)
        .onAppear {
            guard !loadedDefaults else { return }
            loadedDefaults = true
            backend = model.settings.defaultBackend
            windows = model.settings.defaultWindowsVersion
        }
    }
}

/// A one-field sheet for rename and duplicate.
struct NamePromptSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let title: String
    let confirmLabel: String
    @State var name: String
    let onConfirm: (String) -> Void

    private var problem: String? { NameCheck.problem(name, store: model.store) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold())
            TextField("Name", text: $name).onSubmit(confirm)
            if let problem, !name.isEmpty { Text(problem).font(.callout).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(confirmLabel, action: confirm).keyboardShortcut(.defaultAction).disabled(name.isEmpty || problem != nil)
            }
        }
        .padding()
        .frame(width: 360)
    }

    private func confirm() {
        guard !name.isEmpty, problem == nil else { return }
        onConfirm(name)
        dismiss()
    }
}

enum NameCheck {
    /// Why `name` can't be used for a new bottle, or nil if it can.
    static func problem(_ name: String, store: BottleStore) -> String? {
        do { try BottleStore.validate(name: name) } catch { return error.localizedDescription }
        return store.exists(name: name) ? "A bottle named '\(name)' already exists." : nil
    }
}
