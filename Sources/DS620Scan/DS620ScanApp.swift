import ScanCore
import SwiftUI

@main
struct DS620ScanApp: App {
    @State private var model = AppModel(
        engine: EngineFactory.make(),
        profiles: ProfileStore(url: URL.applicationSupportDirectory.appendingPathComponent("DS620 Scan/profiles.json")))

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

/// The standard About panel; name, icon and version (1.00) come from the bundle's Info.plist.
@MainActor func showAbout() {
    let credits = NSAttributedString(
        string: "Scanner app and driver for the Brother DS-620 on Apple silicon Macs.\nNo Brother software or Rosetta needed.",
        attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
    NSApp.orderFrontStandardAboutPanel(options: [.credits: credits, .applicationName: "DS620 Scan"])
    // Keep it above the main window: clicking the app would otherwise bury it.
    // The About panel is the only visible titled window that cannot be resized.
    for w in NSApp.windows where w.isVisible && w.styleMask.contains(.titled) && !w.styleMask.contains(.resizable) {
        w.level = .floating
    }
    NSApp.activate(ignoringOtherApps: true)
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
