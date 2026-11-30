import Foundation

public enum ExposureControlMode: String, Equatable, Sendable {
    case auto
    case manual
}

public struct ExposureLimits: Equatable, Sendable {
    public let minISO: Float
    public let maxISO: Float
    public let minDurationSeconds: Double
    public let maxDurationSeconds: Double

    public static let maxManualShutterSeconds: Double = 1.0 / 30.0
    public static let fallbackDefault = ExposureLimits(
        minISO: 50.0,
        maxISO: 3200.0,
        minDurationSeconds: 1.0 / 8000.0,
        maxDurationSeconds: maxManualShutterSeconds
    )

    public init(
        minISO: Float,
        maxISO: Float,
        minDurationSeconds: Double,
        maxDurationSeconds: Double
    ) {
        let safeMinISO = max(1.0, minISO.isFinite ? minISO : 50.0)
        let safeMaxISO = max(safeMinISO, maxISO.isFinite ? maxISO : safeMinISO)

        let rawMinDur = (minDurationSeconds.isFinite && minDurationSeconds > 0) ? minDurationSeconds : 1.0 / 8000.0
        let safeMinDuration = min(max(1e-7, rawMinDur), Self.maxManualShutterSeconds)
        let rawMaxDur = (maxDurationSeconds.isFinite && maxDurationSeconds > 0) ? maxDurationSeconds : Self.maxManualShutterSeconds
        let safeMaxDuration = max(safeMinDuration, min(rawMaxDur, Self.maxManualShutterSeconds))

        self.minISO = safeMinISO
        self.maxISO = safeMaxISO
        self.minDurationSeconds = safeMinDuration
        self.maxDurationSeconds = safeMaxDuration
    }
}

public struct ShutterStep: Equatable, Sendable {
    public let seconds: Double
    public let label: String

    public init(seconds: Double, label: String) {
        self.seconds = seconds
        self.label = label
    }
}

public enum ExposureModel {
    // 1/3-stop photographic shutter denominators from fastest iPhone sensor limit down to 1/30s.
    private static let standardDenominators: [Int] = [
        64000, 50000, 40000, 32000, 25000, 20000, 16000, 12500, 10000,
        8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000,
        800, 640, 500, 400, 320, 250, 200, 160, 125, 100,
        80, 60, 50, 40, 30
    ]

    public static func clampISO(_ iso: Float, limits: ExposureLimits) -> Float {
        guard iso.isFinite else { return limits.minISO }
        return min(max(iso, limits.minISO), limits.maxISO)
    }

    public static func clampDurationSeconds(_ seconds: Double, limits: ExposureLimits) -> Double {
        let effectiveMax = min(limits.maxDurationSeconds, ExposureLimits.maxManualShutterSeconds)
        let effectiveMin = min(limits.minDurationSeconds, effectiveMax)
        guard seconds.isFinite else { return effectiveMin }
        return min(max(seconds, effectiveMin), effectiveMax)
    }

    public static func iso(forNormalized position: Double, limits: ExposureLimits) -> Float {
        let t = min(max(position.isFinite ? position : 0.0, 0.0), 1.0)
        guard limits.maxISO > limits.minISO else { return limits.minISO }
        let ratio = Double(limits.maxISO) / Double(limits.minISO)
        let value = Float(Double(limits.minISO) * pow(ratio, t))
        return clampISO(value, limits: limits)
    }

    public static func normalizedPosition(forISO iso: Float, limits: ExposureLimits) -> Double {
        guard limits.maxISO > limits.minISO else { return 0.0 }
        let clamped = clampISO(iso, limits: limits)
        let denominator = log2(Double(limits.maxISO) / Double(limits.minISO))
        guard denominator > 0 else { return 0.0 }
        let numerator = log2(Double(clamped) / Double(limits.minISO))
        return min(max(numerator / denominator, 0.0), 1.0)
    }

