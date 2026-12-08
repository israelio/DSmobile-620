import CoreGraphics
import Foundation
import Observation

public enum SelectMode { case single, toggle, range }

/// The stack of scanned pages, with selection and undo.
@Observable
public final class Batch {
    public private(set) var pages: [Page] = [] { didSet { onChange?() } }
    /// Called after every change to `pages` (used for autosave).
    @ObservationIgnored public var onChange: (() -> Void)?
    public private(set) var selection: Set<UUID> = []
    private var lastClicked: UUID?
    private var history: [[Page]] = []

    public init() {}

    public var canUndo: Bool { !history.isEmpty }

    private func snapshot() {
        history.append(pages)
        if history.count > 50 { history.removeFirst() }
    }

    public func undo() {
        guard let prev = history.popLast() else { return }
        pages = prev
        selection = selection.filter { id in pages.contains { $0.id == id } }
    }

    public func append(_ page: Page) { snapshot(); pages.append(page) }

    /// Swap in a rescanned image. The page gets a new id so autosave rewrites its file.
    @discardableResult
    public func replace(id: UUID, with raw: CGImage) -> UUID? {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return nil }
        snapshot()
        let new = UUID()
        pages[i].id = new; pages[i].raw = raw; pages[i].rotation = 0
        if selection.remove(id) != nil { selection.insert(new) }
        if lastClicked == id { lastClicked = new }
        return new
    }

    /// Restore pages from autosave without recording undo history.
    public func load(_ restored: [Page]) { pages = restored; selection = []; history = [] }

    /// Re-tones a page (mode, brightness, contrast, sharpness, invert, rotation, mirror) from new settings. No undo step: it fires per slider tick.
    public func retone(id: UUID, from s: ScanSettings) {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return }
        var n = pages[i].settings
        n.mode = s.mode; n.brightness = s.brightness; n.contrast = s.contrast; n.sharpness = s.sharpness; n.invert = s.invert
        n.rotation = s.rotation; n.mirror = s.mirror; n.dropout = s.dropout
        if n != pages[i].settings { pages[i].settings = n }
    }

    /// Applies the tone settings to several pages as one undo step.
    public func applyTone(_ ids: Set<UUID>? = nil, from s: ScanSettings) {
        let t = ids ?? Set(pages.map(\.id))
        guard pages.contains(where: { t.contains($0.id) }) else { return }
        snapshot()
        for i in pages.indices where t.contains(pages[i].id) {
            pages[i].settings.mode = s.mode; pages[i].settings.brightness = s.brightness; pages[i].settings.contrast = s.contrast
            pages[i].settings.sharpness = s.sharpness; pages[i].settings.invert = s.invert; pages[i].settings.dropout = s.dropout
            pages[i].settings.rotation = s.rotation; pages[i].settings.mirror = s.mirror
        }
    }

    /// Crops a page to `rect` (fractions of the rendered page, origin top-left). Mirror and rotation are baked
    /// into the pixels first so the rect means what the user saw. New id so autosave rewrites the file.
    @discardableResult
    public func crop(id: UUID, to rect: CGRect, angle: Double = 0) -> UUID? {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return nil }
        snapshot()
        var p = pages[i]
        var img = p.settings.mirror ? ImagePipeline.mirror(p.raw) : p.raw
        img = ImagePipeline.rotate(img, degrees: ImagePipeline.totalRotation(p))
        p.raw = abs(angle) > 0.01 ? ImagePipeline.rotateCrop(img, angle: angle, to: rect) : ImagePipeline.crop(img, to: rect)
        p.settings.mirror = false; p.settings.rotation = 0; p.rotation = 0
        let new = UUID(); p.id = new
        pages[i] = p
        if selection.remove(id) != nil { selection.insert(new) }
        if lastClicked == id { lastClicked = new }
        return new
    }

    /// Flips pages as seen (after mirror and rotation), horizontally or vertically. The current view is baked into
    /// the pixels first so the flip means what the user sees. New ids so autosave rewrites the files.
    @discardableResult
    public func flip(_ ids: Set<UUID>? = nil, horizontal: Bool) -> [UUID: UUID] {
        let t = ids ?? selection
        var renamed: [UUID: UUID] = [:]
        guard pages.contains(where: { t.contains($0.id) }) else { return renamed }
        snapshot()
        for i in pages.indices where t.contains(pages[i].id) {
            var p = pages[i]
            var img = p.settings.mirror ? ImagePipeline.mirror(p.raw) : p.raw
            img = ImagePipeline.rotate(img, degrees: ImagePipeline.totalRotation(p))
            p.raw = horizontal ? ImagePipeline.mirror(img) : ImagePipeline.flipVertical(img)
            p.settings.mirror = false; p.settings.rotation = 0; p.rotation = 0
            let old = p.id, new = UUID(); p.id = new
            pages[i] = p
            if selection.remove(old) != nil { selection.insert(new) }
            if lastClicked == old { lastClicked = new }
            renamed[old] = new
        }
        return renamed
    }

    /// Manual duplex: the first `n` pages are fronts, the rest are backs scanned from the flipped stack (so last sheet first).
    /// Interleaves to front1, back1, front2, back2... Returns false and changes nothing unless there are exactly n backs.
    @discardableResult
    public func interleaveBacks(frontCount n: Int) -> Bool {
        guard n > 0, pages.count == 2 * n else { return false }
        snapshot()
        let fronts = Array(pages[..<n]), backs = Array(pages[n...].reversed())
        pages = zip(fronts, backs).flatMap { [$0, $1] }
        return true
    }

    public func clear() { snapshot(); pages = []; selection = [] }

    // MARK: selection

    /// Selects just the newest page, so toolbar edits apply to it right after a scan.
    public func selectLast() { if let l = pages.last { selection = [l.id] } }

    public func select(_ id: UUID, mode: SelectMode) {
        switch mode {
        case .single:
            selection = (selection == [id]) ? [] : [id]
        case .toggle:
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        case .range:
            guard let last = lastClicked,
                  let a = pages.firstIndex(where: { $0.id == last }),
                  let b = pages.firstIndex(where: { $0.id == id }) else { selection = [id]; break }
            selection = Set(pages[min(a, b)...max(a, b)].map(\.id))
        }
        lastClicked = id
    }

    public func selectAll() {
        selection = selection.count == pages.count ? [] : Set(pages.map(\.id))
    }

    // MARK: edits (operate on `ids`, default = current selection)

    public func rotate(_ ids: Set<UUID>? = nil, by degrees: Int) {
        let t = ids ?? selection
        guard pages.contains(where: { t.contains($0.id) }) else { return }
        snapshot()
        for i in pages.indices where t.contains(pages[i].id) {
            pages[i].rotation = ((pages[i].rotation + degrees) % 360 + 360) % 360
        }
    }

    public func delete(_ ids: Set<UUID>? = nil) {
        let t = ids ?? selection
        guard pages.contains(where: { t.contains($0.id) }) else { return }
        snapshot()
        pages.removeAll { t.contains($0.id) }
        selection.subtract(t)
    }

    public func duplicate(_ ids: Set<UUID>? = nil) {
        let t = ids ?? selection
        guard pages.contains(where: { t.contains($0.id) }) else { return }
        snapshot()
        var out: [Page] = []
        for p in pages {
            out.append(p)
            if t.contains(p.id) { var c = p; c.id = UUID(); out.append(c) }
        }
        pages = out
    }

    /// Move selected (or given) pages one step earlier (-1) or later (+1); blocked pages stay.
    public func move(_ ids: Set<UUID>? = nil, by step: Int) {
        let t = ids ?? selection
        guard pages.contains(where: { t.contains($0.id) }) else { return }
        snapshot()
        let order = step < 0 ? Array(pages.indices) : pages.indices.reversed()
        for i in order where t.contains(pages[i].id) {
            let j = i + (step < 0 ? -1 : 1)
            if pages.indices.contains(j), !t.contains(pages[j].id) { pages.swapAt(i, j) }
        }
    }

    /// Drag-and-drop: move `ids` (kept in current order) so they sit before the page `target`
    /// (or at the end when `target` is nil).
    public func drop(_ ids: Set<UUID>, before target: UUID?) {
        guard pages.contains(where: { ids.contains($0.id) }), target.map({ !ids.contains($0) }) ?? true else { return }
        snapshot()
        let moving = pages.filter { ids.contains($0.id) }
        var rest = pages.filter { !ids.contains($0.id) }
        let at = target.flatMap { t in rest.firstIndex { $0.id == t } } ?? rest.count
        rest.insert(contentsOf: moving, at: at)
        pages = rest
    }
}
