import AppKit
import Carbon
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let toggleHistoryPanel = Self(
        "toggleHistoryPanel",
        initial: .init(.v, modifiers: [.shift, .command])
    )
    /// No default: users pick one in the welcome tour or Settings.
    static let toggleClipQueue = Self("toggleClipQueue")
    static let clearHistory = Self(
        "clearHistory",
        initial: .init(.delete, modifiers: [.shift, .command])
    )
}

/// Self-heals Carbon global hotkeys after macOS events that can silently
/// invalidate or desynchronize `RegisterEventHotKey`:
/// - Input source / IME switches (e.g. Chinese Pinyin / Rime / Sogou ↔ ABC)
/// - System sleep/wake and display wake
/// - Screen lock/unlock and Secure Event Input sessions
/// - Display configuration changes
///
/// Purely notification-driven (zero background polling / zero idle CPU).
@MainActor
final class HotkeyHealthMonitor {
    private let monitoredNames: [KeyboardShortcuts.Name] = [
        .toggleHistoryPanel,
        .toggleClipQueue,
        .clearHistory,
    ]
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var defaultObservers: [NSObjectProtocol] = []
    private var refreshTask: Task<Void, Never>?
    private var isMenuTracking = false
    private var pendingRebindAfterMenu = false

    func start() {
        guard workspaceObservers.isEmpty else { return }

        let ws = NSWorkspace.shared.notificationCenter
        let wsNames: [NSNotification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ]
        for name in wsNames {
            workspaceObservers.append(
                ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.scheduleRebind(delayMilliseconds: 400)
                    }
                }
            )
        }

        let dnc = DistributedNotificationCenter.default()
        let distributedNames: [NSNotification.Name] = [
            NSNotification.Name("com.apple.screenIsUnlocked"),
            NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
        ]
        for name in distributedNames {
            distributedObservers.append(
                dnc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.scheduleRebind(delayMilliseconds: 350)
                    }
                }
            )
        }

        let nc = NotificationCenter.default
        defaultObservers.append(
            nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scheduleRebind(delayMilliseconds: 400)
                }
            }
        )
        defaultObservers.append(
            nc.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isMenuTracking = true
                }
            }
        )
        defaultObservers.append(
            nc.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isMenuTracking = false
                    if self.pendingRebindAfterMenu {
                        self.pendingRebindAfterMenu = false
                        self.scheduleRebind(delayMilliseconds: 150)
                    }
                }
            }
        )
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
        isMenuTracking = false
        pendingRebindAfterMenu = false

        let ws = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers { ws.removeObserver(observer) }
        workspaceObservers.removeAll()

        let dnc = DistributedNotificationCenter.default()
        for observer in distributedObservers { dnc.removeObserver(observer) }
        distributedObservers.removeAll()

        let nc = NotificationCenter.default
        for observer in defaultObservers { nc.removeObserver(observer) }
        defaultObservers.removeAll()
    }

    /// Forces `KeyboardShortcuts` to unregister and cleanly re-register its
    /// Carbon `EventHotKeyRef`s for the active keyboard layout & session.
    /// Defers rebinding while an NSMenu is tracking so it never races with
    /// KeyboardShortcuts' menu-open hotkey mode.
    private func scheduleRebind(delayMilliseconds: Int) {
        if isMenuTracking {
            pendingRebindAfterMenu = true
            return
        }
        refreshTask?.cancel()
        refreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMilliseconds))
            guard !Task.isCancelled, let self else { return }
            if self.isMenuTracking {
                self.pendingRebindAfterMenu = true
                return
            }
            let active = self.monitoredNames.filter { KeyboardShortcuts.getShortcut(for: $0) != nil }
            guard !active.isEmpty else { return }
            KeyboardShortcuts.disable(active)
            KeyboardShortcuts.enable(active)
        }
    }
}
