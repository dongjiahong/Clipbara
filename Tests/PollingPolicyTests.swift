import Foundation
import Testing

@Suite("PollingPolicy")
struct PollingPolicyTests {

    @Test("Pauses completely during sleep or screen lock")
    func pausesWhenAsleepOrLocked() {
        let schedule = PollingPolicy.schedule(for: .init(
            idleSeconds: 0,
            secondsSinceLastCapture: 0,
            isLowPowerMode: false,
            thermalState: .nominal,
            isPausedForSleepOrLock: true
        ))
        #expect(schedule == nil)
    }

    @Test("Uses 0.5s burst interval during active copy or interaction")
    func burstWhenActive() {
        let schedule = PollingPolicy.schedule(for: .init(
            idleSeconds: 2,
            secondsSinceLastCapture: 3,
            isLowPowerMode: false,
            thermalState: .nominal,
            isPausedForSleepOrLock: false
        ))
        #expect(schedule?.interval == 0.5)
        #expect((schedule?.leeway ?? 0) >= 0.1)
    }

    @Test("Relaxes interval progressively as user becomes idle")
    func relaxesOnIdle() {
        let normal = PollingPolicy.schedule(for: .init(
            idleSeconds: 30,
            secondsSinceLastCapture: 30,
            isLowPowerMode: false,
            thermalState: .nominal,
            isPausedForSleepOrLock: false
        ))
        let idle = PollingPolicy.schedule(for: .init(
            idleSeconds: 120,
            secondsSinceLastCapture: 120,
            isLowPowerMode: false,
            thermalState: .nominal,
            isPausedForSleepOrLock: false
        ))
        let deepIdle = PollingPolicy.schedule(for: .init(
            idleSeconds: 600,
            secondsSinceLastCapture: 600,
            isLowPowerMode: false,
            thermalState: .nominal,
            isPausedForSleepOrLock: false
        ))

        #expect(normal?.interval == 1.0)
        #expect(idle?.interval == 3.0)
        #expect(deepIdle?.interval == 8.0)
    }

    @Test("Doubles interval (capped at 10s) under Low Power Mode or thermal pressure")
    func backsOffUnderPowerOrThermalConstraints() {
        let lowPower = PollingPolicy.schedule(for: .init(
            idleSeconds: 30,
            secondsSinceLastCapture: 30,
            isLowPowerMode: true,
            thermalState: .nominal,
            isPausedForSleepOrLock: false
        ))
        let thermalDeepIdle = PollingPolicy.schedule(for: .init(
            idleSeconds: 600,
            secondsSinceLastCapture: 600,
            isLowPowerMode: false,
            thermalState: .serious,
            isPausedForSleepOrLock: false
        ))

        #expect(lowPower?.interval == 2.0)
        #expect(thermalDeepIdle?.interval == 10.0)
    }
}
