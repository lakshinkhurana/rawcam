#if canImport(UIKit)
import SwiftUI
import UIKit
import RawCamCore

public struct DebugPanelView: View {
    @Bindable public var state: CameraState
    public let engine: CameraEngine
    @State private var copied: Bool = false
    @State private var activeShare: DiagnosticShare?

    public init(state: CameraState, engine: CameraEngine) {
        self.state = state
        self.engine = engine
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("--- RAW Capture Pipeline (Brief 005) ---")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundColor(.yellow)

                        Picker(
                            "RAW Resolution",
                            selection: Binding(
                                get: { state.resolutionPreference },
                                set: { engine.setPhotoResolutionPreference($0) }
                            )
                        ) {
                            ForEach(PhotoResolutionPreference.allCases) { pref in
                                Text(pref == .maxSupported48MP ? "MAX" : "12 MP").tag(pref)
                            }
                        }
                        .pickerStyle(.segmented)
                        .disabled(!state.isRunning || state.isInterrupted || state.isCapturingPhoto || state.isLensTransitioning || state.pendingLens != nil)

                        Button(state.diagnosticArmed ? "Cancel armed diagnostic" : "Arm next Wide 1x / 2x diagnostic") {
                            engine.setDiagnosticArmed(!state.diagnosticArmed)
                        }
                        .disabled(state.isCapturingPhoto)
                        Text(state.diagnosticStatus)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.yellow)
                        ForEach(state.diagnostic1xFiles + state.diagnostic2xFiles, id: \.self) { url in
                            Button {
                                engine.beginDiagnosticShare(url)
                                activeShare = DiagnosticShare(url: url)
                            } label: { Label("Share \(url.lastPathComponent)", systemImage: "square.and.arrow.up") }
                        }
                        Button("Clear diagnostic files") { engine.clearDiagnosticFiles() }
                        Text("Share each file to Files or an app. Crop framing and destination saving require manual verification.")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)

                        Text(rawPipelineDiagnosticsBody)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.white)
                            .textSelection(.enabled)

                        if let fallback = state.suggestedFallbackDimensions {
                            Button {
                                engine.retryLastCaptureAt12MP()
                            } label: {
                                HStack {
                                    Image(systemName: "arrow.clockwise")
                                    Text("Retry at 12MP (\(fallback.width)x\(fallback.height))")
                                }
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.black)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color.yellow)
                                .cornerRadius(8)
                            }
                            .padding(.top, 4)
                        }

                        if !state.captureDiagnosticsLog.isEmpty {
                            Text(state.captureDiagnosticsLog)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.white.opacity(0.9))
                                .textSelection(.enabled)
                                .padding(.top, 4)
                        }
                    }
                    .padding(.bottom, 8)

                    VStack(alignment: .leading, spacing: 6) {
                        let metrics = timingMetricsLines
                        Text("--- Lens Swap & Timing Metrics ---")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundColor(.secondary)

                        Text(metrics.activeFormat)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.white)
                            .textSelection(.enabled)

                        Text(metrics.cacheStatus)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.white)

                        Text(metrics.reconfig)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.white)

                        Text(metrics.tapToFirstFrame)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(state.lastTapToFirstFrameMs < 350.0 || state.lastTapToFirstFrameMs == 0.0 ? .green : .yellow)

                        Text(metrics.frameDuration)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.white)
                    }
                    .padding(.bottom, 8)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("--- Manual Exposure Diagnostics ---")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundColor(.secondary)

                        Text(exposureDiagnosticsBody)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.white)
                            .textSelection(.enabled)

                        Toggle(
                            "Diagnostic: Allow Video HDR / GTM",
                            isOn: Binding(
                                get: { state.isDiagnosticVideoHDRAndGTMEnabled },
                                set: { engine.setDiagnosticVideoHDRAndGTMEnabled($0) }
                            )
                        )
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .tint(.yellow)
                        .foregroundColor(.yellow)
                        .padding(.top, 4)

                        Text("Tests unverified base-ISO (minISO) brightness hypothesis (OFF vs ON).")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                    .padding(.bottom, 8)

                    Button {
                        engine.generatePerLensReport()
                    } label: {
                        HStack {
                            Image(systemName: "camera.metering.matrix")
                            Text("Generate Per-Lens Report")
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.yellow)
                        .cornerRadius(8)
                    }
                    .padding(.bottom, 8)

                    if !state.perLensTelemetry.isEmpty {
                        Text("--- Per-Lens Diagnostic Report ---")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundColor(.yellow)

                        Text(state.perLensTelemetry)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.white)
                            .textSelection(.enabled)
                            .padding(.bottom, 12)
                    }

                    Text("--- Active Hardware Telemetry ---")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundColor(.secondary)

                    if state.debugTelemetry.isEmpty {
                        Text("No telemetry recorded yet.")
                            .font(.system(.body, design: .monospaced))
                            .foregroundColor(.secondary)
                    } else {
                        Text(state.debugTelemetry)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.white)
                            .textSelection(.enabled)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Camera Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        state.isDebugPanelPresented = false
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        let rawCaptureText = """
                        --- RAW Capture Pipeline (Brief 005) ---
                        \(rawPipelineDiagnosticsBody)
                        """

                        let metricsText = """
                        --- Lens Swap & Timing Metrics ---
                        \(timingMetricsBody)
                        """

                        let exposureText = """
                        --- Manual Exposure Diagnostics ---
                        \(exposureDiagnosticsBody)
                        """

                        let fullReport = [
                            rawCaptureText,
                            state.captureDiagnosticsLog.isEmpty ? nil : state.captureDiagnosticsLog,
                            metricsText,
                            exposureText,
                            state.perLensTelemetry.isEmpty ? nil : state.perLensTelemetry,
                            state.debugTelemetry.isEmpty ? nil : state.debugTelemetry
                        ].compactMap { $0 }.joined(separator: "\n\n")

                        UIPasteboard.general.string = fullReport
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                            copied = false
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            Text(copied ? "Copied" : "Copy")
                        }
                    }
                }
            }
        }
        .sheet(item: $activeShare) { share in
            DiagnosticShareSheet(url: share.url) { completed, error in
                engine.finishDiagnosticShare(share.url, completed: completed, error: error)
                activeShare = nil
            }
            .interactiveDismissDisabled()
        }
    }

    private var timingMetricsLines: (
        activeFormat: String,
        cacheStatus: String,
        reconfig: String,
        tapToFirstFrame: String,
        frameDuration: String
    ) {
        let reconfigMs = String(format: "%.1f", state.lastSessionReconfigMs)
        let hdrMs = String(format: "%.1f", state.lastPostCommitHDRMs)
        let probeMs = String(format: "%.1f", state.lastBayerNegotiationMs)
        let totalMs = String(format: "%.1f", state.lastTotalSwapMs)
        return (
            activeFormat: "Active Format: \(state.activeFormatSummary)",
            cacheStatus: "Bayer Cache Status: \(state.lastSwapCacheStatus)",
            reconfig: "Session Reconfig: \(reconfigMs) ms | HDR/GTM Lock: \(hdrMs) ms | Bayer Probe: \(probeMs) ms | Total Swap: \(totalMs) ms",
            tapToFirstFrame: "Tap -> First Frame: \(String(format: "%.1f", state.lastTapToFirstFrameMs)) ms (Target: < 350ms)",
            frameDuration: "Frame Duration Read-back: Min \(state.lastReadbackMinDuration), Max \(state.lastReadbackMaxDuration)"
        )
    }

    private var timingMetricsBody: String {
        let lines = timingMetricsLines
        return [
            lines.activeFormat,
            lines.cacheStatus,
            lines.reconfig,
            lines.tapToFirstFrame,
            lines.frameDuration
        ].joined(separator: "\n")
    }

    private var rawPipelineDiagnosticsBody: String {
        var lines: [String] = [
            "Resolution Preference: \(state.resolutionPreference.rawValue)",
            "isAppleProRAWEnabled: \(state.isAppleProRAWEnabled)",
            "Active Bayer RAW Format: \(state.activeBayerFormatDescription)",
            "Configured photoOutput.maxPhotoDimensions: \(state.configuredPhotoMaxDimensions)",
            "availableRawPhotoPixelFormatTypes: \(state.availableRawFormatsDebug)",
            "availableRawPhotoFileTypes: \(state.availableRawFileTypesDebug)",
            "supportedRawPhotoPixelFormatTypes(.dng): \(state.dngSupportedFormatsDebug)",
            "activeFormat.supportedMaxPhotoDimensions: \(state.supportedMaxPhotoDimsDebug)",
            "Bayer Dimension Probe: \(state.bayerDimensionProbeSummary.isEmpty ? "<none>" : state.bayerDimensionProbeSummary)",
            "photoConnection Rotation: \(String(format: "%.0f", state.photoConnectionRotationAngle)) deg | Scale: \(String(format: "%.2f", state.photoConnectionScaleFactor))",
            "Photos Add-Only Auth: \(state.photoAuthorizationStatusText) (Denied: \(state.photoPermissionDenied))"
        ]
        if let record = state.lastCaptureRecord {
            lines.append("Last Record Lens/Aspect/Zoom: \(record.lensName) | \(record.aspectRatio.rawValue) | \(String(format: "%.1fx", record.zoomFactor))")
            lines.append("Last Record Format: \(record.pixelFormatFourCC) | isBayerRAW: \(record.isBayerRAW) | ProRAW: \(record.isAppleProRAWEnabled)")
            lines.append("Last Record Requested: \(record.requestedDimensions.width)x\(record.requestedDimensions.height)")
            lines.append("Last Record Resolved: \(record.resolvedDimensions.width)x\(record.resolvedDimensions.height)")
            lines.append("Last Record Actual Buffer: \(record.actualBufferDimensions.width)x\(record.actualBufferDimensions.height)")
            lines.append("Last Record DNG Bytes: \(record.dngByteCount)")
            if let crop = record.appliedCrop {
                lines.append("Last Record Metadata Crop Target: (\(crop.originX), \(crop.originY)) \(crop.width)x\(crop.height) fullSensor=\(crop.isFullSensor) attached=\(record.dngCropMetadataAttached)")
            } else {
                lines.append("Last Record Metadata Crop Target: <none> attached=\(record.dngCropMetadataAttached)")
            }
            lines.append("Last Record Saved: \(record.savedToPhotos)\(record.errorMessage.map { " | Error: \($0)" } ?? "")")
        }
        return lines.joined(separator: "\n")
    }

    private var exposureDiagnosticsBody: String {
        let mode = state.exposureMode == .auto ? "AUTO" : "MANUAL"
        let liveISO = ExposureModel.formatISO(state.liveISO)
        let liveShutter = ExposureModel.formatShutterSpeed(seconds: state.liveDurationSeconds)
        let targetISO = ExposureModel.formatISO(state.targetISO)
        let targetShutter = ExposureModel.formatShutterSpeed(seconds: state.targetDurationSeconds)
        let readbackISO = ExposureModel.formatISO(state.readbackISO)
        let readbackShutter = ExposureModel.formatShutterSpeed(seconds: state.readbackDurationSeconds)
        let minISO = String(format: "%.0f", state.exposureLimits.minISO)
        let maxISO = String(format: "%.0f", state.exposureLimits.maxISO)
        let minShutter = ExposureModel.formatShutterSpeed(seconds: state.exposureLimits.minDurationSeconds)
        let maxShutter = ExposureModel.formatShutterSpeed(seconds: state.exposureLimits.maxDurationSeconds)
        let rawAperture = String(format: "%.3f", state.rawApertureValue)
        let targetOffset = String(format: "%+.2f EV", state.exposureTargetOffset)
        let intervalMs = String(format: "%.1f", state.lastExposureApplyIntervalMs)

        return """
        Mode: \(mode)
        Live: \(liveISO) | \(liveShutter)
        Target: \(targetISO) | \(targetShutter)
        Read-back: \(readbackISO) (\(String(format: "%.1f", state.readbackISO))) | \(readbackShutter) (\(String(format: "%.2f", state.readbackDurationSeconds * 1000.0)) ms)
        Active Limits ISO: \(minISO) - \(maxISO)
        Active Limits Shutter: \(minShutter) - \(maxShutter) (cap: 1/30s)
        Raw lensAperture: \(rawAperture) (\(state.currentAperture))
        Exposure Target Offset: \(targetOffset)
        Exposure Lock Count: \(state.exposureLockCount)
        Last Apply Interval: \(intervalMs) ms
        Diagnostic Allow Video HDR / GTM: \(state.isDiagnosticVideoHDRAndGTMEnabled)
        Video HDR Enabled (Read-back): \(state.isVideoHDREnabled)
        Global Tone Mapping Enabled (Read-back): \(state.isGlobalToneMappingEnabled)
        Post-Toggle Bayer RAW Available: \(state.postToggleBayerRAWAvailable)
        Frame Duration Lock (Post-Toggle): Min \(state.lastReadbackMinDuration), Max \(state.lastReadbackMaxDuration)
        """
    }
}
private struct DiagnosticShare: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct DiagnosticShareSheet: UIViewControllerRepresentable {
    let url: URL
    let completion: (Bool, Error?) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, error in
            completion(completed, error)
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
