import Foundation

/// Computes adaptive fallback polling intervals for `ClipboardMonitor`.
///
/// Combined with event-driven triggers (app activation, panel presentation,
/// wake-from-sleep), this keeps clipboard capture responsive during active work
/// while drastically reducing CPU wakeups when the user is idle, on Low Power
/// Mode, thermally constrained, or while the display/session is asleep.
struct PollingPolicy: Sendable {
    struct Input: Sendable, Equatable {
        var idleSeconds: TimeInterval
        var secondsSinceLastCapture: TimeInterval
        var isLowPowerMode: Bool
        var thermalState: ProcessInfo.ThermalState
        var isPausedForSleepOrLock: Bool
    }

    struct Schedule: Sendable, Equatable {
        let interval: TimeInterval
        let leeway: TimeInterval
    }

    static func schedule(for input: Input) -> Schedule? {
        guard !input.isPausedForSleepOrLock else { return nil }

        let baseInterval: TimeInterval
        if input.secondsSinceLastCapture < 10 || input.idleSeconds < 10 {
            // Burst / actively interacting: fast capture
            baseInterval = 0.5
        } else if input.idleSeconds < 60 {
            // Normal foreground usage
            baseInterval = 1.0
        } else if input.idleSeconds < 300 {
            // User stepped away briefly
            baseInterval = 3.0
        } else {
            // Deep idle
            baseInterval = 8.0
        }

        let constrained = input.isLowPowerMode
            || input.thermalState == .serious
            || input.thermalState == .critical

        let interval = constrained ? min(baseInterval * 2.0, 10.0) : baseInterval
        // Generous timer leeway lets macOS coalesce wakeups with system timers.
        let leeway = min(max(interval * 0.25, 0.1), 2.5)
        return Schedule(interval: interval, leeway: leeway)
    }
}
