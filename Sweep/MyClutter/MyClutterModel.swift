import AppKit
import SweepCore

/// Everything the My Clutter page shows and ticks: large and old files, duplicates, similar photos and Downloads.
///
/// It works in the same place as Cleanup (the real Mac, or in Debug builds the same test fixture) and moves
/// things through the same engine and journal, so History lists and restores both pages' runs. Every scan is
/// read-only; nothing is ever ticked for you here.
@Observable @MainActor
final class MyClutterModel: ReviewRunner {
    enum Tab: String, CaseIterable, Identifiable {
        case largeOld, duplicates, similar, downloads
        var id: Self { self }
        var title: String {
            switch self {
            case .largeOld: "Large & Old"
            case .duplicates: "Duplicates"
            case .similar: "Similar Photos"
            case .downloads: "Downloads"
            }
        }
    }

    let cleanup: CleanupModel
    var tab: Tab = .largeOld

    // MARK: Large & Old

    /// The size floor. The fixture's sample movie is 2 MB, so the fixture also offers 1 MB.
    var minimumBytes: Int64 { didSet { if minimumBytes != oldValue { Task { await scanLargeOld() } } } }
    var unusedMonths = 6 { didSet { if unusedMonths != oldValue { Task { await scanLargeOld() } } } }
    /// Shown kinds; nil shows every kind. Filters the list, doesn't rescan.
    var kind: FileKind?
    private(set) var largeOld: [LargeOldItem]?

    var sizeChoices: [Int64] { (cleanup.fixtureRoot == nil ? [] : [1_000_000]) + [100_000_000, 500_000_000, 1_000_000_000] }
    static let monthChoices = [3, 6, 12]

    // MARK: Downloads

    private(set) var downloads: [DownloadItem]?

    // MARK: Duplicates

    /// Where duplicates are looked for: your own folders by default, and any you add.
    var duplicateFolders: [String]
    var keepRule: KeepRule = .oldest
    private(set) var duplicates: [DuplicateGroup]? {
        didSet { duplicatesBack = duplicates.map(Self.back) }
    }
    /// Files checked so far in a running duplicates scan.
    private(set) var duplicatesChecked = 0
    /// Each duplicate as a list item (made through the same door, ruled "duplicate").
    private(set) var duplicateItems: [UUID: CleanupItem] = [:]
    // MARK: Similar photos

    private(set) var similar: [SimilarGroup]?
    private(set) var similarItems: [UUID: CleanupItem] = [:]
    /// The Photos library, read only after the user asks.
    let photos = PhotosLibrary()

    /// What Review does with the ticked items. Replace with Clones applies to duplicates only.
    var reviewAction: ReviewAction = .moveToTrash
    var action: ReviewAction { reviewAction }

    // MARK: State

    private(set) var busy: Set<Tab> = [] {
        didSet {
            #if DEBUG
            SelfSnapshot.busy = !busy.isEmpty
            #endif
        }
    }
    private(set) var problem: String?
    private(set) var scannedAt: [Tab: Date] = [:]
    var selection: Set<UUID> = []
    /// The file Quick Look shows, if any.
    var quickLook: URL?

    init(cleanup: CleanupModel) {
        self.cleanup = cleanup
        minimumBytes = cleanup.fixtureRoot == nil ? 500_000_000 : 1_000_000
        let home = cleanup.home
        duplicateFolders = ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music"]
            .map { home + "/" + $0 }.filter { FileManager.default.fileExists(atPath: $0) }
        #if DEBUG
        // `-SweepClutterTab downloads` opens that tab, for screenshots and UI tests.
        if let raw = UserDefaults.standard.string(forKey: "SweepClutterTab"), let tab = Tab(rawValue: raw) { self.tab = tab }
        #endif
    }

    // MARK: Scans

    func loadIfNeeded(_ tab: Tab) async {
        switch tab {
        case .largeOld where largeOld == nil: await scanLargeOld()
        case .downloads where downloads == nil: await scanDownloads()
        case .duplicates where duplicates == nil: await scanDuplicates()
        case .similar where similar == nil: await scanSimilar()
        default: break
        }
    }

    func scan(_ tab: Tab) async {
        switch tab {
        case .largeOld: await scanLargeOld()
        case .downloads: await scanDownloads()
        case .duplicates: await scanDuplicates()
        case .similar: await scanSimilar()
        }
    }

