import AppKit
import CoreGraphics
import CryptoKit
import ImageIO
import SwiftData
import UniformTypeIdentifiers

@MainActor
@Observable
final class ClipboardMonitor {
    private var pollTimer: DispatchSourceTimer?
    private var coalesceTask: Task<Void, Never>?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var processObservers: [NSObjectProtocol] = []
    private var lastChangeCount: Int = 0
    private var lastCaptureDate: Date = .distantPast
    private var lastRetentionCheckDate: Date = .distantPast
    private var isPausedForSleepOrLock = false
    private let classifier = ContentTypeClassifier()
    private var modelContext: ModelContext?
    private var excludedBundleIds: Set<String> = []
    private var shouldSkipNextChange: Bool = false

    private static let retentionCheckInterval: TimeInterval = 30 * 60

    var isMonitoring: Bool = false
    /// Called with every copy Clipbara records, including one that matched a
    /// clip copied moments earlier. The Clip Queue collects from here.
    @ObservationIgnored var onCapture: ((ClipboardItem) -> Void)?
    var latestItems: [ClipboardItem] = []
    var historyLimit: Int {
        get { UserDefaults.standard.object(forKey: "historyLimit") as? Int ?? 500 }
        set { UserDefaults.standard.set(newValue, forKey: "historyLimit") }
    }

