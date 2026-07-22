import AppKit
import Foundation
import SameOrNotCore
import UniformTypeIdentifiers

private struct DuplicateTrashCandidate {
    let id: String
    let url: URL
    let size: Int64
}

@MainActor
final class AppViewModel: ObservableObject {
    enum Status { case ready, scanning, paused, finished }
    enum WorkMode: String, CaseIterable { case duplicateScan = "重复扫描", folderComparison = "文件夹对比" }
    enum ResultSection: String, CaseIterable {
        case exact = "完全相同"
        case similarFolders = "相似文件夹"
        case similar = "相似媒体"
        case archive = "压缩包内容"
    }
    enum FolderComparisonSection: String, CaseIterable { case files = "重复文件", folders = "重复文件夹" }

    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    @Published private(set) var roots: [URL] = []
    @Published private(set) var status: Status = .ready
    @Published var progress = ScanProgress(phase: .enumerating)
    @Published private(set) var result: ScanResult? {
        didSet { duplicateIssueLookup = IssueLookup(issues: result?.issues ?? []) }
    }
    @Published private(set) var folderComparisonResult: FolderComparisonResult? {
        didSet { folderComparisonIssueLookup = IssueLookup(issues: folderComparisonResult?.issues ?? []) }
    }
    @Published private(set) var selectedForTrash = Set<String>()
    @Published private(set) var selectedFolderComparisonPaths = Set<String>()
    @Published private(set) var selectedDuplicateRootPaths = Set<String>()
    @Published private(set) var selectedFolderComparisonRootPaths = Set<String>()
    @Published private(set) var protectedRootPaths = Set<String>()
    @Published private(set) var rootStorageProfiles: [String: StorageDeviceProfile] = [:]
    @Published private(set) var ignoredSimilarityMatchIdentifiers = Set<String>()
    @Published var selectedCategory: FileCategory?
    @Published var searchText = ""
    @Published var previewURL: URL?
    @Published var notice: Notice?
    @Published private(set) var isMovingToTrash = false
    @Published private(set) var workMode: WorkMode = .duplicateScan
    @Published var resultSection: ResultSection = .exact
    @Published var folderComparisonSection: FolderComparisonSection = .folders
    @Published private(set) var historyRecords: [ScanHistoryRecord] = []
    @Published private(set) var trashHistoryRecords: [TrashHistoryRecord] = []
    @Published private(set) var options: ScanOptions
    @Published private(set) var keepRule: KeepRule
    @Published private(set) var preferredFolder: URL?
    @Published private(set) var scanStartedAt: Date?
    @Published private(set) var diagnosticEvents: [AppDiagnosticEvent] = []

    private let settingsStore: SettingsStore
    private let scanCoordinator = ScanCoordinator()
    private let trashService = TrashService()
    private let scanCache: ScanCache
    private let historyStore: ScanHistoryStore
    private let trashHistoryStore: TrashHistoryStore
    private let similarityIgnoreStore: SimilarityIgnoreStore
    private var diagnostics = AppDiagnosticsRecorder()
    private var control = ScanControl()
    private var scanTask: Task<Void, Never>?
    private var scanSessionID: UUID?
    private var duplicateIssueLookup = IssueLookup()
    private var folderComparisonIssueLookup = IssueLookup()

    init() {
        settingsStore = SettingsStore()
        let supportDirectory = settingsStore.supportDirectory
        scanCache = ScanCache(fileURL: supportDirectory.appendingPathComponent("scan-cache-v2.json"))
        historyStore = ScanHistoryStore(fileURL: supportDirectory.appendingPathComponent("scan-history-v2.json"))
        trashHistoryStore = TrashHistoryStore(fileURL: supportDirectory.appendingPathComponent("trash-history-v1.json"))
        similarityIgnoreStore = SimilarityIgnoreStore(
            fileURL: supportDirectory.appendingPathComponent("ignored-similarity-matches-v1.json")
        )

        options = settingsStore.loadOptions()
        keepRule = settingsStore.loadKeepRule()
        preferredFolder = settingsStore.loadPreferredFolder()
        protectedRootPaths = settingsStore.loadProtectedRootPaths()
        ignoredSimilarityMatchIdentifiers = similarityIgnoreStore.load()

        Task { [weak self] in
            await self?.reloadHistory()
            await self?.reloadTrashHistory()
        }
    }

    var selectedCount: Int {
        switch workMode {
        case .duplicateScan: return selectedForTrash.count
        case .folderComparison: return selectedFolderComparisonPaths.count
        }
    }

    var selectedBytes: Int64 {
        switch workMode {
        case .duplicateScan:
            return duplicateTrashCandidates
                .filter { selectedForTrash.contains($0.id) }
                .reduce(0) { $0 + $1.size }
        case .folderComparison:
            guard let folderComparisonResult else { return 0 }
            return (folderComparisonResult.fileGroups + folderComparisonResult.folderGroups)
                .flatMap(\.members)
                .filter { selectedFolderComparisonPaths.contains($0.id) }
                .reduce(0) { $0 + $1.size }
        }
    }

    var trashConfirmationMessage: String {
        let urls = selectedTrashURLs
        let externalVolumeNames = Set(urls.compactMap { url -> String? in
            let components = url.pathComponents
            guard components.count > 2, components[1] == "Volumes" else { return nil }
            return components[2]
        }).sorted()
        let modeHint: String = {
            switch workMode {
            case .duplicateScan:
                return "重复扫描会按当前勾选项处理；压缩包内条目会移动其所属压缩包。"
            case .folderComparison:
                return "文件夹对比只处理跨不同选择位置命中的勾选项。"
            }
        }()
        var lines = [
            "将移动 \(selectedCount) 个勾选项，实际对应 \(urls.count) 个文件或文件夹。",
            "标称大小 \(ByteCountFormatter.string(fromByteCount: selectedBytes, countStyle: .file))。",
            "自动保留规则：\(keepRule.rawValue)。",
            modeHint,
            "此操作只会移入废纸篓，不会永久删除；需要时可在 Finder 的废纸篓中恢复。"
        ]
        if !externalVolumeNames.isEmpty {
            lines.append("包含外接/其他卷：\(externalVolumeNames.joined(separator: "、"))。")
        }
        return lines.joined(separator: "\n")
    }

