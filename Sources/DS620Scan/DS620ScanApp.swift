import ScanCore
import SwiftUI

@main
struct DS620ScanApp: App {
    @State private var model = AppModel(
        engine: FakeEngine(pages: (0..<6).map { Fixture.page($0) }),   // replaced by TwainEngine in plan 2
        profiles: ProfileStore(url: URL.applicationSupportDirectory.appendingPathComponent("DS620 Scan/profiles.json")))

    var body: some Scene {
        WindowGroup("DS620 Scan") {
            MainView().environment(model).frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1040, height: 700)
        .windowStyle(.hiddenTitleBar)
        MenuBarExtra("DS620", systemImage: "scanner") { MenuBarView().environment(model) }
            .menuBarExtraStyle(.window)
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