    /// Spotlight on the real Mac (a fraction of a second); a crawl in the fixture, which Spotlight doesn't index.
    /// If the size or age changes mid-scan, it runs again with the new values.
    func scanLargeOld() async {
        guard !busy.contains(.largeOld) else { return }
        busy.insert(.largeOld)
        defer { busy.remove(.largeOld) }
        do {
            let rules = try CleanupRules.load()
            let pathGuard = try cleanup.pathGuard(runningBundles: cleanup.runningApps().bundles)
            let home = cleanup.home, spotlight = cleanup.fixtureRoot == nil
            var asked: (Int64, Int)
            repeat {
                asked = (minimumBytes, unusedMonths)
                let (bytes, months) = asked
                largeOld = await Self.findLargeOld(home: home, minimumBytes: bytes, unusedDays: months * 30,
                                                   rules: rules, pathGuard: pathGuard, useSpotlight: spotlight)
            } while asked != (minimumBytes, unusedMonths)
            finished(.largeOld)
        } catch {
            problem = error.localizedDescription
        }
    }

    func scanDownloads() async {
        guard !busy.contains(.downloads) else { return }
        busy.insert(.downloads)
        defer { busy.remove(.downloads) }
        do {
            let rules = try CleanupRules.load()
            let pathGuard = try cleanup.pathGuard(runningBundles: cleanup.runningApps().bundles)
            downloads = await DownloadsScanner.scan(home: cleanup.home, installedApps: installedApps(), now: .now,
                                                    rules: rules, pathGuard: pathGuard)
            finished(.downloads)
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Byte-identical files in the chosen folders. Reads files to compare them; never changes one.
    func scanDuplicates() async {
        guard !busy.contains(.duplicates) else { return }
        busy.insert(.duplicates)
        defer { busy.remove(.duplicates) }
        duplicatesChecked = 0
        do {
            let rules = try CleanupRules.load()
            guard let rule = rules.rules.first(where: { $0.id == "duplicate" }) else { return }
            let pathGuard = try cleanup.pathGuard(runningBundles: cleanup.runningApps().bundles)
            let groups = await Self.findDuplicates(in: duplicateFolders, home: cleanup.home, pathGuard: pathGuard) { [weak self] count in
                Task { @MainActor in self?.duplicatesChecked = count }
            }
            guard !Task.isCancelled else { return }   // a cancelled scan found nothing, which isn't "no duplicates"
            duplicates = groups
            duplicateItems = Dictionary(uniqueKeysWithValues: groups.flatMap(\.files).map {
                ($0.id, CleanupItem.listedDuplicate($0.candidate, rule: rule, bytes: $0.allocatedBytes))
            })
            finished(.duplicates)
            #if DEBUG
            // `-SweepClutterAuto YES` runs auto-select after the scan, for screenshots.
            if UserDefaults.standard.bool(forKey: "SweepClutterAuto") { autoSelectDuplicates() }
            #endif
        } catch {
            problem = error.localizedDescription
        }
    }

    @concurrent private static func findDuplicates(in folders: [String], home: String, pathGuard: PathGuard,
                                                   progress: @escaping @Sendable (Int) -> Void) async -> [DuplicateGroup] {
        await DuplicateFinder().find(in: folders, home: home, pathGuard: pathGuard, progress: progress)
    }

    /// Look-alike pictures in the same folders as duplicates. Reads pictures to compare them; never changes one.
    func scanSimilar() async {
        guard !busy.contains(.similar) else { return }
        busy.insert(.similar)
        defer { busy.remove(.similar) }
        do {
            let rules = try CleanupRules.load()
            guard let rule = rules.rules.first(where: { $0.id == "similar-image" }) else { return }
            let pathGuard = try cleanup.pathGuard(runningBundles: cleanup.runningApps().bundles)
            let groups = await Self.findSimilar(in: duplicateFolders, home: cleanup.home, pathGuard: pathGuard)
            guard !Task.isCancelled else { return }
            similar = groups
            similarItems = Dictionary(uniqueKeysWithValues: groups.flatMap(\.files).map {
                ($0.id, CleanupItem.listedDuplicate($0.candidate, rule: rule, bytes: $0.bytes))
            })
            finished(.similar)
        } catch {
            problem = error.localizedDescription
        }
    }

    @concurrent private static func findSimilar(in folders: [String], home: String, pathGuard: PathGuard) async -> [SimilarGroup] {
        await SimilarImages.groups(in: folders, home: home, pathGuard: pathGuard)
    }

    /// Ticks every picture except the suggested one in each group.
    func selectAllButSuggested() {
        guard let similar else { return }
        selection.subtract(similarItems.keys)
        for group in similar { selection.formUnion(group.files.map(\.id).filter { $0 != group.keeperID }) }
    }

    func similarGroup(containing id: UUID) -> SimilarGroup? { similar?.first { $0.files.contains { $0.id == id } } }

    func addDuplicateFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose folders to look for duplicates in."
        guard panel.runModal() == .OK else { return }
        let added = panel.urls.map(\.path).filter { !duplicateFolders.contains($0) }
        guard !added.isEmpty else { return }
        duplicateFolders += added
        Task { await scanDuplicates(); if similar != nil { await scanSimilar() } }
    }

    func removeDuplicateFolder(_ folder: String) {
        duplicateFolders.removeAll { $0 == folder }
        Task { await scanDuplicates(); if similar != nil { await scanSimilar() } }
    }

    /// Asks for the folder whose copies to keep (an "Originals" folder), then ticks the others.
    func keepInsideFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Keep Copies Here"
        panel.message = "Sweep keeps the copy inside this folder and ticks the others."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        keepRule = .inside(url.path)
        autoSelectDuplicates()
    }

