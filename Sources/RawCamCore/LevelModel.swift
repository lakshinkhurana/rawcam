import Foundation

public struct LevelModel: Equatable {
    public let x: Double
    public let y: Double
    public let isFlat: Bool
    public let isLevel: Bool
    public let horizonDegrees: Double
    public let rollErrorDegrees: Double
    public let pitchDegrees: Double

    public init?(x: Double, y: Double, z: Double) {
        guard x.isFinite, y.isFinite, z.isFinite else { return nil }
        let scale = max(abs(x), abs(y), abs(z))
        guard scale > 0 else { return nil }
        let sx = x / scale, sy = y / scale, sz = z / scale
        let length = hypot(hypot(sx, sy), sz)
        let nx = sx / length, ny = sy / length, nz = sz / length
        let horizontal = hypot(nx, ny)
        // Screen rotation must oppose the physical roll to keep the horizon horizontal.
        let angle = -atan2(nx, -ny)
        let error = angle.remainder(dividingBy: .pi / 2)
        self.x = nx
        self.y = ny
        isFlat = horizontal < 0.35
        isLevel = horizontal < 0.35 ? horizontal < 0.05 : abs(error) < 2 * .pi / 180
        horizonDegrees = angle * 180 / .pi
        rollErrorDegrees = error * 180 / .pi
        pitchDegrees = asin(max(-1, min(1, nz))) * 180 / .pi
    }
}
