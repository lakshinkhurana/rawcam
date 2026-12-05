#if canImport(UIKit)
import SwiftUI
import CoreMotion

struct ViewfinderLevel: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var motion = CMMotionManager()
    @State private var gravity: CMAcceleration?

    var body: some View {
        Group {
            if let g = gravity, g.x.isFinite, g.y.isFinite, g.z.isFinite,
               hypot(hypot(g.x, g.y), g.z) > 0.5 {
                let horizontal = hypot(g.x, g.y)
                if horizontal < 0.35 {
                    let distance = hypot(g.x, g.y)
                    Image(systemName: "plus.circle")
                        .foregroundStyle(distance < 0.05 ? .yellow : .white.opacity(0.8))
                        .offset(x: g.x * 35, y: -g.y * 35)
                        .accessibilityLabel(distance < 0.05 ? "Phone is level" : "Phone is tilted")
                } else {
                    let angle = atan2(g.x, -g.y) * 180 / .pi
                    let pitch = asin(max(-1, min(1, g.z))) * 180 / .pi
                    VStack(spacing: 5) {
                        Rectangle()
                            .fill(abs(angle) < 2 ? Color.yellow : Color.white.opacity(0.8))
                            .frame(width: 54, height: 2)
                            .rotationEffect(.degrees(angle))
                        Text("Pitch \(Int(pitch.rounded()))°")
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Horizon roll \(Int(angle.rounded())) degrees, pitch \(Int(pitch.rounded())) degrees")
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
