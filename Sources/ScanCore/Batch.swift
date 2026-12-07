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

    public func clear() { snapshot(); pages = []; selection = [] }

    // MARK: selection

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
