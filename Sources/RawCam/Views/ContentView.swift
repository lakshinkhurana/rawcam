import SwiftUI

public struct ContentView: View {
    @Bindable public var state: CameraState
    public let engine: CameraEngine

    public init(state: CameraState, engine: CameraEngine) {
        self.state = state
        self.engine = engine
    }

    public var body: some View {
        ZStack {
            if state.isPermissionDenied {
                PermissionDeniedView()
            } else {
                CameraPreviewView(session: engine.session)
                    .ignoresSafeArea()

                VStack {
                    HStack {
                        fpsBadge

                        Spacer()

                        Button {
                            state.isDebugPanelPresented = true
                        } label: {
                            Image(systemName: "ladybug.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(10)
                                .background(Color.black.opacity(0.6))
                                .clipShape(Circle())
                        }
                        .accessibilityLabel("Diagnostics")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    if state.isInterrupted {
                        interruptionBanner
                    }

                    Spacer()
                }
            }
        }
        .sheet(isPresented: $state.isDebugPanelPresented) {
            DebugPanelView(telemetry: state.debugTelemetry, isPresented: $state.isDebugPanelPresented)
        }
    }

    private var fpsBadge: some View {
        HStack(spacing: 6) {
            Text(String(format: "Cam: %d fps | UI: %d fps", Int(state.cameraFPS.rounded()), Int(state.uiFPS.rounded())))
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundColor(.white)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.6))
        .cornerRadius(6)
    }

    private var interruptionBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.yellow)
            Text("Camera Interrupted")
                .font(.subheadline.bold())
                .foregroundColor(.white)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.85))
        .cornerRadius(8)
        .padding(.top, 8)
    }
}
