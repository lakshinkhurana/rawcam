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

                        let fullReport = [
                            metricsText,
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
}
#endif