    var hasDuplicateScanSelectableResults: Bool {
        !duplicateTrashCandidates.isEmpty
    }

    var hasFolderComparisonSelectableResults: Bool {
        guard let folderComparisonResult else { return false }
        return (folderComparisonResult.fileGroups + folderComparisonResult.folderGroups)
            .flatMap(\.members)
            .contains { canSelectForTrash($0.url) }
    }

    private var duplicateTrashCandidates: [DuplicateTrashCandidate] {
        guard let result else { return [] }
        return duplicateTrashCandidates(from: result)
    }

    var hasCurrentModeResult: Bool {
        switch workMode {
        case .duplicateScan:
            return result != nil
        case .folderComparison:
            return folderComparisonResult != nil
        }
    }

    var currentModeSelectedRootCount: Int {
        activeRoots(for: workMode).count
    }

    var canStartCurrentMode: Bool {
        switch workMode {
        case .duplicateScan:
            return currentModeSelectedRootCount >= 1
        case .folderComparison:
            return currentModeSelectedRootCount >= 2
        }
    }

    func isRootEnabledForCurrentMode(_ root: URL) -> Bool {
        selectedRootPaths(for: workMode).contains(root.standardizedFileURL.path)
    }

    func isRootProtected(_ root: URL) -> Bool {
        protectedRootPaths.contains(root.standardizedFileURL.path)
    }

    func canSelectForTrash(_ url: URL) -> Bool {
        !isInsideProtectedRoot(url)
    }

    func storageDeviceProfile(for root: URL) -> StorageDeviceProfile {
        let path = root.standardizedFileURL.path
        return rootStorageProfiles[path] ?? StorageDeviceResolver.profile(for: root)
    }

    func storageMediumOverride(for root: URL) -> StorageMediumType? {
        let profile = storageDeviceProfile(for: root)
        return options.storageMediumOverrides[profile.identifier]
    }

    func effectiveStorageMedium(for root: URL) -> StorageMediumType {
        storageMediumOverride(for: root) ?? storageDeviceProfile(for: root).mediumType
    }

    func updateStorageMediumOverride(_ medium: StorageMediumType?, for root: URL) {
        guard status != .scanning && status != .paused, !isMovingToTrash else { return }
        let profile = storageDeviceProfile(for: root)
        guard profile.kind != .network else { return }
        var updatedOptions = options
        if let medium, medium != .unknown {
            updatedOptions.storageMediumOverrides[profile.identifier] = medium
        } else {
            updatedOptions.storageMediumOverrides.removeValue(forKey: profile.identifier)
        }
        updateOptions(updatedOptions)
    }

    func toggleRootProtection(_ root: URL) {
        guard status != .scanning && status != .paused, !isMovingToTrash else { return }
        let path = root.standardizedFileURL.path
        if protectedRootPaths.contains(path) {
            protectedRootPaths.remove(path)
        } else {
            protectedRootPaths.insert(path)
        }
        settingsStore.saveProtectedRootPaths(protectedRootPaths)
        if result != nil { selectDefaultCopies() }
        if folderComparisonResult != nil { selectDefaultFolderComparisonCopies() }
    }

    func updateWorkMode(_ mode: WorkMode) {
        guard status != .scanning && status != .paused, !isMovingToTrash, workMode != mode else { return }
        workMode = mode
        searchText = ""
    }

    func updateOptions(_ newOptions: ScanOptions) {
        options = newOptions
        do {
            try settingsStore.saveOptions(newOptions)
        } catch {
            recordDiagnostic(area: "设置保存", error: error)
        }
    }

    func updateKeepRule(_ rule: KeepRule) {
        keepRule = rule
        settingsStore.saveKeepRule(rule)
        guard !isMovingToTrash else { return }
        if result != nil { selectDefaultCopies() }
        if folderComparisonResult != nil { selectDefaultFolderComparisonCopies() }
    }

