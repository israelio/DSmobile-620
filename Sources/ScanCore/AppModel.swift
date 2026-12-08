import CoreGraphics
import Foundation
import Observation

public enum ScanStatus: Equatable { case idle, scanning, needsBack }

@Observable
@MainActor
public final class AppModel {
    public let batch = Batch()
    public var settings = ScanSettings() { didSet { if settings != oldValue { persistSettings() } } }
    public private(set) var profiles: ProfileStore
    public var profileID: UUID = Profile.builtIns[0].id
    public private(set) var status: ScanStatus = .idle
    /// The page as received so far while a scan is running; nil otherwise.
    public private(set) var livePreview: CGImage?
    public var error: String?
    public var lastError: ScanError?
    public var restorable = 0
    /// Scanner state from the status poll (optimistic until the engine says otherwise).
    public private(set) var deviceOnline = true
    /// The driver's explanation for why the scanner is offline, if it gave one.
    public private(set) var deviceDetail: String?
    public private(set) var paperLoaded = false
    /// Scan automatically when paper is inserted.
    public var autoScan = false
    private var pollTask: Task<Void, Never>?
    private var lastScanEnd: Date?

    private var engine: ScanEngine
    private let autosave: BatchStore
    /// Scanned front of an ID card while waiting for the back; shown in the stage preview.
    public private(set) var idFront: Page?
    /// Manual duplex: number of front pages once the user has started scanning the backs; nil while scanning fronts.
    public private(set) var backsStart: Int?
    /// Page being rescanned (set by the editor).
    public var rescanTarget: UUID?
    /// PDFs imported into the current batch, in order. Cleared with the batch.
    public private(set) var importedPDFs: [URL] = []
    /// The one PDF the batch grew from; nil with zero or several imports, so Replace is only offered when unambiguous.
    public var sourcePDF: URL? { importedPDFs.count == 1 ? importedPDFs[0] : nil }

    /// Where per-profile setting changes and the last selected profile are kept; nil disables persistence.
    private let prefsURL: URL?
    private var overrides: [UUID: ScanSettings] = [:]
    private var restoring = false

    private struct Prefs: Codable { var lastProfile: UUID?; var overrides: [UUID: ScanSettings] = [:] }

    public init(engine: ScanEngine, profiles: ProfileStore, autosave: BatchStore = BatchStore(), prefs: URL? = nil) {
        self.engine = engine; self.profiles = profiles; self.autosave = autosave; prefsURL = prefs
        allProfiles = profiles.profiles
        if let prefs, let data = try? Data(contentsOf: prefs), let saved = try? JSONDecoder().decode(Prefs.self, from: data) {
            overrides = saved.overrides
            if let id = saved.lastProfile, allProfiles.contains(where: { $0.id == id }) { select(profile: id) }
            else { select(profile: profileID) }
        }
        restorable = autosave.restore().count
        batch.onChange = { [weak self] in self?.persist() }
    }

    public var profile: Profile { allProfiles.first { $0.id == profileID } ?? Profile.builtIns[0] }
    /// Built-ins plus user profiles (refreshed after add/remove so views update).
    public private(set) var allProfiles: [Profile] = []

    public func setEngine(_ e: ScanEngine) { engine = e }

    public func select(profile id: UUID) {
        profileID = id
        restoring = true; defer { restoring = false }
        if let p = allProfiles.first(where: { $0.id == id }) { settings = overrides[id] ?? p.settings }
        savePrefs()
    }

    /// Remembers the user's changes to the selected profile; settings equal to the profile's own are not stored.
    private func persistSettings() {
        guard !restoring else { return }
        if settings == profile.settings { overrides[profileID] = nil } else { overrides[profileID] = settings }
        savePrefs()
    }

