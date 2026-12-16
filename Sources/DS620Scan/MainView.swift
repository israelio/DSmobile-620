import ScanCore
import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var showSettings = false
    @State private var showFinish = false
    @State private var showOpen = false
    @State private var showSetup = false
    @State private var editing: UUID?
    @State private var search = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            if let err = model.error { ErrorBanner(text: err, retry: model.lastError?.isRetryable == true) }
            if !model.deviceOnline, let why = model.deviceDetail {
                Label(why, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 6)
                    .textSelection(.enabled)
            }
            if model.restorable > 0 { RestoreBar() }
            HStack(spacing: 0) {
                Stage()
                Rectangle().fill(Theme.line).frame(width: 1)
                BatchGrid(search: $search, onOpen: { editing = $0 })
                    .frame(width: 380)
                    .background(Color.black.opacity(0.18))
            }
            dock
        }
        .foregroundStyle(Theme.fg)
        .background(Backdrop())
        .preferredColorScheme(.dark)
        .task {
            model.startStatusPolling()
            if !Demo.active, model.canInstallDriver {
                // First run: if the scanner is still offline after the first polls, walk the user through the driver setup.
                try? await Task.sleep(for: .seconds(3))
                if !model.deviceOnline, !UserDefaults.standard.bool(forKey: SetupGuide.seenKey) {
                    UserDefaults.standard.set(true, forKey: SetupGuide.seenKey)
                    showSetup = true
                }
            }
            guard Demo.active else { return }
            await Demo.seed(model)
            try? await Task.sleep(for: .seconds(1))
            switch Demo.screen {
            case "finish": showFinish = true
            case "adjust": showSettings = true
            case "editor": editing = model.batch.pages.first?.id
            default: break
            }
        }
        .sheet(isPresented: $showSetup) { SetupGuide().environment(model) }
        .sheet(isPresented: $showFinish) { FinishSheet().environment(model) }
        .sheet(item: $editing.asIdentifiable) { EditorSheet(startID: $0.id).environment(model) }
        .fileImporter(isPresented: $showOpen, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { open(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
            open(pdfs); return !pdfs.isEmpty
        }
        .onReceive(NotificationCenter.default.publisher(for: .openPDF)) { _ in showOpen = true }
        .onKeyPress(characters: .init(charactersIn: "z"), phases: .down) { p in
            guard p.modifiers == .command else { return .ignored }; model.batch.undo(); return .handled
        }
    }

    private func open(_ urls: [URL]) {
        Task { for u in urls where u.pathExtension.lowercased() == "pdf" { await model.importPDF(u) } }
    }

    private var ledColor: Color {
        model.error != nil || !model.deviceOnline ? Theme.danger : model.paperLoaded ? Theme.ok : Theme.warn
    }
    private var ledText: String {
        if model.error != nil { return "Error" }
        if !model.deviceOnline { return "DS-620 offline" }
        return model.paperLoaded ? "Paper detected" : "Feed a page"
    }

    var header: some View {
        HStack(spacing: 14) {
            Text("DS620 Scan").font(.system(size: 15, weight: .bold))
            ProfilePills()
            Spacer()
            if !model.deviceOnline && model.canInstallDriver {
                Button { showSetup = true } label: { Label("Install driver", systemImage: "arrow.down.circle") }
                    .buttonStyle(GlassButton()).help("Set up the scanner driver (macOS asks you to approve it in System Settings)")
            }
            Button { showAbout() } label: { Label("About", systemImage: "info.circle") }
                .buttonStyle(GlassButton()).help("About DS620 Scan")
            HStack(spacing: 7) {
                Circle().fill(ledColor).frame(width: 8, height: 8).shadow(color: ledColor.opacity(0.9), radius: 5)
                Text(ledText).font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 12).padding(.vertical, 6).glass(20)
        }
        .padding(.horizontal, 18).frame(height: 56)
        .background(Color.black.opacity(0.2))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    var dock: some View {
        HStack(spacing: 12) {
            @Bindable var m = model
            Toggle(isOn: $m.autoScan) { Text("Auto-scan").font(.system(size: 13)) }
                .toggleStyle(PillToggle())
            Button { showSettings.toggle() } label: {
                Text("⚙ Adjust · \(model.settings.mode == .color ? "Color" : model.settings.mode == .gray ? "Gray" : "B&W") \(model.settings.dpi)")
            }
            .buttonStyle(GlassButton())
            .popover(isPresented: $showSettings, arrowEdge: .top) { SettingsPanel().environment(model) }
            Spacer()
            if model.status == .needsBack {
                Chip(text: "Flip the card, then scan", color: Theme.warn)
                Button("Front only") { model.finishIDFrontOnly() }.buttonStyle(GlassButton())
                Button("Cancel") { model.cancelIDCard() }.buttonStyle(GlassButton())
            }
            if model.settings.bothSides && model.status != .scanning {
                if model.backsStart == nil {
                    Button("Scan backs…") { model.startBacks() }.buttonStyle(GlassButton()).disabled(model.batch.pages.isEmpty)
                } else {
                    Chip(text: "Flip the stack, scan the backs", color: Theme.warn)
                    Button("Pair pages") { model.finishBacks() }.buttonStyle(GlassButton(prominent: true))
                    Button("Cancel") { model.cancelBacks() }.buttonStyle(GlassButton())
                }
            }
            Button("Open PDF…") { showOpen = true }.buttonStyle(GlassButton())
            Button("Clear") { model.batch.clear() }.buttonStyle(GlassButton()).disabled(model.batch.pages.isEmpty)
            Button {
                Task { await model.scan() }
            } label: {
                HStack(spacing: 6) {
                    if model.status == .scanning { ProgressView().controlSize(.small).tint(.white) }
                    Text(model.status == .needsBack ? "Scan back side" : "Scan")
                }.padding(.horizontal, 14)
            }
            .buttonStyle(GlassButton(prominent: true)).keyboardShortcut(.return, modifiers: .command)
            .disabled(model.status == .scanning)
            Button("Finish…") { showFinish = true }
                .buttonStyle(GlassButton(white: true)).disabled(model.batch.pages.isEmpty)
        }
        .padding(.horizontal, 18).frame(height: 78)
        .background(Color.black.opacity(0.25))
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

struct PillToggle: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            HStack(spacing: 8) {
                ZStack(alignment: c.isOn ? .trailing : .leading) {
                    Capsule().fill(c.isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.glass2)).frame(width: 34, height: 20)
                    Circle().fill(.white).frame(width: 16, height: 16).padding(.horizontal, 2)
                }
                c.label
            }
        }.buttonStyle(.plain).animation(.easeInOut(duration: 0.15), value: c.isOn)
    }
}

