#if canImport(UIKit)
import AVFoundation

final class CameraFrameCounter: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private var frameCount: Int = 0
    private var lastCalculationTime: CFAbsoluteTime = 0
    private var onFPSUpdate: ((Double) -> Void)?

    init(onFPSUpdate: ((Double) -> Void)? = nil) {
        self.onFPSUpdate = onFPSUpdate
        super.init()
    }

    func setUpdateHandler(_ handler: @escaping (Double) -> Void) {
        self.onFPSUpdate = handler
    }

    func reset() {
        frameCount = 0
        lastCalculationTime = CFAbsoluteTimeGetCurrent()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // Zero pixel processing - only count frame arrival cadence
        frameCount += 1
        let now = CFAbsoluteTimeGetCurrent()
        if lastCalculationTime == 0 {
            lastCalculationTime = now
            return
        }

        let elapsed = now - lastCalculationTime
        if elapsed >= 0.5 {
            let fps = Double(frameCount) / elapsed
            frameCount = 0
            lastCalculationTime = now
            onFPSUpdate?(fps)
        }
    }
}
#endif
