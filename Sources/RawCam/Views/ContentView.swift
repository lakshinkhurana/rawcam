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

            if state.isInitialSetup {
                InitialSetupSplashView()
            } else if state.isPermissionDenied {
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

                    // Zone 2: Viewfinder Container (spans remaining safe-area height; bottom deck overlays cleanly)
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

                            // Deterministic dark dissolve transition mask (no .ultraThinMaterial)
                            Color.black
                                .opacity(state.isLensTransitioning ? 0.85 : 0.0)
                                .frame(width: rect.width, height: rect.height)
                                .animation(.easeInOut(duration: 0.15), value: state.isLensTransitioning)
                                .allowsHitTesting(false)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .overlay(alignment: .bottom) {
                        ZStack(alignment: .bottom) {
                            LinearGradient(
                                colors: [Color.clear, Color.black.opacity(0.55)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: 112)
                            .allowsHitTesting(false)

                            bottomControlBar
                                .padding(.horizontal, 12)
                                .padding(.bottom, 6)
                        }
                    }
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

    // Zone 3: Compact Translucent Bottom Control Deck (Exposure HUD + Side-by-Side Lenses & Aspect Ratio)
    private var bottomControlBar: some View {
        VStack(spacing: 8) {
            ExposureControlView(state: state, engine: engine)

            HStack(spacing: 6) {
                LensSelectorView(state: state, engine: engine)

                Spacer(minLength: 6)

                aspectRatioSelector
            }
        }
    }

    private var aspectRatioSelector: some View {
        HStack(spacing: 4) {
            ForEach(AspectRatio.allCases) { ratio in
                Button {
                    withAnimation(springAnimation) {
                        state.selectedAspectRatio = ratio
                    }
                } label: {
                    Text(ratio.rawValue)
                        .font(.system(size: 12, weight: state.selectedAspectRatio == ratio ? .bold : .medium))
                        .foregroundColor(state.selectedAspectRatio == ratio ? .yellow : .white.opacity(0.75))
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(
                            Capsule()
                                .fill(state.selectedAspectRatio == ratio ? Color.white.opacity(0.18) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.55))
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
        )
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

private struct InitialSetupSplashView: View {
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    .scaleEffect(1.2)
                Text("Setting up camera...")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
            }
        }
    }
}
#endif
