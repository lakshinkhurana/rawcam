#if canImport(UIKit)
import QuartzCore

final class UIFrameCounter: NSObject, @unchecked Sendable {
    private var displayLink: CADisplayLink?
    private var frameCount: Int = 0
    private var lastCalculationTime: CFTimeInterval = 0
    private var onUpdate: ((Double) -> Void)?

    func start(onUpdate: @escaping (Double) -> Void) {
        stop()
        self.onUpdate = onUpdate
        self.frameCount = 0
        self.lastCalculationTime = CACurrentMediaTime()

        let link = CADisplayLink(target: self, selector: #selector(step(link:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.displayLink = link
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        onUpdate = nil
        frameCount = 0
        lastCalculationTime = 0
    }

    @objc private func step(link: CADisplayLink) {
        frameCount += 1
        let elapsed = link.timestamp - lastCalculationTime
        if elapsed >= 0.5 {
            let fps = Double(frameCount) / elapsed
            frameCount = 0
            lastCalculationTime = link.timestamp
            onUpdate?(fps)
        }
    }

    deinit {
        displayLink?.invalidate()
    }
}
#endif
