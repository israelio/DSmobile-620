import ScanCore
import SwiftUI

@main
struct DS620ScanApp: App {
    @State private var model = Demo.active ? Demo.makeModel() : AppModel(
        engine: EngineFactory.make(),
        profiles: ProfileStore(url: URL.applicationSupportDirectory.appendingPathComponent("DS620 Scan/profiles.json")),
        prefs: URL.applicationSupportDirectory.appendingPathComponent("DS620 Scan/settings.json"))

    var body: some Scene {
        WindowGroup("DS620 Scan") {
            MainView().environment(model).frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1040, height: 700)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About DS620 Scan") { showAbout() }
            }
            CommandGroup(after: .newItem) {
                Button("Open PDF…") { NotificationCenter.default.post(name: .openPDF, object: nil) }
                    .keyboardShortcut("o")
            }
        }
        MenuBarExtra("DS620", systemImage: "scanner") { MenuBarView().environment(model) }
            .menuBarExtraStyle(.window)
    }
}

/// Custom About panel, centred over the main window and kept above it.
@MainActor func showAbout() {
    if let p = AboutPanel.shared { p.makeKeyAndOrderFront(nil); return }
    let host = NSHostingView(rootView: AboutView(close: { AboutPanel.shared?.close() }))
    let size = NSSize(width: 360, height: 420)
    let panel = AboutPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    panel.contentView = host
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .floating
    panel.isReleasedWhenClosed = false
    panel.isMovableByWindowBackground = true
    let parent = NSApp.windows.first { $0.isVisible && $0.canBecomeMain && !($0 is AboutPanel) }
    if let f = parent?.frame {
        panel.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.midY - size.height / 2))
    } else {
        panel.center()
    }
    AboutPanel.shared = panel
    NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { _ in
        MainActor.assumeIsolated { AboutPanel.shared = nil }
    }
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
}

final class AboutPanel: NSPanel {
    @MainActor static var shared: AboutPanel?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
}

struct AboutView: View {
    let close: () -> Void
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.00"
    }

    private var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
            VStack(spacing: 4) {
                Text("DS620 Scan").font(.system(size: 26, weight: .semibold, design: .rounded))
                Text("Version \(version) (build \(build))").font(.callout).foregroundStyle(.secondary)
            }
            Divider().padding(.horizontal, 40)
            Text("Scanner app and driver for the Brother DS-620 on Apple silicon Macs. No Brother software or Rosetta needed.")
                .font(.callout).multilineTextAlignment(.center).foregroundStyle(.secondary)
                .padding(.horizontal, 28)
            Link("github.com/israelio/DSmobile-620", destination: URL(string: "https://github.com/israelio/DSmobile-620")!)
                .font(.callout)
            Spacer(minLength: 0)
            Text("Copyright © 2026 Ohad Israeli").font(.caption).foregroundStyle(.tertiary)
            Button("OK", action: close).keyboardShortcut(.defaultAction).controlSize(.large)
        }
        .padding(.vertical, 28)
        .frame(width: 360, height: 420)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.regularMaterial)
                .overlay(LinearGradient(colors: [.accentColor.opacity(0.18), .clear], startPoint: .top, endPoint: .center)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.white.opacity(0.6), .accentColor.opacity(0.4)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
    }
}

/// Picks the native engine when the DS620 driver app is present, else the Rosetta TWAIN helper, else the fake.
/// DS620_FAKE=1 forces the fake engine.
enum EngineFactory {
    static func make() -> ScanEngine {
        if ProcessInfo.processInfo.environment["DS620_FAKE"] == "1" { return fake() }
        if let native = nativeURL() { return NativeEngine(helper: native) }
        if let helper = helperURL(), TwainEngine.rosettaAvailable() { return TwainEngine(helper: helper) }
        return fake()
    }

    static func fake() -> ScanEngine { FakeEngine(pages: (0..<6).map { Fixture.page($0) }) }

    /// The driver app's executable, bundled as Contents/Helpers/DS620.app (or DS620_NATIVE for development).
    static func nativeURL() -> URL? {
        let fm = FileManager.default
        var candidates = [Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/DS620.app/Contents/MacOS/DS620"),
                          URL(fileURLWithPath: "/Applications/DS620.app/Contents/MacOS/DS620")]
        if let env = ProcessInfo.processInfo.environment["DS620_NATIVE"] { candidates.insert(URL(fileURLWithPath: env), at: 0) }
        return candidates.first { fm.isExecutableFile(atPath: $0.path) }
    }

    static func helperURL() -> URL? {
        let fm = FileManager.default
        let name = "ds620-twain-helper"
        let exeDir = Bundle.main.executableURL?.deletingLastPathComponent()
        let candidates = [
            Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(name)"),
            Bundle.main.resourceURL?.appendingPathComponent(name),
            exeDir?.appendingPathComponent(name),
        ].compactMap { $0 }
        return candidates.first { fm.isExecutableFile(atPath: $0.path) }
    }
}

/// Demo pages for the FakeEngine so the UI is usable without hardware.
enum Fixture {
    static func page(_ n: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: 850, height: 1100, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(gray: 0.98, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 850, height: 1100))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1)); ctx.fill(CGRect(x: 60, y: 900, width: 200 + CGFloat(n) * 60, height: 100))
        ctx.setFillColor(gray: 0.2, alpha: 1)
        for i in 0..<12 { ctx.fill(CGRect(x: 60, y: 800 - CGFloat(i) * 55, width: 730 - CGFloat((i * 37 + n * 53) % 300), height: 18)) }
        return ctx.makeImage()!
    }
}

extension Notification.Name { static let openPDF = Notification.Name("DS620OpenPDF") }