    func start(modelContext: ModelContext) {
        self.modelContext = modelContext
        lastChangeCount = NSPasteboard.general.changeCount
        loadExcludedApps()
        HistoryRetention.deleteExpired(in: modelContext)
        lastRetentionCheckDate = Date()
        isPausedForSleepOrLock = false
        isMonitoring = true

        installSystemObservers()
        scheduleNextPoll()

        // Deferred startup maintenance: prune orphaned blobs without blocking launch.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            self?.pruneOrphanedBlobs()
        }
    }

    func stop() {
        cancelTimer()
        coalesceTask?.cancel()
        coalesceTask = nil
        removeSystemObservers()
        isMonitoring = false
    }

    func toggle() {
        if isMonitoring { stop() } else if let ctx = modelContext { start(modelContext: ctx) }
    }

    /// Event-driven immediate check (e.g., right before opening the history panel)
    /// so a just-copied item is always visible even during low-power idle polling.
    func pollImmediatelyIfNeeded() {
        guard isMonitoring else { return }
        poll()
        scheduleNextPoll()
    }

    func refreshLatestItems() {
        guard let modelContext else { return }
        let descriptor = FetchDescriptor<ClipboardItem>(
            sortBy: [SortDescriptor(\.copiedAt, order: .reverse)]
        )
        var limited = descriptor
        limited.fetchLimit = 5
        latestItems = (try? modelContext.fetch(limited)) ?? []
    }

    // MARK: - Event-Driven & Adaptive Scheduling

    private func installSystemObservers() {
        guard workspaceObservers.isEmpty else { return }
        let ws = NSWorkspace.shared.notificationCenter

        // App switch: most copy-paste workflows switch apps immediately after ⌘C.
        workspaceObservers.append(
            ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.triggerCoalescedPoll()
                }
            }
        )

        // Pause polling completely during display sleep, system sleep, or screen lock (0 wakeups).
        let sleepNames: [NSNotification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ]
        for name in sleepNames {
            workspaceObservers.append(
                ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.setPausedForSleepOrLock(true)
                    }
                }
            )
        }

        // Resume + immediate poll when waking or unlocking.
        let wakeNames: [NSNotification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ]
        for name in wakeNames {
            workspaceObservers.append(
                ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.setPausedForSleepOrLock(false)
                    }
                }
            )
        }

        // Adapt immediately when Low Power Mode or thermal state changes.
        let nc = NotificationCenter.default
        processObservers.append(
            nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scheduleNextPoll()
                }
            }
        )
        processObservers.append(
            nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scheduleNextPoll()
                }
            }
        )
    }

    private func removeSystemObservers() {
        let ws = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers { ws.removeObserver(observer) }
        workspaceObservers.removeAll()

        let nc = NotificationCenter.default
        for observer in processObservers { nc.removeObserver(observer) }
        processObservers.removeAll()
    }

    private func setPausedForSleepOrLock(_ paused: Bool) {
        guard isPausedForSleepOrLock != paused else { return }
        isPausedForSleepOrLock = paused
        if paused {
            cancelTimer()
        } else if isMonitoring {
            poll()
            scheduleNextPoll()
        }
    }

    private func triggerCoalescedPoll() {
        guard isMonitoring, !isPausedForSleepOrLock else { return }
        coalesceTask?.cancel()
        coalesceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, let self, self.isMonitoring else { return }
            self.poll()
            self.scheduleNextPoll()
        }
    }

    private func scheduleNextPoll() {
        cancelTimer()
        guard isMonitoring else { return }

        let now = Date()
        let idleSeconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .null)
        let input = PollingPolicy.Input(
            idleSeconds: max(0, idleSeconds),
            secondsSinceLastCapture: max(0, now.timeIntervalSince(lastCaptureDate)),
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalState: ProcessInfo.processInfo.thermalState,
            isPausedForSleepOrLock: isPausedForSleepOrLock
        )

        guard let schedule = PollingPolicy.schedule(for: input) else { return }

        let timer = DispatchSource.makeTimerSource(queue: .main)
        let intervalNs = Int(schedule.interval * 1_000_000_000)
        let leewayNs = Int(schedule.leeway * 1_000_000_000)
        timer.schedule(
            deadline: .now() + .nanoseconds(intervalNs),
            repeating: .never,
            leeway: .nanoseconds(leewayNs)
        )
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isMonitoring else { return }
                self.poll()
                self.scheduleNextPoll()
            }
        }
        timer.resume()
        pollTimer = timer
    }

    private func cancelTimer() {
        pollTimer?.cancel()
        pollTimer = nil
    }

    // MARK: - Capture

    private func poll() {
        let pasteboard = NSPasteboard.general
        let currentCount = pasteboard.changeCount

        guard currentCount != lastChangeCount else { return }
        lastChangeCount = currentCount

        if shouldSkipNextChange {
            shouldSkipNextChange = false
            return
        }

        // Check excluded apps
        if let frontApp = NSWorkspace.shared.frontmostApplication,
           let bundleId = frontApp.bundleIdentifier,
           excludedBundleIds.contains(bundleId) {
            return
        }

        guard let content = classifier.classify(pasteboard) else { return }

        let hash = SHA256.hash(data: content.rawData)
            .compactMap { String(format: "%02x", $0) }
            .joined()

        lastCaptureDate = Date()

        // Duplicate check within last 10 seconds
        if let recent = recentDuplicate(hash: hash) {
            onCapture?(recent)
            return
        }

        let sourceApp = NSWorkspace.shared.frontmostApplication
        let payloadByteCount = content.rawData.count

        // Generate thumbnail for images via ImageIO (never decodes full 4K bitmap into RAM).
        let thumbnailData: Data? = content.contentType == .image
            ? Self.generateThumbnail(from: content.rawData)
            : nil

        let item = ClipboardItem(
            contentType: content.contentType,
            rawData: Data(),
            textContent: content.textContent,
            thumbnailData: thumbnailData,
            sourceAppName: sourceApp?.localizedName,
            sourceAppBundleId: sourceApp?.bundleIdentifier,
            contentHash: hash,
            rawDataByteCount: payloadByteCount
        )

        // Blob offloading: large payloads go to disk so SwiftData stays lightweight.
        if payloadByteCount >= BlobStore.offloadThreshold,
           let fileName = BlobStore.save(content.rawData, id: item.id) {
            item.blobFileName = fileName
            item.rawData = Data()
        } else {
            item.rawData = content.rawData
        }

        modelContext?.insert(item)
        try? modelContext?.save()
        cleanupOldItems()

        if let modelContext, Date().timeIntervalSince(lastRetentionCheckDate) >= Self.retentionCheckInterval {
            HistoryRetention.deleteExpired(in: modelContext)
            lastRetentionCheckDate = Date()
        }

        refreshLatestItems()
        onCapture?(item)
    }

    /// 히스토리 제한 초과 시 오래된 아이템 삭제 (isPinned 아이템 보존)
    private func cleanupOldItems() {
        guard let modelContext, historyLimit > 0 else { return }

        let countDescriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { !$0.isPinned }
        )
        let unpinnedCount = (try? modelContext.fetchCount(countDescriptor)) ?? 0

        guard unpinnedCount > historyLimit else { return }

        let deleteCount = unpinnedCount - historyLimit
        var fetchDescriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { !$0.isPinned },
            sortBy: [SortDescriptor(\.copiedAt, order: .forward)]
        )
        fetchDescriptor.fetchLimit = deleteCount

        guard let itemsToDelete = try? modelContext.fetch(fetchDescriptor) else { return }

        for item in itemsToDelete {
            // 연관 PinboardEntry 제거
            let itemId = item.id
            let entryDescriptor = FetchDescriptor<PinboardEntry>(
                predicate: #Predicate { $0.clipboardItem?.id == itemId }
            )
            if let entries = try? modelContext.fetch(entryDescriptor) {
                for entry in entries {
                    modelContext.delete(entry)
                }
            }
            BlobStore.delete(fileName: item.blobFileName)
            modelContext.delete(item)
        }
        try? modelContext.save()
    }

    private func pruneOrphanedBlobs() {
        guard let modelContext else { return }
        let items = (try? modelContext.fetch(FetchDescriptor<ClipboardItem>())) ?? []
        let activeFiles = Set(items.compactMap(\.blobFileName))
        Task.detached(priority: .utility) {
            BlobStore.pruneOrphans(keeping: activeFiles)
        }
    }

    private func recentDuplicate(hash: String) -> ClipboardItem? {
        guard let modelContext else { return nil }
        let tenSecondsAgo = Date().addingTimeInterval(-10)
        let predicate = #Predicate<ClipboardItem> { item in
            item.contentHash == hash && item.copiedAt > tenSecondsAgo
        }
        var descriptor = FetchDescriptor<ClipboardItem>(predicate: predicate)
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }

    /// Generates a 320px thumbnail directly via ImageIO without decoding the full
    /// uncompressed bitmap into RAM (replaces deprecated `NSImage.lockFocus()`).
    private static func generateThumbnail(from data: Data) -> Data? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 320,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return output as Data
    }

    func skipNextChange() {
        shouldSkipNextChange = true
    }

    func loadExcludedApps() {
        guard let modelContext else { return }
        let descriptor = FetchDescriptor<ExcludedApp>()
        let apps = (try? modelContext.fetch(descriptor)) ?? []
        excludedBundleIds = Set(apps.map(\.bundleId))
    }
}