    /// Ticks every copy but one per group (the rule's choice), never a copy in a protected place.
    func autoSelectDuplicates() {
        guard let duplicates else { return }
        selection.subtract(duplicateItems.keys)
        selection.formUnion(DuplicateSelection.autoSelect(duplicates, keep: keepRule))
    }

    /// What removing all but the oldest copy of every set would give back (clone-aware), for Overview and Smart Care.
    /// Kept, not computed on read: working it out checks every copy on disk, and Overview redraws every 10 seconds.
    private(set) var duplicatesBack: Int64?

    private static func back(_ groups: [DuplicateGroup]) -> Int64 {
        groups.reduce(0) { $0 + $1.reclaimableBytes(removing: DuplicateSelection.autoSelect([$1], keep: .oldest)) }
    }

    /// Large & Old's threshold in words, e.g. "over 500 MB, unopened for 6 months".
    var largeOldRule: String {
        "over \(minimumBytes.bytesText), unopened for \(unusedMonths == 12 ? "a year" : "\(unusedMonths) months")"
    }

    func group(containing id: UUID) -> DuplicateGroup? { duplicates?.first { $0.files.contains { $0.id == id } } }

    @concurrent private static func findLargeOld(home: String, minimumBytes: Int64, unusedDays: Int, rules: CleanupRules,
                                                 pathGuard: PathGuard, useSpotlight: Bool) async -> [LargeOldItem] {
        LargeOld.find(home: home, minimumBytes: minimumBytes, unusedDays: unusedDays, now: .now, rules: rules,
                      pathGuard: pathGuard, useSpotlight: useSpotlight)
    }

