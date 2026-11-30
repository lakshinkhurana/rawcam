import XCTest
@testable import RawCamCore

final class ExposureModelTests: XCTestCase {

    func testExposureLimitsCapsShutterAtOneThirtiethSecond() {
        let limits = ExposureLimits(
            minISO: 34.0,
            maxISO: 3072.0,
            minDurationSeconds: 1.0 / 45000.0,
            maxDurationSeconds: 1.0
        )

        XCTAssertEqual(limits.minISO, 34.0)
        XCTAssertEqual(limits.maxISO, 3072.0)
        XCTAssertEqual(limits.minDurationSeconds, 1.0 / 45000.0, accuracy: 1e-9)
        XCTAssertEqual(limits.maxDurationSeconds, ExposureLimits.maxManualShutterSeconds, accuracy: 1e-9)
        XCTAssertEqual(limits.maxDurationSeconds, 1.0 / 30.0, accuracy: 1e-9)
    }

    func testISOAndDurationClamping() {
        let limits = ExposureLimits(
            minISO: 50.0,
            maxISO: 3200.0,
            minDurationSeconds: 1.0 / 8000.0,
            maxDurationSeconds: 0.5
        )

        XCTAssertEqual(ExposureModel.clampISO(10.0, limits: limits), 50.0)
        XCTAssertEqual(ExposureModel.clampISO(400.0, limits: limits), 400.0)
        XCTAssertEqual(ExposureModel.clampISO(12800.0, limits: limits), 3200.0)
        XCTAssertEqual(ExposureModel.clampISO(.nan, limits: limits), 50.0)

        XCTAssertEqual(ExposureModel.clampDurationSeconds(1.0 / 20000.0, limits: limits), 1.0 / 8000.0, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.clampDurationSeconds(1.0 / 125.0, limits: limits), 1.0 / 125.0, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.clampDurationSeconds(0.25, limits: limits), 1.0 / 30.0, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.clampDurationSeconds(.infinity, limits: limits), 1.0 / 8000.0, accuracy: 1e-9)
    }

    func testLogarithmicISOMappingAndRoundTrips() {
        let limits = ExposureLimits(
            minISO: 50.0,
            maxISO: 3200.0,
            minDurationSeconds: 1.0 / 8000.0,
            maxDurationSeconds: 1.0 / 30.0
        )

        XCTAssertEqual(ExposureModel.iso(forNormalized: 0.0, limits: limits), 50.0, accuracy: 0.01)
        XCTAssertEqual(ExposureModel.iso(forNormalized: 0.5, limits: limits), 400.0, accuracy: 0.1)
        XCTAssertEqual(ExposureModel.iso(forNormalized: 1.0, limits: limits), 3200.0, accuracy: 0.1)

        let testISOs: [Float] = [50, 100, 200, 400, 800, 1600, 3200]
        for target in testISOs {
            let norm = ExposureModel.normalizedPosition(forISO: target, limits: limits)
            let roundTrip = ExposureModel.iso(forNormalized: norm, limits: limits)
            XCTAssertEqual(roundTrip, target, accuracy: 0.25)
        }
    }

    func testShutterStepsFilteringAndRoundTrips() {
        let standardLimits = ExposureLimits(
            minISO: 50.0,
            maxISO: 3200.0,
            minDurationSeconds: 1.0 / 8000.0,
            maxDurationSeconds: 1.0
        )

        let steps = ExposureModel.shutterSteps(within: standardLimits)
        XCTAssertFalse(steps.isEmpty)
        XCTAssertEqual(steps.first?.label, "1/8000s")
        XCTAssertEqual(steps.last?.label, "1/30s")
        XCTAssertTrue(steps.allSatisfy { $0.seconds <= ExposureLimits.maxManualShutterSeconds + 1e-9 })

        for step in steps {
            let norm = ExposureModel.normalizedPosition(forDuration: step.seconds, limits: standardLimits)
            let roundTrip = ExposureModel.durationSeconds(forNormalized: norm, limits: standardLimits)
            XCTAssertEqual(roundTrip, step.seconds, accuracy: 1e-9)
        }

        // Verify faster sensor minimum (e.g. 1/45000s) includes faster steps cleanly
        let fastLimits = ExposureLimits(
            minISO: 34.0,
            maxISO: 3072.0,
            minDurationSeconds: 1.0 / 45000.0,
            maxDurationSeconds: 1.0 / 30.0
        )
        let fastSteps = ExposureModel.shutterSteps(within: fastLimits)
        XCTAssertEqual(fastSteps.first?.label, "1/40000s")
        XCTAssertEqual(fastSteps.last?.label, "1/30s")

        // Verify narrow custom range fallback returns non-empty safe steps
        let narrowLimits = ExposureLimits(
            minISO: 100.0,
            maxISO: 100.0,
            minDurationSeconds: 1.0 / 35.0,
            maxDurationSeconds: 1.0 / 32.0
        )
        let narrowSteps = ExposureModel.shutterSteps(within: narrowLimits)
        XCTAssertEqual(narrowSteps.count, 2)
        XCTAssertEqual(narrowSteps.first?.seconds ?? 0, 1.0 / 35.0, accuracy: 1e-9)
        XCTAssertEqual(narrowSteps.last?.seconds ?? 0, 1.0 / 32.0, accuracy: 1e-9)
    }