/// Segmented profile control with a gradient highlight that glides between pills.
struct ProfilePills: View {
    @Environment(AppModel.self) private var model
    @Namespace private var glide
    var body: some View {
        HStack(spacing: 2) {
            ForEach(model.allProfiles) { p in
                let on = p.id == model.profileID
                Text(p.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(on ? Color.white : Theme.muted)
                    .padding(.horizontal, 13).padding(.vertical, 6)
                    .background {
                        if on { Capsule().fill(Theme.accent).matchedGeometryEffect(id: "glide", in: glide).shadow(color: Theme.purple.opacity(0.5), radius: 8) }
                    }
                    .contentShape(Capsule())
                    .onTapGesture { withAnimation(.spring(duration: 0.3)) { model.select(profile: p.id) } }
            }
        }
        .padding(3).glass(20)
    }
}

/// Feed slot, hint, scan bed with laser sweep, and the ID flip overlay.
struct Stage: View {
    @Environment(AppModel.self) private var model
    @State private var sweep = false

    var body: some View {
        let scanning = model.status == .scanning
        VStack(spacing: 18) {
            // feed slot
            Capsule().fill(Color.black.opacity(0.6)).frame(maxWidth: 420, minHeight: 10, maxHeight: 10)
                .overlay(Capsule().stroke(Theme.cyan.opacity(0.7), lineWidth: 1))
                .shadow(color: Theme.cyan.opacity(0.6), radius: 14)
            Text(hint).font(.system(size: 14)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            ZStack {
                RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.04))
                RoundedRectangle(cornerRadius: 16).stroke(Theme.line, lineWidth: 1)
                Brackets()
                if scanning, let live = model.livePreview {
                    LiveScan(image: live).padding(18)
                } else if scanning {
                    if let last = model.batch.pages.last { StagePreview(page: last).padding(18).opacity(0.35).allowsHitTesting(false) }
                    GeometryReader { g in
                        Rectangle().fill(LinearGradient(colors: [.clear, Theme.cyan, .clear], startPoint: .top, endPoint: .bottom))
                            .frame(height: 36)
                            .shadow(color: Theme.cyan, radius: 12)
                            .offset(y: sweep ? g.size.height - 36 : 0)
                    }.clipShape(RoundedRectangle(cornerRadius: 16))
                    .onAppear { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { sweep = true } }
                    .onDisappear { sweep = false }
                } else if model.status == .needsBack, let front = model.idFront {
                    // Scanned front on top, flip prompt below.
                    VStack(spacing: 0) {
                        StagePreview(page: front).padding(18).frame(maxHeight: .infinity)
                        flip.frame(maxHeight: .infinity)
                    }
                } else if let last = model.batch.pages.last {
                    StagePreview(page: last).padding(18)
                }
                if model.status == .needsBack && model.idFront == nil { flip }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                Chip(text: scanning ? "Scanning…" : model.status == .needsBack ? "Flip the card" : "Ready", color: scanning ? Theme.cyan : model.status == .needsBack ? Theme.warn : Theme.ok)
                    .offset(y: 14)
            }
            .padding(.bottom, 14)
        }
        .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var hint: String {
        switch model.status {
        case .scanning: "Scanning…"
        case .needsBack: "Flip the card and feed the back side"
        case .idle: model.paperLoaded ? "Paper detected" : "Feed a page into the slot, or press Scan"
        }
    }