    public static func shutterSteps(within limits: ExposureLimits) -> [ShutterStep] {
        let effectiveMax = min(limits.maxDurationSeconds, ExposureLimits.maxManualShutterSeconds)
        let effectiveMin = min(limits.minDurationSeconds, effectiveMax)

        let steps = standardDenominators.compactMap { denom -> ShutterStep? in
            let seconds = 1.0 / Double(denom)
            guard seconds >= effectiveMin * (1.0 - 1e-6),
                  seconds <= effectiveMax * (1.0 + 1e-6) else {
                return nil
            }
            let clamped = clampDurationSeconds(seconds, limits: limits)
            return ShutterStep(seconds: clamped, label: "1/\(denom)s")
        }

        if !steps.isEmpty {
            return steps
        }

        let minStep = ShutterStep(seconds: effectiveMin, label: formatShutterSpeed(seconds: effectiveMin))
        if abs(effectiveMax - effectiveMin) <= 1e-9 {
            return [minStep]
        }
        let maxStep = ShutterStep(seconds: effectiveMax, label: formatShutterSpeed(seconds: effectiveMax))
        return [minStep, maxStep]
    }

    public static func durationSeconds(forNormalized position: Double, limits: ExposureLimits) -> Double {
        let steps = shutterSteps(within: limits)
        guard steps.count > 1 else { return steps[0].seconds }
        let t = min(max(position.isFinite ? position : 0.0, 0.0), 1.0)
        let index = Int((t * Double(steps.count - 1)).rounded())
        return steps[min(max(index, 0), steps.count - 1)].seconds
    }

    public static func normalizedPosition(forDuration seconds: Double, limits: ExposureLimits) -> Double {
        let steps = shutterSteps(within: limits)
        guard steps.count > 1 else { return 0.0 }
        let clamped = clampDurationSeconds(seconds, limits: limits)
        let targetLog = log2(clamped)

        var bestIndex = 0
        var bestDistance = Double.greatestFiniteMagnitude
        for (index, step) in steps.enumerated() {
            let distance = abs(log2(step.seconds) - targetLog)
            if distance < bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }
        return Double(bestIndex) / Double(steps.count - 1)
    }

    public static func formatISO(_ iso: Float) -> String {
        guard iso.isFinite, iso > 0 else { return "ISO --" }
        return "ISO \(max(1, Int(iso.rounded())))"
    }

    public static func formatShutterSpeed(seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "--" }
        if seconds >= 0.999 {
            return String(format: "%.1fs", seconds)
        }
        let denominator = max(1, Int((1.0 / seconds).rounded()))
        return "1/\(denominator)s"
    }

    public static func formatAperture(_ fNumber: Float) -> String {
        guard fNumber.isFinite, fNumber > 0 else { return "ƒ/--" }
        return "ƒ/\(String(format: "%.1f", fNumber))"
    }
}

public struct ExposureTarget: Equatable, Sendable {
    public let iso: Float
    public let durationSeconds: Double

    public init(iso: Float, durationSeconds: Double) {
        self.iso = iso
        self.durationSeconds = durationSeconds
    }
}

public enum ExposureDispatchAction: Equatable, Sendable {
    case applyNow(ExposureTarget)
    case scheduleFlush(afterSeconds: Double)
}

public struct ExposureThrottleGate: Sendable {
    public let minIntervalSeconds: Double
    private var lastApplyTimestamp: Double?
    private var pendingTarget: ExposureTarget?

    public var hasPendingTarget: Bool {
        pendingTarget != nil
    }

    public init(minIntervalSeconds: Double = 0.075) {
        self.minIntervalSeconds = max(0.001, minIntervalSeconds)
    }

    public func remainingCooldownSeconds(at timestamp: Double) -> Double {
        guard let last = lastApplyTimestamp else { return 0.0 }
        let elapsed = max(0.0, timestamp - last)
        return max(0.0, minIntervalSeconds - elapsed)
    }

    public mutating func enqueue(_ target: ExposureTarget, at timestamp: Double) -> ExposureDispatchAction {
        if let last = lastApplyTimestamp {
            let elapsed = timestamp - last
            if elapsed + 1e-9 < minIntervalSeconds {
                pendingTarget = target
                let remaining = max(0.0, minIntervalSeconds - max(0.0, elapsed))
                return .scheduleFlush(afterSeconds: remaining)
            }
        }

        lastApplyTimestamp = timestamp
        pendingTarget = nil
        return .applyNow(target)
    }

    public mutating func flushIfReady(at timestamp: Double) -> ExposureTarget? {
        guard let target = pendingTarget else { return nil }
        if let last = lastApplyTimestamp {
            let elapsed = timestamp - last
            if elapsed + 1e-9 < minIntervalSeconds {
                return nil
            }
        }
        pendingTarget = nil
        lastApplyTimestamp = timestamp
        return target
    }

    public mutating func reset() {
        lastApplyTimestamp = nil
        pendingTarget = nil
    }
}
