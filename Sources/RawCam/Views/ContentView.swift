#if canImport(UIKit)
import SwiftUI
import RawCamCore

public struct ContentView: View {
    @Bindable public var state: CameraState
    public let engine: CameraEngine

    private let springAnimation = Animation.spring(response: 0.35, dampingFraction: 0.8)

    public init(state: CameraState, engine: CameraEngine) {
        self.state = state
        self.engine = engine
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if state.isPermissionDenied {
                PermissionDeniedView()
            } else {
                VStack(spacing: 0) {
                    // Zone 1: Top Bar
                    topBar
                        .padding(.horizontal, 16)
                        .padding(.top, 4)

                    if state.isInterrupted {
                        interruptionBanner
                    }

                    if let warning = state.lensWarning {
                        warningBanner(text: warning)
                    }

                    // Zone 2: Viewfinder Container
                    GeometryReader { proxy in
                        let rect = calculatePreviewRect(
                            containerSize: proxy.size,
                            aspectRatio: state.selectedAspectRatio
                        )

                        ZStack {
                            Color.black

                            CameraPreviewView(session: engine.session)
                                .frame(width: rect.width, height: rect.height)
                                .clipped()
                                .animation(springAnimation, value: state.selectedAspectRatio)

                            // Transition mask concealing physical sensor swap latency
                            if state.isLensTransitioning {
                                ZStack {
                                    Rectangle()
                                        .fill(.ultraThinMaterial)
                                    Color.black.opacity(0.15)
                                }
                                .frame(width: rect.width, height: rect.height)
                                .transition(.opacity)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                    // Zone 3: Bottom Control Bar (Lenses & Framing)
                    bottomControlBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }
            }
        }
        .sheet(isPresented: $state.isDebugPanelPresented) {
            DebugPanelView(state: state, engine: engine)
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            fpsBadge

            apertureBadge

            Spacer()

            Button {
                state.isDebugPanelPresented = true
            } label: {
                Image(systemName: "ladybug.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(10)
                    .background(Color.white.opacity(0.15))
                    .clipShape(Circle())
            }
            .accessibilityLabel("Diagnostics")
        }
    }

    private var bottomControlBar: some View {
        VStack(spacing: 12) {
            LensSelectorView(state: state, engine: engine)

            aspectRatioSelector
        }
        .padding(.vertical, 4)
    }

    private var aspectRatioSelector: some View {
        HStack(spacing: 12) {
            ForEach(AspectRatio.allCases) { ratio in
                Button {
                    withAnimation(springAnimation) {
                        state.selectedAspectRatio = ratio
                    }
                } label: {
                    Text(ratio.rawValue)
                        .font(.system(size: 14, weight: state.selectedAspectRatio == ratio ? .bold : .medium))
                        .foregroundColor(state.selectedAspectRatio == ratio ? .yellow : .white.opacity(0.7))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(state.selectedAspectRatio == ratio ? Color.white.opacity(0.18) : Color.white.opacity(0.06))
                        )
                }
            }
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
        .background(Color.white.opacity(0.15))
        .cornerRadius(6)
    }

    private var apertureBadge: some View {
        HStack(spacing: 4) {
            Text(state.currentAperture)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundColor(.yellow)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.15))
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
        .padding(.top, 4)
    }

    private func warningBanner(text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.yellow)
            Text(text)
                .font(.caption.bold())
                .foregroundColor(.white)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.85))
        .cornerRadius(6)
        .padding(.top, 2)
    }
}
#endif