    var flip: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 34)).foregroundStyle(Theme.warn)
            Text("Flip the card").font(.system(size: 16, weight: .bold))
            Text("Then scan the back side").font(.system(size: 12)).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Brackets: View {
    var body: some View {
        GeometryReader { g in
            let l: CGFloat = 20, inset: CGFloat = 10
            Path { p in
                for (x, y, dx, dy) in [(inset, inset, 1.0, 1.0), (g.size.width - inset, inset, -1.0, 1.0),
                                       (inset, g.size.height - inset, 1.0, -1.0), (g.size.width - inset, g.size.height - inset, -1.0, -1.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                    p.move(to: CGPoint(x: x + dx * l, y: y)); p.addLine(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x, y: y + dy * l))
                }
            }.stroke(Theme.cyan.opacity(0.8), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }
}

struct ErrorBanner: View {
    @Environment(AppModel.self) private var model
    let text: String; let retry: Bool
    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(text); Spacer()
            if model.lastError == .deviceNotFound && model.canInstallDriver {
                Button("Install driver") { Task { await model.installDriver() } }
            }
            if retry { Button("Retry") { Task { await model.scan() } } }
            Button("Dismiss") { model.error = nil }
        }.font(.system(size: 13)).padding(.horizontal, 18).padding(.vertical, 8).background(Theme.danger.opacity(0.25))
    }
}

struct RestoreBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack {
            Text("Restore \(model.restorable) unsaved pages?"); Spacer()
            Button("Restore") { model.restore() }
            Button("Discard") { model.discardRestorable() }
        }.font(.system(size: 13)).padding(.horizontal, 18).padding(.vertical, 8).background(Theme.warn.opacity(0.22))
    }
}

struct MenuBarView: View {
    @Environment(AppModel.self) private var model

    private var scanning: Bool { model.status == .scanning }
    private var ledColor: Color {
        model.error != nil || !model.deviceOnline ? Theme.danger : model.paperLoaded ? Theme.ok : Theme.warn
    }
    private var ledText: String {
        if scanning { return "Scanning…" }
        if model.error != nil { return "Error" }
        if !model.deviceOnline { return "DS-620 offline" }
        return model.paperLoaded ? "Paper detected" : "No paper, feed a page"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(ledColor).frame(width: 8, height: 8)
                Text(ledText).font(.system(size: 12, weight: .medium))
            }
            if let e = model.error {
                Text(e).font(.system(size: 11)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            } else if !model.deviceOnline, let why = model.deviceDetail {
                Text(why).font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            Text("Quick scan").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
            ForEach(model.allProfiles) { p in
                Button { model.select(profile: p.id); Task { await model.scan() } } label: {
                    HStack {
                        Text(p.name); Spacer()
                        if scanning && model.profileID == p.id { ProgressView().controlSize(.small) }
                        else { Image(systemName: "scanner") }
                    }.frame(maxWidth: .infinity)
                }.buttonStyle(GlassButton()).disabled(scanning || !model.deviceOnline)
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack { Text("Batch"); Chip(text: "\(model.batch.pages.count) pages") }
            Button("Finish batch as PDF…") {
                Task { await model.finish(name: "Scan \(Date.now.formatted(date: .numeric, time: .shortened))".replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "."),
                                          folder: Exporter.defaultFolder, options: ExportOptions()) }
            }.buttonStyle(GlassButton(white: true)).disabled(model.batch.pages.isEmpty)
            Button("Quit") { NSApplication.shared.terminate(nil) }.buttonStyle(.plain).foregroundStyle(Theme.muted)
        }
        .padding(14).frame(width: 240).themedSurface()
        .task { model.startStatusPolling() }
    }
}

struct IDWrap: Identifiable { let id: UUID }
extension Binding where Value == UUID? {
    var asIdentifiable: Binding<IDWrap?> {
        Binding<IDWrap?>(get: { wrappedValue.map(IDWrap.init) }, set: { wrappedValue = $0?.id })
    }
}

/// The page growing from the top as the scanner delivers it, with the beam at the edge of what has arrived.
struct LiveScan: View {
    let image: CGImage
    /// Page height is unknown mid-scan; assume A4/Letter-ish and let longer pages fill the frame.
    private static let pageAspect = 297.0 / 210.0

    var body: some View {
        GeometryReader { g in
            let pageW = min(g.size.width, g.size.height / Self.pageAspect)
            let pageH = pageW * Self.pageAspect
            let imgH = min(pageH, pageW * Double(image.height) / Double(image.width))
            ZStack(alignment: .top) {
                Rectangle().fill(Color.white.opacity(0.06)).frame(width: pageW, height: pageH)
                Image(decorative: image, scale: 1).resizable().interpolation(.medium)
                    .frame(width: pageW, height: imgH)
                Rectangle().fill(LinearGradient(colors: [.clear, Theme.cyan], startPoint: .top, endPoint: .bottom))
                    .frame(width: pageW, height: 28).shadow(color: Theme.cyan, radius: 10)
                    .offset(y: imgH - 28)
            }
            .frame(width: pageW, height: pageH).clipped()
            .frame(width: g.size.width, height: g.size.height, alignment: .center)
        }
    }
}
