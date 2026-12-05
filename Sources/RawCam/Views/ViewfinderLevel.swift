#if canImport(UIKit)
import SwiftUI
import CoreMotion
import RawCamCore

struct ViewfinderLevel: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var motion = CMMotionManager()
    @State private var gravity: CMAcceleration?

    var body: some View {
        Group {
            if let g = gravity, let level = LevelModel(x: g.x, y: g.y, z: g.z) {
                if level.isFlat {
                    Image(systemName: "plus.circle")
                        .foregroundStyle(level.isLevel ? .yellow : .white.opacity(0.8))
                        .offset(x: level.x * 35, y: -level.y * 35)
                        .accessibilityLabel(level.isLevel ? "Phone is level" : "Phone is tilted")
                } else {
                    VStack(spacing: 5) {
                        Rectangle()
                            .fill(level.isLevel ? Color.yellow : Color.white.opacity(0.8))
                            .frame(width: 54, height: 2)
                            .rotationEffect(.degrees(level.rollErrorDegrees))
                        Text("Pitch \(Int(level.pitchDegrees.rounded()))°")
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    .rotationEffect(.degrees(level.horizonDegrees - level.rollErrorDegrees))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Horizon roll \(Int(level.rollErrorDegrees.rounded())) degrees, pitch \(Int(level.pitchDegrees.rounded())) degrees")
                }
            }
        }
        .allowsHitTesting(false)
        .onAppear { updateMotion() }
        .onDisappear { motion.stopDeviceMotionUpdates(); gravity = nil }
        .onChange(of: scenePhase) { _, _ in updateMotion() }
    }

    private func updateMotion() {
        motion.stopDeviceMotionUpdates()
        guard scenePhase == .active, motion.isDeviceMotionAvailable else { gravity = nil; return }
        motion.deviceMotionUpdateInterval = 1.0 / 25.0
        motion.startDeviceMotionUpdates(to: .main) { data, _ in gravity = data?.gravity }
    }
}
#endif
