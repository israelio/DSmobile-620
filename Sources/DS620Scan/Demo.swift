import Foundation
import ScanCore

/// Screenshot mode: `DS620_DEMO=<main|crop|editor|finish|adjust>` launches the app on sample pages with throwaway
/// settings and autosave, so documentation screenshots never touch real scans or preferences.
@MainActor enum Demo {
    static let screen = ProcessInfo.processInfo.environment["DS620_DEMO"]
    static var active: Bool { screen != nil }

    private static let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ds620-demo")

    static func makeModel() -> AppModel {
        try? FileManager.default.removeItem(at: dir)
        let engine = FakeEngine(pages: (0..<3).map { Fixture.page($0) })
        return AppModel(engine: engine, profiles: ProfileStore(url: dir.appendingPathComponent("profiles.json")),
                        autosave: BatchStore(dir: dir.appendingPathComponent("autosave")), prefs: dir.appendingPathComponent("settings.json"))
    }

    /// Scans the sample pages into the batch.
    static func seed(_ model: AppModel) async {
        for _ in 0..<3 { await model.scan() }
    }
}
