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

    func testExposureLimitsSanitizationAndSubCapPreservation() {
        XCTAssertEqual(ExposureControlMode.auto.rawValue, "auto")
        XCTAssertEqual(ExposureControlMode.manual.rawValue, "manual")

        let fallback = ExposureLimits.fallbackDefault
        XCTAssertEqual(fallback.minISO, 50.0)
        XCTAssertEqual(fallback.maxISO, 3200.0)
        XCTAssertEqual(fallback.minDurationSeconds, 1.0 / 8000.0, accuracy: 1e-9)
        XCTAssertEqual(fallback.maxDurationSeconds, 1.0 / 30.0, accuracy: 1e-9)

        // Sub-1/30s upper bound is preserved without expanding up to 1/30s
        let fastOnlyLimits = ExposureLimits(
            minISO: 32.0,
            maxISO: 1600.0,
            minDurationSeconds: 1.0 / 8000.0,
            maxDurationSeconds: 1.0 / 60.0
        )
        XCTAssertEqual(fastOnlyLimits.maxDurationSeconds, 1.0 / 60.0, accuracy: 1e-9)
        XCTAssertEqual(
            ExposureModel.clampDurationSeconds(1.0 / 30.0, limits: fastOnlyLimits),
            1.0 / 60.0,
            accuracy: 1e-9
        )

        // Non-finite, zero, negative, and inverted bounds sanitize safely
        let sanitized = ExposureLimits(
            minISO: .nan,
            maxISO: 10.0,
            minDurationSeconds: -1.0,
            maxDurationSeconds: .infinity
        )
        XCTAssertEqual(sanitized.minISO, 50.0)
        XCTAssertEqual(sanitized.maxISO, 50.0)
        XCTAssertEqual(sanitized.minDurationSeconds, 1.0 / 8000.0, accuracy: 1e-9)
        XCTAssertEqual(sanitized.maxDurationSeconds, ExposureLimits.maxManualShutterSeconds, accuracy: 1e-9)

        let inverted = ExposureLimits(
            minISO: 400.0,
            maxISO: 100.0,
            minDurationSeconds: 1.0 / 100.0,
            maxDurationSeconds: 1.0 / 500.0
        )
        XCTAssertEqual(inverted.minISO, 400.0)
        XCTAssertEqual(inverted.maxISO, 400.0)
        XCTAssertEqual(inverted.minDurationSeconds, 1.0 / 100.0, accuracy: 1e-9)
        XCTAssertEqual(inverted.maxDurationSeconds, 1.0 / 100.0, accuracy: 1e-9)

        let slowMin = ExposureLimits(
            minISO: 0.2,
            maxISO: .infinity,
            minDurationSeconds: 0.25,
            maxDurationSeconds: 1.0
        )
        XCTAssertEqual(slowMin.minISO, 1.0)
        XCTAssertEqual(slowMin.maxISO, 1.0)
        XCTAssertEqual(slowMin.minDurationSeconds, ExposureLimits.maxManualShutterSeconds, accuracy: 1e-9)
        XCTAssertEqual(slowMin.maxDurationSeconds, ExposureLimits.maxManualShutterSeconds, accuracy: 1e-9)
    }

    func testClampingAndLogarithmicISOEdgeCases() {
        let limits = ExposureLimits(
            minISO: 50.0,
            maxISO: 3200.0,
            minDurationSeconds: 1.0 / 8000.0,
            maxDurationSeconds: 1.0 / 30.0
        )

        // Non-finite and negative clamping
        XCTAssertEqual(ExposureModel.clampISO(-100.0, limits: limits), 50.0)
        XCTAssertEqual(ExposureModel.clampISO(.infinity, limits: limits), 50.0)
        XCTAssertEqual(ExposureModel.clampISO(-.infinity, limits: limits), 50.0)
        XCTAssertEqual(ExposureModel.clampDurationSeconds(0.0, limits: limits), 1.0 / 8000.0, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.clampDurationSeconds(-0.5, limits: limits), 1.0 / 8000.0, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.clampDurationSeconds(.nan, limits: limits), 1.0 / 8000.0, accuracy: 1e-9)

        // Out-of-range and non-finite normalized positions
        XCTAssertEqual(ExposureModel.iso(forNormalized: -0.5, limits: limits), 50.0, accuracy: 0.01)
        XCTAssertEqual(ExposureModel.iso(forNormalized: 1.5, limits: limits), 3200.0, accuracy: 0.1)
        XCTAssertEqual(ExposureModel.iso(forNormalized: .nan, limits: limits), 50.0, accuracy: 0.01)
        XCTAssertEqual(ExposureModel.iso(forNormalized: .infinity, limits: limits), 50.0, accuracy: 0.01)

        XCTAssertEqual(ExposureModel.normalizedPosition(forISO: 10.0, limits: limits), 0.0, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.normalizedPosition(forISO: 99999.0, limits: limits), 1.0, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.normalizedPosition(forISO: .nan, limits: limits), 0.0, accuracy: 1e-9)

        // Stop linearity: 50..3200 spans 6 stops, so 1/6 step doubles ISO
        for stop in 0...6 {
            let pos = Double(stop) / 6.0
            let expectedISO = Float(50.0 * pow(2.0, Double(stop)))
            XCTAssertEqual(ExposureModel.iso(forNormalized: pos, limits: limits), expectedISO, accuracy: 0.2)
            XCTAssertEqual(ExposureModel.normalizedPosition(forISO: expectedISO, limits: limits), pos, accuracy: 1e-5)
        }

        // Degenerate minISO == maxISO must not divide by zero
        let fixedISO = ExposureLimits(
            minISO: 100.0,
            maxISO: 100.0,
            minDurationSeconds: 1.0 / 125.0,
            maxDurationSeconds: 1.0 / 125.0
        )
        XCTAssertEqual(ExposureModel.iso(forNormalized: 0.0, limits: fixedISO), 100.0)
        XCTAssertEqual(ExposureModel.iso(forNormalized: 0.5, limits: fixedISO), 100.0)
        XCTAssertEqual(ExposureModel.iso(forNormalized: 1.0, limits: fixedISO), 100.0)
        XCTAssertEqual(ExposureModel.normalizedPosition(forISO: 100.0, limits: fixedISO), 0.0)
        XCTAssertEqual(ExposureModel.normalizedPosition(forISO: 400.0, limits: fixedISO), 0.0)
    }

    func testShutterStepsOrderingSnappingAndDegenerateBounds() {
        // Sub-1/30s ceiling keeps max at 1/60s and monotonically orders steps
        let capped60 = ExposureLimits(
            minISO: 34.0,
            maxISO: 3072.0,
            minDurationSeconds: 1.0 / 4000.0,
            maxDurationSeconds: 1.0 / 60.0
        )
        let steps60 = ExposureModel.shutterSteps(within: capped60)
        XCTAssertEqual(steps60.first?.label, "1/4000s")
        XCTAssertEqual(steps60.last?.label, "1/60s")
        for idx in 1..<steps60.count {
            XCTAssertGreaterThan(steps60[idx].seconds, steps60[idx - 1].seconds)
        }

        // Arbitrary metered duration snaps to nearest log-space shutter step
        let standard = ExposureLimits.fallbackDefault
        let steps = ExposureModel.shutterSteps(within: standard)
        // 1/110s is closer in log2 space to 1/100s than 1/125s
        let snappedPos = ExposureModel.normalizedPosition(forDuration: 1.0 / 110.0, limits: standard)
        let snappedDuration = ExposureModel.durationSeconds(forNormalized: snappedPos, limits: standard)
        XCTAssertEqual(snappedDuration, 1.0 / 100.0, accuracy: 1e-9)

        // Out-of-bounds and non-finite positions/durations
        XCTAssertEqual(ExposureModel.durationSeconds(forNormalized: -1.0, limits: standard), steps.first!.seconds, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.durationSeconds(forNormalized: 2.0, limits: standard), steps.last!.seconds, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.durationSeconds(forNormalized: .nan, limits: standard), steps.first!.seconds, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.normalizedPosition(forDuration: 1.0 / 100000.0, limits: standard), 0.0, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.normalizedPosition(forDuration: 1.0, limits: standard), 1.0, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.normalizedPosition(forDuration: .nan, limits: standard), 0.0, accuracy: 1e-9)

        // Single-value degenerate duration range returns 1 step with zero-safe mapping
        let singleShutter = ExposureLimits(
            minISO: 100.0,
            maxISO: 800.0,
            minDurationSeconds: 1.0 / 125.0,
            maxDurationSeconds: 1.0 / 125.0
        )
        let singleSteps = ExposureModel.shutterSteps(within: singleShutter)
        XCTAssertEqual(singleSteps.count, 1)
        XCTAssertEqual(singleSteps[0].seconds, 1.0 / 125.0, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.durationSeconds(forNormalized: 0.75, limits: singleShutter), 1.0 / 125.0, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.normalizedPosition(forDuration: 1.0 / 60.0, limits: singleShutter), 0.0, accuracy: 1e-9)

        // Narrow range fallback round-trips endpoints
        let narrow = ExposureLimits(
            minISO: 100.0,
            maxISO: 400.0,
            minDurationSeconds: 1.0 / 35.0,
            maxDurationSeconds: 1.0 / 32.0
        )
        XCTAssertEqual(ExposureModel.durationSeconds(forNormalized: 0.0, limits: narrow), 1.0 / 35.0, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.durationSeconds(forNormalized: 1.0, limits: narrow), 1.0 / 32.0, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.normalizedPosition(forDuration: 1.0 / 35.0, limits: narrow), 0.0, accuracy: 1e-9)
        XCTAssertEqual(ExposureModel.normalizedPosition(forDuration: 1.0 / 32.0, limits: narrow), 1.0, accuracy: 1e-9)
    }

    func testFormattingEdgeCasesAndNonFiniteInputs() {
        XCTAssertEqual(ExposureModel.formatISO(100.6), "ISO 101")
        XCTAssertEqual(ExposureModel.formatISO(0.2), "ISO 1")
        XCTAssertEqual(ExposureModel.formatISO(0.0), "ISO --")
        XCTAssertEqual(ExposureModel.formatISO(-50.0), "ISO --")
        XCTAssertEqual(ExposureModel.formatISO(.infinity), "ISO --")

        XCTAssertEqual(ExposureModel.formatShutterSpeed(seconds: 1.0 / 40000.0), "1/40000s")
        XCTAssertEqual(ExposureModel.formatShutterSpeed(seconds: 0.999), "1.0s")
        XCTAssertEqual(ExposureModel.formatShutterSpeed(seconds: 2.5), "2.5s")
        XCTAssertEqual(ExposureModel.formatShutterSpeed(seconds: -0.01), "--")
        XCTAssertEqual(ExposureModel.formatShutterSpeed(seconds: .nan), "--")
        XCTAssertEqual(ExposureModel.formatShutterSpeed(seconds: .infinity), "--")

        XCTAssertEqual(ExposureModel.formatAperture(1.8), "ƒ/1.8")
        XCTAssertEqual(ExposureModel.formatAperture(-1.8), "ƒ/--")
        XCTAssertEqual(ExposureModel.formatAperture(.nan), "ƒ/--")
        XCTAssertEqual(ExposureModel.formatAperture(.infinity), "ƒ/--")
    }

    func testThrottleGateBoundariesAndFlushCooldownEnforcement() {
        // Non-positive interval clamps safely to >= 0.001s
        let clampedGate = ExposureThrottleGate(minIntervalSeconds: 0.0)
        XCTAssertEqual(clampedGate.minIntervalSeconds, 0.001, accuracy: 1e-9)

        var gate = ExposureThrottleGate(minIntervalSeconds: 0.075)
        let t0 = ExposureTarget(iso: 100, durationSeconds: 1.0 / 60.0)
        let t1 = ExposureTarget(iso: 200, durationSeconds: 1.0 / 125.0)
        let t2 = ExposureTarget(iso: 400, durationSeconds: 1.0 / 250.0)

        // Flush when empty returns nil and does not arm cooldown
        XCTAssertNil(gate.flushIfReady(at: 1.0))
        XCTAssertEqual(gate.enqueue(t0, at: 1.0), .applyNow(t0))

        // Just before 0.075s boundary still throttles
        if case .scheduleFlush(let after) = gate.enqueue(t1, at: 1.074) {
            XCTAssertEqual(after, 0.001, accuracy: 1e-6)
        } else {
            XCTFail("Expected scheduleFlush at t=1.074")
        }

        // Flush at exact 0.075s boundary succeeds and starts new cooldown window
        XCTAssertEqual(gate.flushIfReady(at: 1.075), t1)

        // Enqueue 15ms after flush must be throttled by the flush's cooldown
        if case .scheduleFlush(let afterFlush) = gate.enqueue(t2, at: 1.090) {
            XCTAssertEqual(afterFlush, 0.060, accuracy: 1e-6)
        } else {
            XCTFail("Expected scheduleFlush after recent flush")
        }

        // Clock jitter (timestamp < lastApplyTimestamp) safely throttles
        if case .scheduleFlush(let jitterAfter) = gate.enqueue(t2, at: 1.050) {
            XCTAssertEqual(jitterAfter, 0.075, accuracy: 1e-6)
        } else {
            XCTFail("Expected scheduleFlush on backward timestamp")
        }

        // Exact minInterval boundary from last apply (1.075 + 0.075 = 1.150) applies immediately
        let t3 = ExposureTarget(iso: 800, durationSeconds: 1.0 / 500.0)
        XCTAssertEqual(gate.enqueue(t3, at: 1.150), .applyNow(t3))
    }

    func testThrottleGateWithSimulatedTrailingFlushesStaysWithin15Hz() {
        var gate = ExposureThrottleGate(minIntervalSeconds: 0.075)
        var applied: [(time: Double, target: ExposureTarget)] = []
        var scheduledFlushAt: Double?

        // Simulate 1.0s of 120Hz slider drags WITH trailing flushes firing as scheduled
        for tick in 0...120 {
            let now = Double(tick) / 120.0
            if let flushAt = scheduledFlushAt, now + 1e-9 >= flushAt {
                if let flushed = gate.flushIfReady(at: now) {
                    applied.append((now, flushed))
                }
                scheduledFlushAt = nil
            }

            let target = ExposureTarget(iso: Float(50 + tick * 20), durationSeconds: 1.0 / 125.0)
            switch gate.enqueue(target, at: now) {
            case .applyNow(let immediate):
                applied.append((now, immediate))
                scheduledFlushAt = nil
            case .scheduleFlush(let afterSeconds):
                if scheduledFlushAt == nil {
                    scheduledFlushAt = now + afterSeconds
                }
            }
        }

        if let flushAt = scheduledFlushAt, let final = gate.flushIfReady(at: flushAt + 0.001) {
            applied.append((flushAt + 0.001, final))
        }

        // Over ~1.075s total span, <= 15 applies (rate <= 15Hz) and minimum spacing >= 0.075s
        XCTAssertLessThanOrEqual(applied.count, 15)
        XCTAssertGreaterThanOrEqual(applied.count, 12)
        XCTAssertEqual(applied.last?.target.iso, Float(50 + 120 * 20))
        for idx in 1..<applied.count {
            XCTAssertGreaterThanOrEqual(applied[idx].time - applied[idx - 1].time, 0.075 - 1e-6)
        }
    }

    func testPerLensCarryOverClampingAcrossHeterogeneousSensors() {
        let wideLimits = ExposureLimits(
            minISO: 34.0,
            maxISO: 3072.0,
            minDurationSeconds: 1.0 / 45000.0,
            maxDurationSeconds: 1.0
        )
        let ultraWideLimits = ExposureLimits(
            minISO: 23.0,
            maxISO: 2208.0,
            minDurationSeconds: 1.0 / 20000.0,
            maxDurationSeconds: 1.0
        )
        let teleLimits = ExposureLimits(
            minISO: 50.0,
            maxISO: 1600.0,
            minDurationSeconds: 1.0 / 8000.0,
            maxDurationSeconds: 0.5
        )

        // Wide high-ISO / ultra-fast shutter carries over to Telephoto and clamps cleanly
        let carriedISO = ExposureModel.clampISO(3072.0, limits: teleLimits)
        let carriedDuration = ExposureModel.clampDurationSeconds(1.0 / 40000.0, limits: teleLimits)
        XCTAssertEqual(carriedISO, 1600.0, accuracy: 1e-4)
        XCTAssertEqual(carriedDuration, 1.0 / 8000.0, accuracy: 1e-9)

        // Ultra-Wide low ISO carries over to Telephoto and clamps up to Telephoto minISO
        XCTAssertEqual(ExposureModel.clampISO(23.0, limits: teleLimits), 50.0, accuracy: 1e-4)
        XCTAssertEqual(ExposureModel.clampISO(23.0, limits: wideLimits), 34.0, accuracy: 1e-4)

        // Ultra-Wide max shutter stays capped at 1/30s
        XCTAssertEqual(
            ExposureModel.clampDurationSeconds(0.5, limits: ultraWideLimits),
            ExposureLimits.maxManualShutterSeconds,
            accuracy: 1e-9
        )
    }

    func testThrottleGateHasPendingTargetAndRemainingCooldown() {
        var gate = ExposureThrottleGate(minIntervalSeconds: 0.075)
        XCTAssertFalse(gate.hasPendingTarget)
        XCTAssertEqual(gate.remainingCooldownSeconds(at: 1.0), 0.0, accuracy: 1e-9)

        let t0 = ExposureTarget(iso: 200, durationSeconds: 1.0 / 60.0)
        XCTAssertEqual(gate.enqueue(t0, at: 1.0), .applyNow(t0))
        XCTAssertFalse(gate.hasPendingTarget)

        let edgeMinISO = ExposureTarget(iso: 50, durationSeconds: 1.0 / 60.0)
        _ = gate.enqueue(edgeMinISO, at: 1.010)
        XCTAssertTrue(gate.hasPendingTarget)
        XCTAssertEqual(gate.remainingCooldownSeconds(at: 1.050), 0.025, accuracy: 1e-6)
        XCTAssertNil(gate.flushIfReady(at: 1.050))
        XCTAssertTrue(gate.hasPendingTarget)

        XCTAssertEqual(gate.flushIfReady(at: 1.075), edgeMinISO)
        XCTAssertFalse(gate.hasPendingTarget)
        XCTAssertEqual(gate.remainingCooldownSeconds(at: 1.080), 0.070, accuracy: 1e-6)
        XCTAssertEqual(gate.remainingCooldownSeconds(at: 1.200), 0.0, accuracy: 1e-9)
        XCTAssertEqual(gate.remainingCooldownSeconds(at: 0.900), 0.075, accuracy: 1e-9)

        // End-to-end simulated early wake + resilient reschedule to 0.0 (minISO) edge target
        let wideMin = ExposureModel.iso(forNormalized: 0.0, limits: .fallbackDefault)
        let midTarget = ExposureTarget(iso: 400, durationSeconds: 1.0 / 125.0)
        let leftEdgeTarget = ExposureTarget(iso: wideMin, durationSeconds: 1.0 / 125.0)
        XCTAssertEqual(gate.enqueue(midTarget, at: 2.000), .applyNow(midTarget))
        if case .scheduleFlush = gate.enqueue(leftEdgeTarget, at: 2.010) {
            // Early flush attempt before 2.075 returns nil while preserving pending edge target
            XCTAssertNil(gate.flushIfReady(at: 2.060))
            XCTAssertTrue(gate.hasPendingTarget)
            let retryDelay = gate.remainingCooldownSeconds(at: 2.060)
            XCTAssertEqual(retryDelay, 0.015, accuracy: 1e-6)
            XCTAssertEqual(gate.flushIfReady(at: 2.060 + retryDelay), leftEdgeTarget)
            XCTAssertFalse(gate.hasPendingTarget)
        } else {
            XCTFail("Expected scheduleFlush for left-edge minISO target")
        }

        gate.reset()
        XCTAssertFalse(gate.hasPendingTarget)
        XCTAssertEqual(gate.remainingCooldownSeconds(at: 2.076), 0.0, accuracy: 1e-9)
    }
}