    /// App names in /Applications and ~/Applications (the fixture's fake home too). Names only: nothing is opened.
    private func installedApps() -> [String] {
        let folders = ["/Applications", NSHomeDirectory() + "/Applications", cleanup.home + "/Applications"]
        return Set(folders).flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".app") }
        }
    }

    private func finished(_ tab: Tab) {
        scannedAt[tab] = .now
        problem = nil
        selection.formIntersection(allItems.map(\.id))
    }

    // MARK: Selection

    /// Every listed item, across the tabs.
    var allItems: [CleanupItem] {
        (largeOld?.map(\.item) ?? []) + (downloads?.map(\.item) ?? [])
            + (duplicates?.flatMap { $0.files.compactMap { duplicateItems[$0.id] } } ?? [])
            + (similar?.flatMap { $0.files.compactMap { similarItems[$0.id] } } ?? [])
    }

    /// Ticked items, each file once even when two tabs list it (a big old installer in Downloads).
    /// Replace with Clones takes the ticked duplicates only.
    var selectedItems: [CleanupItem] {
        var seen = Set<String>()
        return allItems.filter { item in
            selection.contains(item.id) && seen.insert(item.path).inserted
                && (reviewAction == .moveToTrash || item.rule.id == "duplicate")
        }
    }

    /// What the ticked items would really give back: a duplicate counts only its own blocks (a clone gives back almost nothing).
    var selectedBytes: Int64 {
        let others = selectedItems.filter { $0.rule.id != "duplicate" }.reduce(0) { $0 + $1.bytes }
        return others + (duplicates ?? []).reduce(0) { $0 + $1.reclaimableBytes(removing: selection) }
    }

    func isSelected(_ item: CleanupItem) -> Bool { selection.contains(item.id) }

    /// A duplicate can be ticked only if a copy stays and it isn't in a protected place. Unticking is always allowed.
    func canSelect(_ item: CleanupItem) -> Bool {
        guard !isSelected(item) else { return true }
        if let group = group(containing: item.id) { return DuplicateSelection.canTick(item.id, in: group, ticked: selection) }
        if let group = similarGroup(containing: item.id) {
            return group.files.contains { $0.id != item.id && !selection.contains($0.id) }
        }
        return true
    }

    func setSelected(_ item: CleanupItem, _ on: Bool) {
        if on {
            guard canSelect(item) else { return }
            selection.insert(item.id)
        } else {
            selection.remove(item.id)
        }
    }

    // MARK: Run

    private(set) var lastRun: (items: [CleanupItem], outcomes: [UUID: RemovalEngine.Outcome])?
    private(set) var isRunning = false

    var canMoveForReal: Bool { cleanup.canMoveForReal }

    /// Sends the ticked items through `RemovalEngine`, which checks each one again just before acting.
    func run(dryRun: Bool) async {
        let items = selectedItems
        guard !items.isEmpty, !isRunning else { return }
        // The list re-checks what the tick boxes enforce, by path, so a picture ticked in both Duplicates
        // and Similar Photos counts once: no set of copies or look-alikes loses every member.
        let ticked = Set(items.map(\.path))
        let sets = (duplicates ?? []).map { $0.files.map(\.path) } + (similar ?? []).map { $0.files.map(\.path) }
        if let lost = sets.first(where: { $0.allSatisfy(ticked.contains) }) {
            problem = "Every copy of \((lost[0] as NSString).lastPathComponent) is ticked. Untick one to keep it."
            return
        }
        isRunning = true
        defer { isRunning = false }
        do {
            let engine = try cleanup.engine(dryRun: dryRun)
            switch reviewAction {
            case .moveToTrash:
                lastRun = (items, await engine.remove(items.map(\.candidate)))
            case .replaceWithClones:
                var outcomes: [UUID: RemovalEngine.Outcome] = [:]
                for item in items {
                    guard let keep = keptCopy(for: item.id) else { outcomes[item.id] = .skipped(.failed("No copy is being kept.")); continue }
                    outcomes[item.id] = await engine.replaceWithClone(keep: keep, duplicate: item.candidate)
                }
                lastRun = (items, outcomes)
            }
        } catch {
            problem = error.localizedDescription
        }
    }

    /// The copy a ticked duplicate becomes a clone of: the oldest unticked copy in its group.
    private func keptCopy(for id: UUID) -> CleanupCandidate? {
        group(containing: id)?.files.filter { !selection.contains($0.id) }.min { $0.modified < $1.modified }?.candidate
    }

    /// Clears the last run. If anything moved, the lists are out of date, so the loaded tabs scan again.
    func finishRun() async {
        let moved = lastRun?.outcomes.values.contains {
            switch $0 {
            case .movedToTrash, .replacedWithClone: true
            default: false
            }
        } ?? false
        lastRun = nil
        reviewAction = .moveToTrash
        guard moved else { return }
        selection = []
        cleanup.loadHistory()
        if largeOld != nil { await scanLargeOld() }
        if downloads != nil { await scanDownloads() }
        if duplicates != nil { await scanDuplicates() }
        if similar != nil { await scanSimilar() }
    }
}

extension FileKind {
    var title: String {
        switch self {
        case .video: "Video"
        case .image: "Image"
        case .document: "Document"
        case .archive: "Archive"
        case .diskImage: "Disk image"
        case .other: "Other"
        }
    }

    var pluralTitle: String {
        switch self {
        case .video: "Videos"
        case .image: "Images"
        case .document: "Documents"
        case .archive: "Archives"
        case .diskImage: "Disk images"
        case .other: "Other files"
        }
    }
}

extension DownloadAge {
    var title: String {
        switch self {
        case .thisWeek: "This week"
        case .thisMonth: "This month"
        case .oneToThreeMonths: "1 to 3 months ago"
        case .threeToTwelveMonths: "3 to 12 months ago"
        case .olderThanAYear: "More than a year ago"
        }
    }
}