    func testFormattingHelpers() {
        XCTAssertEqual(ExposureModel.formatISO(100.4), "ISO 100")
        XCTAssertEqual(ExposureModel.formatISO(1600.0), "ISO 1600")
        XCTAssertEqual(ExposureModel.formatISO(.nan), "ISO --")

        XCTAssertEqual(ExposureModel.formatShutterSpeed(seconds: 1.0 / 30.0), "1/30s")
        XCTAssertEqual(ExposureModel.formatShutterSpeed(seconds: 1.0 / 125.0), "1/125s")
        XCTAssertEqual(ExposureModel.formatShutterSpeed(seconds: 1.0 / 8000.0), "1/8000s")
        XCTAssertEqual(ExposureModel.formatShutterSpeed(seconds: 1.0), "1.0s")
        XCTAssertEqual(ExposureModel.formatShutterSpeed(seconds: 0.0), "--")

        XCTAssertEqual(ExposureModel.formatAperture(1.78), "ƒ/1.8")
        XCTAssertEqual(ExposureModel.formatAperture(2.2), "ƒ/2.2")
        XCTAssertEqual(ExposureModel.formatAperture(2.8), "ƒ/2.8")
        XCTAssertEqual(ExposureModel.formatAperture(0.0), "ƒ/--")
    }

    func testThrottleGateRateLimitsAndFlushesTrailingTarget() {
        var gate = ExposureThrottleGate(minIntervalSeconds: 0.075)

        // Leading edge applies immediately
        let t0 = ExposureTarget(iso: 100, durationSeconds: 1.0 / 60.0)
        XCTAssertEqual(gate.enqueue(t0, at: 1.000), .applyNow(t0))

        // Intermediate ticks within 0.075s coalesce and schedule trailing flush
        let t1 = ExposureTarget(iso: 200, durationSeconds: 1.0 / 60.0)
        if case .scheduleFlush(let after1) = gate.enqueue(t1, at: 1.010) {
            XCTAssertEqual(after1, 0.065, accuracy: 1e-6)
        } else {
            XCTFail("Expected scheduleFlush at t=1.010")
        }

        let t2 = ExposureTarget(iso: 400, durationSeconds: 1.0 / 125.0)
        if case .scheduleFlush(let after2) = gate.enqueue(t2, at: 1.030) {
            XCTAssertEqual(after2, 0.045, accuracy: 1e-6)
        } else {
            XCTFail("Expected scheduleFlush at t=1.030")
        }

        // Too early to flush at 1.060
        XCTAssertNil(gate.flushIfReady(at: 1.060))

        // Ready at 1.075 -> returns final coalesced target t2
        XCTAssertEqual(gate.flushIfReady(at: 1.075), t2)

        // Duplicate flush returns nil
        XCTAssertNil(gate.flushIfReady(at: 1.080))
    }

    func testThrottleGateEnforcesMax15HzDuring120HzDragAndReset() {
        var gate = ExposureThrottleGate(minIntervalSeconds: 0.075)
        var applied: [ExposureTarget] = []

        // Simulate 120Hz drag over 1.0 second (121 ticks, interval 1/120s)
        var lastTickTime = 0.0
        for tick in 0...120 {
            let timestamp = Double(tick) / 120.0
            lastTickTime = timestamp
            let target = ExposureTarget(iso: Float(100 + tick * 10), durationSeconds: 1.0 / 125.0)
            switch gate.enqueue(target, at: timestamp) {
            case .applyNow(let immediate):
                applied.append(immediate)
            case .scheduleFlush:
                break
            }
        }

        // Flush final trailing target after drag ends
        if let finalFlushed = gate.flushIfReady(at: lastTickTime + 0.080) {
            applied.append(finalFlushed)
        }

        // Over 1 second with 0.075s interval (~13.3Hz), total applies must be <= 15
        XCTAssertLessThanOrEqual(applied.count, 15)
        XCTAssertGreaterThanOrEqual(applied.count, 12)
        XCTAssertEqual(applied.last?.iso, Float(100 + 120 * 10))

        // Reset clears cooldown so next call applies immediately
        let tAfterCooldown = ExposureTarget(iso: 800, durationSeconds: 1.0 / 250.0)
        _ = gate.enqueue(tAfterCooldown, at: 10.0)
        let tCoalesced = ExposureTarget(iso: 1600, durationSeconds: 1.0 / 500.0)
        _ = gate.enqueue(tCoalesced, at: 10.01)
        gate.reset()
        XCTAssertNil(gate.flushIfReady(at: 10.10))
        XCTAssertEqual(gate.enqueue(tCoalesced, at: 10.02), .applyNow(tCoalesced))
    }
}
