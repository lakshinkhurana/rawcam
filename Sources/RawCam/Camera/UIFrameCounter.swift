#if canImport(UIKit)
import QuartzCore

final class UIFrameCounter {
    private var displayLink: CADisplayLink?
    private var target: DisplayLinkTarget?
    private var frameCount: Int = 0
    private var lastCalculationTime: CFTimeInterval = 0
    private var onUpdate: ((Double) -> Void)?

    func start(onUpdate: @escaping (Double) -> Void) {
        stop()
        self.onUpdate = onUpdate
        self.frameCount = 0
        self.lastCalculationTime = CACurrentMediaTime()

        let linkTarget = DisplayLinkTarget { [weak self] timestamp in
            self?.tick(timestamp: timestamp)
        }
        self.target = linkTarget
        let link = CADisplayLink(target: linkTarget, selector: #selector(DisplayLinkTarget.step(link:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.displayLink = link
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        target = nil
        frameCount = 0
        lastCalculationTime = 0
    }

    private func tick(timestamp: CFTimeInterval) {
        frameCount += 1
        let elapsed = timestamp - lastCalculationTime
        if elapsed >= 0.5 {
            let fps = Double(frameCount) / elapsed
            frameCount = 0
            lastCalculationTime = timestamp
            onUpdate?(fps)
        }
    }

    deinit {
        displayLink?.invalidate()
    }
}

private final class DisplayLinkTarget: NSObject {
    private let action: (CFTimeInterval) -> Void

    init(action: @escaping (CFTimeInterval) -> Void) {
        self.action = action
        super.init()
    }

    @objc func step(link: CADisplayLink) {
        action(link.timestamp)
    }
}
#endif
