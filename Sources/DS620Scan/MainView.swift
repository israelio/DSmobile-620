import ScanCore
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var showSettings = false
    @State private var showFinish = false
    @State private var editing: UUID?
    @State private var search = ""

    var body: some View {
        @Bindable var m = model
        VStack(spacing: 0) {
            if let err = model.error { ErrorBanner(text: err, retry: model.lastError?.isRetryable == true) }
            if model.restorable > 0 { RestoreBar() }
            header
            Divider()
            BatchGrid(search: search, onOpen: { editing = $0 })
            Divider()
            footer
        }
        .sheet(isPresented: $showSettings) { SettingsPanel().environment(model) }
        .sheet(isPresented: $showFinish) { FinishSheet().environment(model) }
        .sheet(item: $editing.asIdentifiable) { EditorSheet(startID: $0.id).environment(model) }
        .onKeyPress(characters: .init(charactersIn: "z"), phases: .down) { p in
            guard p.modifiers == .command else { return .ignored }; model.batch.undo(); return .handled
        }
    }

    var header: some View {
        @Bindable var m = model
        return HStack(spacing: 10) {
            Picker("Profile", selection: Binding(get: { model.profileID }, set: { model.select(profile: $0) })) {
                ForEach(model.allProfiles) { Text($0.name).tag($0.id) }
            }.frame(width: 190)
            Button("Settings…") { showSettings = true }
            Spacer()
            TextField("Search text", text: $search).textFieldStyle(.roundedBorder).frame(width: 150)
        }.padding(10)
    }

    var footer: some View {
        HStack {
            Button { Task { await model.scan() } } label: {
                Label(model.status == .needsBack ? "Scan back side" : "Scan", systemImage: "scanner")
            }
            .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
            .disabled(model.status == .scanning)
            if model.status == .scanning { ProgressView().controlSize(.small) }
            if model.status == .needsBack {
                Text("Flip the card, then scan again").foregroundStyle(.secondary)
                Button("Cancel") { model.cancelIDCard() }
            }
            Spacer()
            Text("\(model.batch.pages.count) pages").foregroundStyle(.secondary)
            Button("Finish…") { showFinish = true }.disabled(model.batch.pages.isEmpty)
        }.padding(10)
    }
}

struct ErrorBanner: View {
    @Environment(AppModel.self) private var model
    let text: String; let retry: Bool
    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(text); Spacer()
            if retry { Button("Retry") { Task { await model.scan() } } }
            Button("Dismiss") { model.error = nil }
        }.padding(8).background(.red.opacity(0.18))
    }
}

struct RestoreBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack {
            Text("Restore \(model.restorable) unsaved pages?"); Spacer()
            Button("Restore") { model.restore() }
            Button("Discard") { model.discardRestorable() }
        }.padding(8).background(.yellow.opacity(0.2))
    }
}

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ForEach(model.allProfiles) { p in
            Button("Quick scan: \(p.name)") { model.select(profile: p.id); Task { await model.scan() } }
        }
        Divider()
        Text("Batch: \(model.batch.pages.count) pages")
        Button("Finish batch as PDF…") {
            Task { await model.finish(name: "Scan \(Date.now.formatted(date: .numeric, time: .shortened))".replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "."),
                                      folder: Exporter.defaultFolder, options: ExportOptions()) }
        }.disabled(model.batch.pages.isEmpty)
        Divider()
        Button("Quit") { NSApplication.shared.terminate(nil) }
    }
}

struct IDWrap: Identifiable { let id: UUID }
extension Binding where Value == UUID? {
    var asIdentifiable: Binding<IDWrap?> {
        Binding<IDWrap?>(get: { wrappedValue.map(IDWrap.init) }, set: { wrappedValue = $0?.id })
    }
}