    private func savePrefs() {
        guard let prefsURL else { return }
        let live = Set(allProfiles.map(\.id))
        let prefs = Prefs(lastProfile: profileID, overrides: overrides.filter { live.contains($0.key) })
        try? FileManager.default.createDirectory(at: prefsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(prefs) { try? data.write(to: prefsURL, options: .atomic) }
    }

    /// Settings differ from the selected profile's saved ones.
    public var settingsModified: Bool { settings != profile.settings }

    public func saveProfile(named name: String, kind: PageKind? = nil) {
        let p = profiles.add(name: name, kind: kind ?? profile.kind, settings: settings)
        allProfiles = profiles.profiles; profileID = p.id; persistSettings()
    }

    /// Writes the current settings into the selected user profile.
    public func updateCurrentProfile() {
        guard !profile.isBuiltIn else { return }
        profiles.update(id: profileID, kind: profile.kind, settings: settings)
        allProfiles = profiles.profiles; persistSettings()
    }

    public func deleteCurrentProfile() {
        profiles.remove(id: profileID); allProfiles = profiles.profiles; select(profile: Profile.builtIns[0].id)
    }

    /// The page shown in the stage preview, which tone edits in the settings panel apply to.
    public var previewPage: Page? { batch.pages.last }

    /// Applies the current tone settings to the previewed page so preview and export follow the panel.
    public func applyToneToPreview() {
        guard status != .scanning, let p = previewPage else { return }
        batch.retone(id: p.id, from: settings)
    }

    public func resetSettings() { settings = profile.settings }

    public func deviceInfo() async -> DeviceInfo? { try? await engine.deviceInfo() }

    public var canInstallDriver: Bool { engine.canInstallDriver }

    public func installDriver() async {
        do {
            let msg = try await engine.installDriver()
            lastError = nil
            // "DS620Driver is active." is success, not an error; other replies (e.g. approval needed) stay visible.
            error = msg.lowercased().contains("is active") ? nil : msg
            await refreshStatus()
        } catch { self.error = error.localizedDescription }
    }

    public func calibrate() async {
        do { try await engine.calibrate() } catch { self.error = error.localizedDescription }
    }

    // MARK: device status

    /// One status poll. Skipped while scanning; triggers a scan when paper appears and auto-scan is on.
    public func refreshStatus() async {
        guard status != .scanning else { return }
        // The sheet is still ejecting for a moment after a scan; the sensor reads offline/empty.
        if let done = lastScanEnd, Date().timeIntervalSince(done) < 4 { return }
        guard let st = await engine.status() else { return }
        guard status != .scanning else { return }       // a scan may have started while we waited
        let inserted = st.paperLoaded && !paperLoaded
        deviceOnline = st.online; paperLoaded = st.paperLoaded; deviceDetail = st.online ? nil : st.detail
        if inserted && autoScan && st.online { await scan() }
    }

    public func startStatusPolling(interval: Duration = .seconds(2)) {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshStatus()
                try? await Task.sleep(for: interval)
            }
        }
    }

    public func stopStatusPolling() { pollTask?.cancel(); pollTask = nil }

    // MARK: scanning

    /// One feed of paper. Appends pages (or the rescan replacement) to the batch.
    public func scan() async {
        guard status != .scanning else { return }
        let prior = status
        status = .scanning; error = nil; lastError = nil
        defer { lastScanEnd = Date(); livePreview = nil }
        defer { if status == .scanning { status = prior == .needsBack ? .needsBack : .idle } }
        do {
            let images = try await engine.scan(settings) { [weak self] img in
                Task { @MainActor in if self?.status == .scanning { self?.livePreview = img } }
            }
            for img in images { ingest(img) }
        } catch let e as ScanError {
            lastError = e; error = e.errorDescription
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func ingest(_ raw: CGImage) {
        var img = raw
        if profile.kind == .photo, settings.autoCrop, let fitted = ImagePipeline.fitPhoto(img) {
            img = fitted                                         // cropped and straightened in one step
        } else {
            if settings.deskew { img = ImagePipeline.deskew(img) }    // before the crop so its edges are square
            if settings.autoCrop { img = ImagePipeline.trimDarkBorder(ImagePipeline.autoCrop(img)) }
        }
        if let target = rescanTarget {
            rescanTarget = nil
            batch.replace(id: target, with: img); status = .idle; return
        }
        // A blank back is still a back: skipping it would break front/back pairing. An ID card is small on a
        // large white page, so it can look blank at the blank-check resolution.
        if settings.skipBlank && !settings.bothSides && profile.kind != .idCard && ImagePipeline.isBlank(img) { return }
        if profile.kind == .idCard {
            if let front = idFront {
                idFront = nil; status = .idle
                appendID(front: front.raw, back: img)
            } else if !settings.idBothSides {
                appendID(front: img, back: nil)
            } else {
                idFront = Page(raw: img, kind: .idCard, settings: settings); status = .needsBack
            }
        } else {
            batch.append(Page(raw: img, kind: profile.kind, settings: settings))
            batch.selectLast()
        }
    }

    // MARK: manual duplex

    /// Fronts are done: the next scans are the backs of the flipped stack.
    public func startBacks() {
        guard settings.bothSides, !batch.pages.isEmpty else { return }
        backsStart = batch.pages.count; error = nil
    }

    /// Pairs fronts with backs. Leaves the batch alone and reports when the counts differ.
    public func finishBacks() {
        guard let n = backsStart else { return }
        let backs = batch.pages.count - n
        if batch.interleaveBacks(frontCount: n) { backsStart = nil; error = nil }
        else { error = "\(n) fronts but \(backs) backs. Rescan or delete pages until the counts match." }
    }

    public func cancelBacks() {
        if let n = backsStart, batch.pages.count > n { batch.delete(Set(batch.pages[n...].map(\.id))) }
        backsStart = nil
    }

    private func appendID(front: CGImage, back: CGImage?) {
        let merged: CGImage
        if settings.idRealSize { merged = ImagePipeline.mergeOnPage(front: front, back: back, dpi: settings.dpi, paper: settings.idPaper) }
        else if let back { merged = ImagePipeline.mergeTwoSided(front: front, back: back) }
        else { merged = front }
        batch.append(Page(raw: merged, kind: .idCard, settings: settings))
        batch.selectLast()
    }

    /// Keeps the scanned front as a one-sided ID page.
    public func finishIDFrontOnly() {
        guard let front = idFront else { return }
        idFront = nil; status = .idle
        appendID(front: front.raw, back: nil)
    }

    public func cancelIDCard() { idFront = nil; status = .idle }

    // MARK: import

    /// Rasterizes a PDF and appends its pages. On failure sets `error` and leaves the batch alone.
    public func importPDF(_ url: URL) async {
        do {
            let images = try await Task.detached { try PDFImporter.images(from: url) }.value
            for img in images { batch.append(Page(raw: img, kind: .document, settings: settings)) }
            importedPDFs.append(url); error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: export

    /// Renders every page and writes it. The batch is cleared only after the write succeeds.
    /// With `replacing`, the result is written beside that file and swapped in atomically instead of going to `folder`.
    @discardableResult
    public func finish(name: String, folder: URL, options: ExportOptions, replacing original: URL? = nil, splitOnBarcodes: Bool = false) async -> [URL] {
        let pages = batch.pages
        let dpi = options.dpi
        if original != nil, options.format != .pdf, options.format != .searchablePDF {
            error = "Replace original needs a PDF format."
            return []
        }
        if original != nil, splitOnBarcodes { error = "Splitting at barcodes can't replace the original."; return [] }
        do {
            let urls = try await Task.detached { () -> [URL] in
                var o = options; o.dpi = dpi
                let images = pages.map(ImagePipeline.render)
                if splitOnBarcodes {
                    let groups = ImagePipeline.splitAtSeparators(images)
                    if groups.isEmpty { throw ExportError.cannotWrite("Every page is a separator; nothing to save.") }
                    return try groups.enumerated().flatMap { i, g in
                        try Exporter.export(g, name: groups.count == 1 ? name : "\(name) \(i + 1)", to: folder, options: o)
                    }
                }
                guard let original else { return try Exporter.export(images, name: name, to: folder, options: o) }
                let tmp = try Exporter.export(images, name: ".replace-\(UUID().uuidString)",
                                              to: original.deletingLastPathComponent(), options: o)[0]
                do {
                    _ = try FileManager.default.replaceItemAt(original, withItemAt: tmp)
                } catch {
                    try? FileManager.default.removeItem(at: tmp)
                    throw ExportError.cannotWrite(error.localizedDescription)
                }
                return [original]
            }.value
            batch.clear(); autosave.clear(); backsStart = nil; error = nil
            return urls
        } catch {
            self.error = error.localizedDescription
            return []
        }
    }

    // MARK: autosave

    private func persist() {
        let pages = batch.pages
        if pages.isEmpty { importedPDFs = []; backsStart = nil; autosave.clear() } else { try? autosave.save(pages) }
    }

    public func restore() { batch.load(autosave.restore()); restorable = 0 }
    public func discardRestorable() { autosave.clear(); restorable = 0 }
}
