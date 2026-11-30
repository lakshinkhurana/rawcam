#if canImport(UIKit)
import SwiftUI
import UIKit
import RawCamCore

public struct DebugPanelView: View {
    @Bindable public var state: CameraState
    public let engine: CameraEngine
    @State private var copied: Bool = false

    public init(state: CameraState, engine: CameraEngine) {
        self.state = state
        self.engine = engine
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("--- Lens Swap & Timing Metrics ---")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundColor(.secondary)

                        Text("Session Reconfig: \(String(format: "%.1f", state.lastSessionReconfigMs)) ms")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.white)

                        Text("Tap -> First Frame: \(String(format: "%.1f", state.lastTapToFirstFrameMs)) ms (Target: < 350ms)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(state.lastTapToFirstFrameMs < 350.0 || state.lastTapToFirstFrameMs == 0.0 ? .green : .yellow)

                        Text("Frame Duration Read-back: Min \(state.lastReadbackMinDuration), Max \(state.lastReadbackMaxDuration)")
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
                        let metricsText = """
                        --- Lens Swap & Timing Metrics ---
                        Session Reconfig: \(String(format: "%.1f", state.lastSessionReconfigMs)) ms
                        Tap -> First Frame: \(String(format: "%.1f", state.lastTapToFirstFrameMs)) ms (Target: < 350ms)
                        Frame Duration Read-back: Min \(state.lastReadbackMinDuration), Max \(state.lastReadbackMaxDuration)
                        """

                        let exposureText = """
                        --- Manual Exposure Diagnostics ---
                        \(exposureDiagnosticsBody)
                        """

                        let fullReport = [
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
#endif
