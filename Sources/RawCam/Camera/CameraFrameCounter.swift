#if canImport(UIKit)
import AVFoundation
import Foundation
import QuartzCore
import RawCamCore

final class CameraFrameCounter: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var frameCount: Int = 0
    private var lastCalculationTime: CFAbsoluteTime = 0
    private var onFPSUpdate: ((Double) -> Void)?

    // Swap token tracking for first-frame reveal
    private var activeSwapToken: Int = 0
    private var pendingSwapToken: Int? = nil
    private var pendingTapTimestamp: CFTimeInterval = 0
    private var pendingOption: LensOption? = nil
    private var onFirstFrameReceived: ((Int, LensOption, Double) -> Void)?

    init(onFPSUpdate: ((Double) -> Void)? = nil) {
        self.onFPSUpdate = onFPSUpdate
        super.init()
    }

    func setUpdateHandler(_ handler: @escaping (Double) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        self.onFPSUpdate = handler
    }

    func setFirstFrameHandler(_ handler: @escaping (Int, LensOption, Double) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        self.onFirstFrameReceived = handler
    }

    func setPendingSwap(token: Int, tapTimestamp: CFTimeInterval, option: LensOption) {
        lock.lock()
        defer { lock.unlock() }
        self.pendingSwapToken = token
        self.activeSwapToken = token
        self.pendingTapTimestamp = tapTimestamp
        self.pendingOption = option
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        frameCount = 0
        lastCalculationTime = CFAbsoluteTimeGetCurrent()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        var firstFrameCallback: ((Int, LensOption, Double) -> Void)?
        var firstFrameData: (Int, LensOption, Double)?

        lock.lock()
        if let token = pendingSwapToken, token == activeSwapToken, let option = pendingOption {
            let now = CACurrentMediaTime()
            let tapToFirstFrameMs = (now - pendingTapTimestamp) * 1000.0
            pendingSwapToken = nil
            pendingOption = nil
            firstFrameCallback = onFirstFrameReceived
            firstFrameData = (token, option, tapToFirstFrameMs)
        }

        frameCount += 1
        let now = CFAbsoluteTimeGetCurrent()
        if lastCalculationTime == 0 {
            lastCalculationTime = now
            lock.unlock()
            if let cb = firstFrameCallback, let data = firstFrameData {
                cb(data.0, data.1, data.2)
            }
            return
        }

        let elapsed = now - lastCalculationTime
        var fpsUpdateCallback: ((Double) -> Void)?
        var calculatedFPS: Double?

        if elapsed >= 0.5 {
            let fps = Double(frameCount) / elapsed
            frameCount = 0
            lastCalculationTime = now
            fpsUpdateCallback = onFPSUpdate
            calculatedFPS = fps
        }
        lock.unlock()

        if let cb = firstFrameCallback, let data = firstFrameData {
            cb(data.0, data.1, data.2)
        }
        if let cb = fpsUpdateCallback, let fps = calculatedFPS {
            cb(fps)
        }
    }
}
#endif