    func choosePreferredFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择优先保留文件夹"
        panel.prompt = "设为优先"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            preferredFolder = url.standardizedFileURL
            settingsStore.savePreferredFolder(url.standardizedFileURL)
            updateKeepRule(.preferredFolder)
        }
    }

    func clearPreferredFolder() {
        preferredFolder = nil
        settingsStore.savePreferredFolder(nil)
        if keepRule == .preferredFolder { updateKeepRule(.shortestPath) }
    }

    func chooseFolders() {
        guard status != .scanning && status != .paused, !isMovingToTrash else { return }
        let panel = NSOpenPanel()
        panel.title = "添加文件夹或移动硬盘"
        panel.prompt = "添加"
        panel.message = "新增位置会进入公共位置库，并默认参与重复扫描和文件夹对比。之后可在左侧取消某个功能的参与勾选。"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.resolvesAliases = true
        if panel.runModal() == .OK { addRoots(panel.urls) }
    }

    func addRoots(_ urls: [URL]) {
        guard status != .scanning && status != .paused, !isMovingToTrash else { return }
        var known = Set(roots.map(\.standardizedFileURL.path))
        var insertedNewRoot = false
        for url in urls.map(\.standardizedFileURL) where known.insert(url.path).inserted {
            roots.append(url)
            rootStorageProfiles[url.path] = StorageDeviceResolver.profile(for: url)
            selectedDuplicateRootPaths.insert(url.path)
            selectedFolderComparisonRootPaths.insert(url.path)
            insertedNewRoot = true
        }
        guard insertedNewRoot else { return }
        roots.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        invalidateAllResults()
    }

    func removeRoot(_ url: URL) {
        guard status != .scanning && status != .paused, !isMovingToTrash else { return }
        let path = url.standardizedFileURL.path
        roots.removeAll { $0.standardizedFileURL.path == path }
        selectedDuplicateRootPaths.remove(path)
        selectedFolderComparisonRootPaths.remove(path)
        protectedRootPaths.remove(path)
        rootStorageProfiles.removeValue(forKey: path)
        settingsStore.saveProtectedRootPaths(protectedRootPaths)
        invalidateAllResults()
    }

    func removeAllRoots() {
        guard status != .scanning && status != .paused, !isMovingToTrash else { return }
        roots.removeAll()
        selectedDuplicateRootPaths.removeAll()
        selectedFolderComparisonRootPaths.removeAll()
        protectedRootPaths.removeAll()
        rootStorageProfiles.removeAll()
        settingsStore.saveProtectedRootPaths(protectedRootPaths)
        invalidateAllResults()
    }

    func toggleRootParticipationForCurrentMode(_ root: URL) {
        guard status != .scanning && status != .paused, !isMovingToTrash else { return }
        let path = root.standardizedFileURL.path
        switch workMode {
        case .duplicateScan:
            if selectedDuplicateRootPaths.contains(path) {
                selectedDuplicateRootPaths.remove(path)
            } else {
                selectedDuplicateRootPaths.insert(path)
            }
        case .folderComparison:
            if selectedFolderComparisonRootPaths.contains(path) {
                selectedFolderComparisonRootPaths.remove(path)
            } else {
                selectedFolderComparisonRootPaths.insert(path)
            }
        }
        clearCurrentModeResult()
    }

    func selectAllRootsForCurrentMode() {
        guard status != .scanning && status != .paused, !isMovingToTrash else { return }
        let paths = Set(roots.map(\.standardizedFileURL.path))
        switch workMode {
        case .duplicateScan:
            guard selectedDuplicateRootPaths != paths else { return }
            selectedDuplicateRootPaths = paths
        case .folderComparison:
            guard selectedFolderComparisonRootPaths != paths else { return }
            selectedFolderComparisonRootPaths = paths
        }
        clearCurrentModeResult()
    }

    func clearRootSelectionForCurrentMode() {
        guard status != .scanning && status != .paused, !isMovingToTrash else { return }
        switch workMode {
        case .duplicateScan:
            guard !selectedDuplicateRootPaths.isEmpty else { return }
            selectedDuplicateRootPaths.removeAll()
        case .folderComparison:
            guard !selectedFolderComparisonRootPaths.isEmpty else { return }
            selectedFolderComparisonRootPaths.removeAll()
        }
        clearCurrentModeResult()
    }

    func startScan() {
        let selectedRoots = activeRoots(for: workMode)
        guard !selectedRoots.isEmpty,
              status != .scanning,
              status != .paused,
              !isMovingToTrash,
              scanSessionID == nil else { return }
        if workMode == .folderComparison, selectedRoots.count < 2 {
            notice = Notice(title: "需要更多位置", message: "文件夹对比模式至少需要勾选两个文件夹或磁盘。")
            return
        }
        clearCurrentModeResult()
        progress = ScanProgress(phase: .enumerating)
        status = .scanning
        scanStartedAt = Date()
        control = ScanControl()

        let selectedOptions = options
        let currentControl = control
        let selectedMode = workMode
        let sessionID = UUID()
        scanSessionID = sessionID

        scanTask = Task { [weak self] in
            guard let self else { return }
            let progressPipe = AsyncStream<ScanProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let progressConsumer = Task { @MainActor [weak self] in
                for await update in progressPipe.stream {
                    guard let self, self.scanSessionID == sessionID else { continue }
                    self.progress = update
                    // 最高约 12.5 FPS；扫描器再快也只保留最新一条，避免 MainActor Task 堆积。
                    try? await Task.sleep(nanoseconds: 80_000_000)
                }
            }
            do {
                switch selectedMode {
                case .duplicateScan:
                    let scanResult = try await scanCoordinator.scanDuplicates(
                        roots: selectedRoots,
                        control: currentControl,
                        options: selectedOptions,
                        cache: scanCache,
                        onProgress: { update in
                            progressPipe.continuation.yield(update)
                        }
                    )
                    progressPipe.continuation.finish()
                    await progressConsumer.value
                    guard !Task.isCancelled, scanSessionID == sessionID else { return }
                    let visibleResult = applyingIgnoredSimilarityMatches(to: scanResult)
                    result = visibleResult
                    status = .finished
                    scanStartedAt = nil
                    resultSection = .exact
                    selectDefaultCopies()
                    scanSessionID = nil
                    scanTask = nil
                    await recordHistory(visibleResult, roots: selectedRoots)
                case .folderComparison:
                    let comparisonResult = try await scanCoordinator.compareFolders(
                        roots: selectedRoots,
                        control: currentControl,
                        options: selectedOptions,
                        cache: scanCache,
                        onProgress: { update in
                            progressPipe.continuation.yield(update)
                        }
                    )
                    progressPipe.continuation.finish()
                    await progressConsumer.value
                    guard !Task.isCancelled, scanSessionID == sessionID else { return }
                    folderComparisonResult = comparisonResult
                    status = .finished
                    scanStartedAt = nil
                    folderComparisonSection = comparisonResult.folderGroups.isEmpty && !comparisonResult.fileGroups.isEmpty
                        ? .files
                        : .folders
                    scanSessionID = nil
                    scanTask = nil
                }
            } catch is CancellationError {
                progressPipe.continuation.finish()
                progressConsumer.cancel()
                guard scanSessionID == sessionID else { return }
                status = .ready
                scanStartedAt = nil
                progress = ScanProgress(phase: .enumerating)
                scanSessionID = nil
                scanTask = nil
            } catch {
                progressPipe.continuation.finish()
                progressConsumer.cancel()
                guard scanSessionID == sessionID else { return }
                status = .ready
                scanStartedAt = nil
                notice = Notice(title: "扫描未完成", message: error.localizedDescription)
                scanSessionID = nil
                scanTask = nil
            }
        }
    }

    func pauseOrResume() {
        switch status {
        case .scanning:
            status = .paused
            let currentControl = control
            Task { await currentControl.pause() }
        case .paused:
            status = .scanning
            let currentControl = control
            Task { await currentControl.resume() }
        default: break
        }
    }

    func cancelScan() {
        guard status == .scanning || status == .paused else { return }
        let task = scanTask
        let currentControl = control
        scanSessionID = nil
        scanTask = nil
        task?.cancel()
        Task { await currentControl.cancel() }
        status = .ready
        scanStartedAt = nil
        progress = ScanProgress(phase: .enumerating)
    }

    func toggleSelection(for file: ScannedFile, in group: DuplicateGroup) {
        guard canSelectForTrash(file.url) else {
            showProtectedLocationNotice()
            return
        }
        let groupIDs = Set(group.files.map(\.id))
        guard SelectionCoordinator.toggleItem(id: file.id, groupIDs: groupIDs, selection: &selectedForTrash) else {
            notice = Notice(title: "需要保留一个文件", message: "每组相同文件至少要保留一个，避免整组被移入废纸篓。")
            return
        }
    }

    func selectedDuplicateFileCount(in group: DuplicateGroup) -> Int {
        SelectionCoordinator.selectedCount(groupIDs: Set(group.files.map(\.id)), selection: selectedForTrash)
    }

    func areDefaultCopiesSelected(in group: DuplicateGroup) -> Bool {
        SelectionCoordinator.areDefaultsSelected(
            defaultIDs: defaultCopyIDs(in: group.files),
            selection: selectedForTrash
        )
    }

    func toggleDefaultCopies(in group: DuplicateGroup) {
        if areDefaultCopiesSelected(in: group) {
            clearDuplicateSelection(in: group)
        } else {
            selectDefaultCopies(in: group)
        }
    }

    func selectDefaultCopies(in group: DuplicateGroup) {
        let groupIDs = Set(group.files.map(\.id))
        SelectionCoordinator.replaceGroupSelection(
            groupIDs: groupIDs,
            defaultIDs: defaultCopyIDs(in: group.files),
            selection: &selectedForTrash
        )
    }

    func clearDuplicateSelection(in group: DuplicateGroup) {
        SelectionCoordinator.clearGroupSelection(groupIDs: Set(group.files.map(\.id)), selection: &selectedForTrash)
    }

    func toggleSelection(for file: ScannedFile, in group: SimilarFileGroup) {
        guard canSelectForTrash(file.url) else {
            showProtectedLocationNotice()
            return
        }
        let groupIDs = Set(group.files.map(\.id))
        guard SelectionCoordinator.toggleItem(id: file.id, groupIDs: groupIDs, selection: &selectedForTrash) else {
            notice = Notice(title: "需要保留一个文件", message: "每组相似媒体至少要保留一个，避免整组被移入废纸篓。")
            return
        }
    }

    func selectedSimilarFileCount(in group: SimilarFileGroup) -> Int {
        SelectionCoordinator.selectedCount(groupIDs: Set(group.files.map(\.id)), selection: selectedForTrash)
    }

    func areDefaultCopiesSelected(in group: SimilarFileGroup) -> Bool {
        let defaultCopyIDs = defaultCopyIDs(in: group.files)
        return SelectionCoordinator.areDefaultsSelected(defaultIDs: defaultCopyIDs, selection: selectedForTrash)
    }

    func toggleDefaultCopies(in group: SimilarFileGroup) {
        if areDefaultCopiesSelected(in: group) {
            clearDuplicateSelection(in: group)
        } else {
            selectDefaultCopies(in: group)
        }
    }

    func selectDefaultCopies(in group: SimilarFileGroup) {
        let groupIDs = Set(group.files.map(\.id))
        SelectionCoordinator.replaceGroupSelection(
            groupIDs: groupIDs,
            defaultIDs: defaultCopyIDs(in: group.files),
            selection: &selectedForTrash
        )
    }

    func clearDuplicateSelection(in group: SimilarFileGroup) {
        SelectionCoordinator.clearGroupSelection(groupIDs: Set(group.files.map(\.id)), selection: &selectedForTrash)
    }

    func toggleSelection(for member: SimilarFolderMember, in group: SimilarFolderGroup) {
        guard canSelectForTrash(member.url) else {
            showProtectedLocationNotice()
            return
        }
        let groupIDs = Set(group.members.map(\.id))
        guard SelectionCoordinator.toggleItem(id: member.id, groupIDs: groupIDs, selection: &selectedForTrash) else {
            notice = Notice(title: "需要保留一个文件夹", message: "每组相似文件夹至少要保留一个，避免整组被移入废纸篓。")
            return
        }
    }

    func selectedSimilarFolderCount(in group: SimilarFolderGroup) -> Int {
        SelectionCoordinator.selectedCount(groupIDs: Set(group.members.map(\.id)), selection: selectedForTrash)
    }

    func areDefaultCopiesSelected(in group: SimilarFolderGroup) -> Bool {
        let defaultCopyIDs = defaultCopyIDs(in: group.members)
        return SelectionCoordinator.areDefaultsSelected(defaultIDs: defaultCopyIDs, selection: selectedForTrash)
    }

    func toggleDefaultCopies(in group: SimilarFolderGroup) {
        if areDefaultCopiesSelected(in: group) {
            clearDuplicateSelection(in: group)
        } else {
            selectDefaultCopies(in: group)
        }
    }

    func selectDefaultCopies(in group: SimilarFolderGroup) {
        let groupIDs = Set(group.members.map(\.id))
        SelectionCoordinator.replaceGroupSelection(
            groupIDs: groupIDs,
            defaultIDs: defaultCopyIDs(in: group.members),
            selection: &selectedForTrash
        )
    }

    func clearDuplicateSelection(in group: SimilarFolderGroup) {
        SelectionCoordinator.clearGroupSelection(groupIDs: Set(group.members.map(\.id)), selection: &selectedForTrash)
    }

    func canSelectArchiveItem(_ item: ArchiveContentItem) -> Bool {
        guard let url = archiveTrashURL(for: item) else { return false }
        return canSelectForTrash(url)
    }

    func toggleSelection(for item: ArchiveContentItem, in group: ArchiveDuplicateGroup) {
        guard canSelectArchiveItem(item) else {
            notice = Notice(title: "无法直接清理", message: "这个压缩包条目没有可移动到废纸篓的外部文件或压缩包位置。")
            return
        }
        let groupIDs = Set(group.files.map(\.id))
        guard SelectionCoordinator.toggleItem(id: item.id, groupIDs: groupIDs, selection: &selectedForTrash) else {
            notice = Notice(title: "需要保留一个项目", message: "每组压缩包重复内容至少要保留一个，避免整组被移入废纸篓。")
            return
        }
    }

    func selectedArchiveItemCount(in group: ArchiveDuplicateGroup) -> Int {
        SelectionCoordinator.selectedCount(groupIDs: Set(group.files.map(\.id)), selection: selectedForTrash)
    }

    func areDefaultCopiesSelected(in group: ArchiveDuplicateGroup) -> Bool {
        let defaultCopyIDs = defaultCopyIDs(in: group.files)
        return SelectionCoordinator.areDefaultsSelected(defaultIDs: defaultCopyIDs, selection: selectedForTrash)
    }

    func toggleDefaultCopies(in group: ArchiveDuplicateGroup) {
        if areDefaultCopiesSelected(in: group) {
            clearDuplicateSelection(in: group)
        } else {
            selectDefaultCopies(in: group)
        }
    }

    func selectDefaultCopies(in group: ArchiveDuplicateGroup) {
        let groupIDs = Set(group.files.map(\.id))
        SelectionCoordinator.replaceGroupSelection(
            groupIDs: groupIDs,
            defaultIDs: defaultCopyIDs(in: group.files),
            selection: &selectedForTrash
        )
    }

    func clearDuplicateSelection(in group: ArchiveDuplicateGroup) {
        SelectionCoordinator.clearGroupSelection(groupIDs: Set(group.files.map(\.id)), selection: &selectedForTrash)
    }

    func toggleFolderComparisonSelection(for member: FolderComparisonMember, in group: FolderComparisonGroup) {
        guard canSelectForTrash(member.url) else {
            showProtectedLocationNotice()
            return
        }
        let groupIDs = Set(group.members.map(\.id))
        guard SelectionCoordinator.toggleItem(id: member.id, groupIDs: groupIDs, selection: &selectedFolderComparisonPaths) else {
            notice = Notice(title: "需要保留一个项目", message: "每组重复内容至少要保留一个文件或文件夹，避免整组被移入废纸篓。")
            return
        }
    }

    func selectDefaultFolderComparisonCopies() {
        guard let folderComparisonResult else { return }
        var selection = Set<String>()
        for group in folderComparisonResult.fileGroups + folderComparisonResult.folderGroups {
            selection.formUnion(defaultFolderComparisonIDs(in: group.members))
        }
        selectedFolderComparisonPaths = CleanupPlanFactory.safeFolderComparisonSelection(
            result: folderComparisonResult,
            preferredSelectedIDs: selection,
            protectedURLs: protectedRootURLs
        )
    }

    func selectDefaultCopies() {
        guard let result else { return }
        var selection = Set<String>()
        for group in result.groups {
            selection.formUnion(defaultCopyIDs(in: group.files))
        }
        for group in result.similarGroups {
            selection.formUnion(defaultCopyIDs(in: group.files))
        }
        for group in result.similarFolderGroups {
            selection.formUnion(defaultCopyIDs(in: group.members))
        }
        for group in result.archiveGroups {
            selection.formUnion(defaultCopyIDs(in: group.files))
        }
        selectedForTrash = CleanupPlanFactory.safeDuplicateScanSelection(
            result: result,
            preferredSelectedIDs: selection,
            protectedURLs: protectedRootURLs
        )
    }

    func clearSelection() {
        selectedForTrash.removeAll()
        selectedFolderComparisonPaths.removeAll()
    }

    func validateSelectionForTrash() -> Bool {
        do {
            _ = try makeCleanupPlan()
            return true
        } catch {
            notice = Notice(title: "当前勾选无法安全清理", message: error.localizedDescription)
            return false
        }
    }

    func moveSelectedToTrash() {
        guard !isMovingToTrash else { return }
        let plan: CleanupPlan
        do {
            plan = try makeCleanupPlan()
        } catch {
            notice = Notice(title: "当前勾选无法安全清理", message: error.localizedDescription)
            return
        }
        let urls = plan.targets
        let requestedItemCount = selectedCount
        let requestedBytes = selectedBytes
        let selectedMode = workMode
        let modeName = selectedMode.rawValue
        let keepRuleName = keepRule.rawValue

        isMovingToTrash = true
        Task { [weak self] in
            guard let self else { return }
            let trashResult = await trashService.moveToTrash(urls: urls)
            isMovingToTrash = false
            let record = TrashHistoryRecord(
                workMode: modeName,
                requestedItemCount: requestedItemCount,
                movedItemCount: trashResult.trashedPaths.count,
                failedItemCount: trashResult.failures.count,
                nominalSize: requestedBytes,
                keepRule: keepRuleName,
                paths: urls.map(\.path)
            )
            do {
                try await trashHistoryStore.append(record)
            } catch {
                recordDiagnostic(area: "清理记录保存", error: error)
            }
            await reloadTrashHistory()
            switch selectedMode {
            case .duplicateScan:
                applyDuplicateTrashResult(trashResult)
            case .folderComparison:
                applyFolderComparisonTrashResult(trashResult)
            }
            if trashResult.failures.isEmpty {
                notice = Notice(title: "已移入废纸篓", message: "已将 \(trashResult.trashedPaths.count) 个项目移入废纸篓。需要时可在 Finder 中恢复。")
            } else {
                let failure = trashResult.failures[0]
                notice = Notice(
                    title: "部分文件未能处理",
                    message: "已移动 \(trashResult.trashedPaths.count) 个文件，失败 \(trashResult.failures.count) 个。\n\n\(failure.path)\n\(failure.message)"
                )
            }
        }
    }

    func revealInFinder(_ file: ScannedFile) {
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func revealArchiveItem(_ item: ArchiveContentItem) {
        if let fileURL = item.fileURL {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
            return
        }
        if let archiveURL = item.archiveURL {
            NSWorkspace.shared.activateFileViewerSelecting([archiveURL])
        }
    }

    func issues(for file: ScannedFile) -> [ScanIssue] {
        issues(forPath: file.url.path)
    }

    func issues(for member: FolderComparisonMember) -> [ScanIssue] {
        issues(forPath: member.url.path)
    }

    func issues(for member: SimilarFolderMember) -> [ScanIssue] {
        issues(forPath: member.url.path)
    }

    func issues(for item: ArchiveContentItem) -> [ScanIssue] {
        if let fileURL = item.fileURL {
            return issues(forPath: fileURL.path)
        }
        if let archiveURL = item.archiveURL {
            return issues(forPath: archiveURL.path)
        }
        return issues(forPath: item.location)
    }

    func exportReport() {
        let panel = NSSavePanel()
        panel.title = "导出扫描报告"
        panel.nameFieldStringValue = "是否一样-扫描报告.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let csv: String
            switch workMode {
            case .duplicateScan:
                guard let result else { return }
                csv = ReportExporter.scanCSV(result, sensitivity: options.sensitivity)
            case .folderComparison:
                guard let folderComparisonResult else { return }
                csv = ReportExporter.folderComparisonCSV(folderComparisonResult)
            }
            try csv.data(using: .utf8)?.write(to: url, options: .atomic)
            notice = Notice(title: "报告已导出", message: url.path)
        } catch {
            notice = Notice(title: "导出失败", message: error.localizedDescription)
        }
    }

    func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.title = "导出本地诊断信息"
        panel.nameFieldStringValue = "是否一样-诊断信息.txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "未知"
        let activeIssues: [ScanIssue] = {
            switch workMode {
            case .duplicateScan: return result?.issues ?? []
            case .folderComparison: return folderComparisonResult?.issues ?? []
            }
        }()
        let text = ReportExporter.diagnosticsText(
            version: version,
            build: build,
            workMode: workMode.rawValue,
            status: String(describing: status),
            rootCount: roots.count,
            currentModeSelectedRootCount: currentModeSelectedRootCount,
            options: options,
            keepRule: keepRule,
            cacheHits: result?.cacheHits ?? folderComparisonResult?.cacheHits ?? 0,
            issues: activeIssues,
            historyCount: historyRecords.count,
            trashHistoryCount: trashHistoryRecords.count,
            roots: roots,
            diagnosticEvents: diagnosticEvents
        )

        do {
            try text.data(using: .utf8)?.write(to: url, options: .atomic)
            notice = Notice(title: "诊断信息已导出", message: url.path)
        } catch {
            notice = Notice(title: "诊断信息导出失败", message: error.localizedDescription)
        }
    }

    func exportSelectedTrashList() {
        let urls: [URL]
        do {
            urls = try makeCleanupPlan().targets
        } catch {
            notice = Notice(title: "无法导出当前清理清单", message: error.localizedDescription)
            return
        }

        let panel = NSSavePanel()
        panel.title = "导出本次清理清单"
        panel.nameFieldStringValue = "是否一样-本次清理清单.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let rows = ReportExporter.selectedTrashCSV(
            urls: urls,
            workMode: workMode.rawValue,
            keepRule: keepRule.rawValue
        )
        do {
            try rows.data(using: .utf8)?.write(to: url, options: .atomic)
            notice = Notice(title: "清理清单已导出", message: url.path)
        } catch {
            notice = Notice(title: "清理清单导出失败", message: error.localizedDescription)
        }
    }

    func markAsNotDuplicate(_ group: SimilarFileGroup) {
        persistIgnoredSimilarityMatch(
            group.matchIdentifier,
            message: "这组\(group.kind.rawValue)已从结果中隐藏；以后内容特征不变时也不会再次显示。"
        )
    }

    func markAsNotDuplicate(_ group: SimilarFolderGroup) {
        persistIgnoredSimilarityMatch(
            group.matchIdentifier,
            message: "这组相似文件夹已从结果中隐藏；以后文件夹身份不变时也不会再次显示。"
        )
    }

    func clearIgnoredSimilarityMatches() {
        do {
            try similarityIgnoreStore.clear()
            ignoredSimilarityMatchIdentifiers.removeAll()
            notice = Notice(title: "忽略记录已清除", message: "下次重新扫描时，之前隐藏的相似候选会重新显示。")
        } catch {
            notice = Notice(title: "无法清除忽略记录", message: error.localizedDescription)
        }
    }

    func clearCache() {
        Task { [weak self] in
            do {
                try await self?.scanCache.clear()
                self?.notice = Notice(title: "缓存已清除", message: "下次扫描将重新计算文件特征。")
            } catch {
                self?.notice = Notice(title: "缓存清除失败", message: error.localizedDescription)
            }
        }
    }

    func clearHistory() {
        Task { [weak self] in
            do {
                try await self?.historyStore.clear()
                self?.historyRecords = []
            } catch {
                self?.notice = Notice(title: "历史记录清除失败", message: error.localizedDescription)
            }
        }
    }

    func clearTrashHistory() {
        Task { [weak self] in
            do {
                try await self?.trashHistoryStore.clear()
                self?.trashHistoryRecords = []
            } catch {
                self?.notice = Notice(title: "清理记录清除失败", message: error.localizedDescription)
            }
        }
    }

    private func recordDiagnostic(area: String, error: Error) {
        diagnostics.record(area: area, error: error)
        diagnosticEvents = diagnostics.events
    }

    private func recordDiagnostic(area: String, message: String) {
        diagnostics.record(area: area, message: message)
        diagnosticEvents = diagnostics.events
    }

    private func issues(forPath path: String) -> [ScanIssue] {
        switch workMode {
        case .duplicateScan:
            return duplicateIssueLookup.issues(affecting: path)
        case .folderComparison:
            return folderComparisonIssueLookup.issues(affecting: path)
        }
    }

    private func selectedRootPaths(for mode: WorkMode) -> Set<String> {
        switch mode {
        case .duplicateScan:
            return selectedDuplicateRootPaths
        case .folderComparison:
            return selectedFolderComparisonRootPaths
        }
    }

    private func activeRoots(for mode: WorkMode) -> [URL] {
        let selectedPaths = selectedRootPaths(for: mode)
        return roots.filter { selectedPaths.contains($0.standardizedFileURL.path) }
    }

    private var protectedRootURLs: [URL] {
        protectedRootPaths.map { URL(fileURLWithPath: $0).standardizedFileURL }
    }

    private func isInsideProtectedRoot(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return protectedRootPaths.contains { protectedPath in
            path == protectedPath || path.hasPrefix(protectedPath.hasSuffix("/") ? protectedPath : protectedPath + "/")
        }
    }

    private func showProtectedLocationNotice() {
        notice = Notice(
            title: "这是受保护位置",
            message: "受保护位置会正常参与扫描和对比，但其中的文件与文件夹不能选择移入废纸篓。"
        )
    }

    private func persistIgnoredSimilarityMatch(_ identifier: String, message: String) {
        ignoredSimilarityMatchIdentifiers.insert(identifier)
        do {
            try similarityIgnoreStore.save(ignoredSimilarityMatchIdentifiers)
            if let result {
                self.result = applyingIgnoredSimilarityMatches(to: result)
                selectedForTrash.formIntersection(Set(duplicateTrashCandidates.map(\.id)))
            }
            notice = Notice(title: "已记住这次判断", message: message)
        } catch {
            ignoredSimilarityMatchIdentifiers.remove(identifier)
            notice = Notice(title: "无法保存忽略记录", message: error.localizedDescription)
        }
    }

    private func applyingIgnoredSimilarityMatches(to source: ScanResult) -> ScanResult {
        ScanResult(
            groups: source.groups,
            similarGroups: source.similarGroups.filter {
                !ignoredSimilarityMatchIdentifiers.contains($0.matchIdentifier)
            },
            similarFolderGroups: source.similarFolderGroups.filter {
                !ignoredSimilarityMatchIdentifiers.contains($0.matchIdentifier)
            },
            archiveGroups: source.archiveGroups,
            totalFiles: source.totalFiles,
            candidateFiles: source.candidateFiles,
            analyzedArchiveCount: source.analyzedArchiveCount,
            cacheHits: source.cacheHits,
            issues: source.issues
        )
    }

    private func invalidateAllResults() {
        if result != nil || folderComparisonResult != nil {
            result = nil
            folderComparisonResult = nil
            clearSelection()
            status = .ready
        }
    }

    private func clearCurrentModeResult() {
        switch workMode {
        case .duplicateScan:
            result = nil
            selectedForTrash.removeAll()
        case .folderComparison:
            folderComparisonResult = nil
            selectedFolderComparisonPaths.removeAll()
        }
    }

    private func duplicateTrashCandidates(from result: ScanResult) -> [DuplicateTrashCandidate] {
        var candidates: [String: DuplicateTrashCandidate] = [:]

        func insert(_ candidate: DuplicateTrashCandidate) {
            candidates[candidate.id] = candidate
        }

        for file in result.groups.flatMap(\.files) {
            if canSelectForTrash(file.url) {
                insert(DuplicateTrashCandidate(id: file.id, url: file.url, size: file.size))
            }
        }
        for file in result.similarGroups.flatMap(\.files) {
            if canSelectForTrash(file.url) {
                insert(DuplicateTrashCandidate(id: file.id, url: file.url, size: file.size))
            }
        }
        for member in result.similarFolderGroups.flatMap(\.members) {
            if canSelectForTrash(member.url) {
                insert(DuplicateTrashCandidate(id: member.id, url: member.url, size: member.totalSize))
            }
        }
        for item in result.archiveGroups.flatMap(\.files) {
            if let url = archiveTrashURL(for: item), canSelectForTrash(url) {
                insert(DuplicateTrashCandidate(id: item.id, url: url, size: item.size))
            }
        }

        return Array(candidates.values)
    }

    private var selectedTrashURLs: [URL] {
        (try? makeCleanupPlan().targets) ?? []
    }

    private func makeCleanupPlan() throws -> CleanupPlan {
        switch workMode {
        case .duplicateScan:
            guard let result else { throw CleanupPlanningError.noTargets }
            return try CleanupPlanFactory.duplicateScanPlan(
                result: result,
                selectedIDs: selectedForTrash,
                protectedURLs: protectedRootURLs
            )

        case .folderComparison:
            guard let folderComparisonResult else { throw CleanupPlanningError.noTargets }
            return try CleanupPlanFactory.folderComparisonPlan(
                result: folderComparisonResult,
                selectedIDs: selectedFolderComparisonPaths,
                protectedURLs: protectedRootURLs
            )
        }
    }

    private func defaultCopyIDs(in files: [ScannedFile]) -> Set<String> {
        guard let kept = fileToKeep(in: files) else { return [] }
        return Set(files.filter { $0.id != kept.id && canSelectForTrash($0.url) }.map(\.id))
    }

    private func defaultCopyIDs(in members: [SimilarFolderMember]) -> Set<String> {
        guard let kept = folderToKeep(in: members) else { return [] }
        return Set(members.filter { $0.id != kept.id && canSelectForTrash($0.url) }.map(\.id))
    }

    private func defaultCopyIDs(in items: [ArchiveContentItem]) -> Set<String> {
        guard let kept = archiveItemToKeep(in: items) else { return [] }
        return Set(items.filter { $0.id != kept.id && canSelectArchiveItem($0) }.map(\.id))
    }

    private func defaultFolderComparisonIDs(in members: [FolderComparisonMember]) -> Set<String> {
        guard let kept = folderComparisonMemberToKeep(in: members) else { return [] }
        return Set(members.filter { $0.id != kept.id && canSelectForTrash($0.url) }.map(\.id))
    }

    private func fileToKeep(in group: DuplicateGroup) -> ScannedFile? {
        fileToKeep(in: group.files)
    }

    private func fileToKeep(in files: [ScannedFile]) -> ScannedFile? {
        let protected = files.filter { isInsideProtectedRoot($0.url) }
        return SelectionCoordinator.itemToKeep(
            in: protected.isEmpty ? files : protected,
            keepRule: keepRule,
            preferredFolder: preferredFolder,
            path: { $0.url.path },
            modificationDate: { $0.modificationDate }
        )
    }

    private func folderToKeep(in members: [SimilarFolderMember]) -> SimilarFolderMember? {
        let protected = members.filter { isInsideProtectedRoot($0.url) }
        return SelectionCoordinator.itemToKeep(
            in: protected.isEmpty ? members : protected,
            keepRule: keepRule == .preferredFolder ? .preferredFolder : .shortestPath,
            preferredFolder: preferredFolder,
            path: { $0.url.path },
            modificationDate: { _ in nil }
        )
    }

    private func archiveItemToKeep(in items: [ArchiveContentItem]) -> ArchiveContentItem? {
        if let nonDeletable = items.first(where: { archiveTrashURL(for: $0) == nil }) {
            return nonDeletable
        }
        let protected = items.filter { item in
            archiveTrashURL(for: item).map(isInsideProtectedRoot) ?? false
        }
        if let kept = protected.min(by: { ($0.location.count, $0.location) < ($1.location.count, $1.location) }) {
            return kept
        }
        if case .preferredFolder = keepRule,
           let preferredPath = preferredFolder?.standardizedFileURL.path {
            let preferred = items.filter { item in
                guard let url = archiveTrashURL(for: item) else { return false }
                return url.path == preferredPath || url.path.hasPrefix(preferredPath + "/")
            }
            if let shortest = preferred.min(by: { $0.location.count < $1.location.count }) { return shortest }
        }
        return items.min { ($0.location.count, $0.location) < ($1.location.count, $1.location) }
    }

    private func folderComparisonMemberToKeep(in members: [FolderComparisonMember]) -> FolderComparisonMember? {
        let protected = members.filter { isInsideProtectedRoot($0.url) }
        return SelectionCoordinator.itemToKeep(
            in: protected.isEmpty ? members : protected,
            keepRule: keepRule,
            preferredFolder: preferredFolder,
            path: { $0.url.path },
            modificationDate: { $0.modificationDate }
        )
    }

    private func archiveTrashURL(for item: ArchiveContentItem) -> URL? {
        item.fileURL ?? item.archiveURL
    }

    private func applyDuplicateTrashResult(_ trashResult: TrashResult) {
        guard let oldResult = result else { return }
        func isRemoved(_ path: String) -> Bool {
            trashResult.trashedPaths.contains { trashedPath in
                path == trashedPath || path.hasPrefix(trashedPath + "/")
            }
        }
        func isRemoved(_ file: ScannedFile) -> Bool {
            isRemoved(file.url.path)
        }
        func isRemoved(_ member: SimilarFolderMember) -> Bool {
            isRemoved(member.url.path)
        }
        func isRemoved(_ item: ArchiveContentItem) -> Bool {
            if let fileURL = item.fileURL, isRemoved(fileURL.path) { return true }
            if let archiveURL = item.archiveURL, isRemoved(archiveURL.path) { return true }
            return false
        }

        let updatedGroups = oldResult.groups.compactMap { group -> DuplicateGroup? in
            let remaining = group.files.filter { !isRemoved($0) }
            guard remaining.count > 1 else { return nil }
            return DuplicateGroup(id: group.id, contentHash: group.contentHash, files: remaining)
        }
        let updatedSimilarGroups = oldResult.similarGroups.compactMap { group -> SimilarFileGroup? in
            let remaining = group.files.filter { !isRemoved($0) }
            guard remaining.count > 1 else { return nil }
            return SimilarFileGroup(
                id: group.id,
                matchIdentifier: group.matchIdentifier,
                kind: group.kind,
                files: remaining,
                similarityScore: group.similarityScore,
                evidence: group.evidence
            )
        }
        let updatedSimilarFolderGroups = oldResult.similarFolderGroups.compactMap { group -> SimilarFolderGroup? in
            let remaining = group.members.filter { !isRemoved($0) }
            guard remaining.count > 1 else { return nil }
            return SimilarFolderGroup(
                id: group.id,
                matchIdentifier: group.matchIdentifier,
                normalizedName: group.normalizedName,
                members: remaining,
                similarityScore: group.similarityScore
            )
        }
        let updatedArchiveGroups = oldResult.archiveGroups.compactMap { group -> ArchiveDuplicateGroup? in
            let remaining = group.files.filter { !isRemoved($0) }
            guard remaining.count > 1 else { return nil }
            return ArchiveDuplicateGroup(id: group.id, files: remaining)
        }
        result = ScanResult(
            groups: updatedGroups,
            similarGroups: updatedSimilarGroups,
            similarFolderGroups: updatedSimilarFolderGroups,
            archiveGroups: updatedArchiveGroups,
            totalFiles: max(0, oldResult.totalFiles - trashResult.trashedPaths.count),
            candidateFiles: oldResult.candidateFiles,
            analyzedArchiveCount: oldResult.analyzedArchiveCount,
            cacheHits: oldResult.cacheHits,
            issues: oldResult.issues
        )
        selectedForTrash.formIntersection(Set(duplicateTrashCandidates.map(\.id)))
    }

    private func applyFolderComparisonTrashResult(_ trashResult: TrashResult) {
        guard let oldResult = folderComparisonResult else { return }

        func isRemoved(_ member: FolderComparisonMember) -> Bool {
            trashResult.trashedPaths.contains { trashedPath in
                member.url.path == trashedPath || member.url.path.hasPrefix(trashedPath + "/")
            }
        }

        func remainingGroups(_ groups: [FolderComparisonGroup]) -> [FolderComparisonGroup] {
            groups.compactMap { group in
                let remaining = group.members.filter { !isRemoved($0) }
                guard remaining.count > 1, Set(remaining.map(\.rootURL.path)).count >= 2 else { return nil }
                return FolderComparisonGroup(
                    id: group.id,
                    kind: group.kind,
                    contentSignature: group.contentSignature,
                    members: remaining
                )
            }
        }

        folderComparisonResult = FolderComparisonResult(
            fileGroups: remainingGroups(oldResult.fileGroups),
            folderGroups: remainingGroups(oldResult.folderGroups),
            totalFiles: oldResult.totalFiles,
            totalFolders: oldResult.totalFolders,
            comparedRoots: oldResult.comparedRoots,
            cacheHits: oldResult.cacheHits,
            issues: oldResult.issues
        )
        selectedFolderComparisonPaths.subtract(trashResult.trashedPaths)
        selectedFolderComparisonPaths = selectedFolderComparisonPaths.filter { path in
            !trashResult.trashedPaths.contains { trashedPath in
                path == trashedPath || path.hasPrefix(trashedPath + "/")
            }
        }
    }

    private func recordHistory(_ result: ScanResult, roots: [URL]) async {
        let record = ScanHistoryRecord(
            roots: roots.map(\.path),
            totalFiles: result.totalFiles,
            exactGroupCount: result.groups.count,
            similarGroupCount: result.similarGroups.count,
            archiveGroupCount: result.archiveGroups.count,
            nominalReclaimableSize: result.nominalReclaimableSize
        )
        do {
            try await historyStore.append(record)
        } catch {
            recordDiagnostic(area: "扫描历史保存", error: error)
        }
        await reloadHistory()
    }

    private func reloadHistory() async {
        historyRecords = await historyStore.all()
    }

    private func reloadTrashHistory() async {
        trashHistoryRecords = await trashHistoryStore.all()
    }
}
