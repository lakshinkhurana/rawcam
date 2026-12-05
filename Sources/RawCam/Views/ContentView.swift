#if canImport(UIKit)
import SwiftUI
import UIKit
import RawCamCore

enum MeasuredDeckRow: Hashable, Sendable {
    case compactHUD
    case bottomRow
    case shutterRow
}

struct DeckRowHeightsPreferenceKey: PreferenceKey {
    static let defaultValue: [MeasuredDeckRow: CGFloat] = [:]

    static func reduce(value: inout [MeasuredDeckRow: CGFloat], nextValue: () -> [MeasuredDeckRow: CGFloat]) {
        for (row, height) in nextValue() where height.isFinite && height > 0 {
            value[row] = height
        }
    }
}

extension View {
    func measureDeckRowHeight(_ row: MeasuredDeckRow) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: DeckRowHeightsPreferenceKey.self,
                    value: [row: proxy.size.height]
                )
            }
        )
    }
}

public struct ContentView: View {
    @Bindable public var state: CameraState
    public let engine: CameraEngine

    @ObservedObject private var latestCapture = LatestCapture.shared
    @State private var showingCaptureReview = false
    @State private var compactHUDHeight: CGFloat = 27.0
    @State private var bottomRowHeight: CGFloat = 38.0
    @State private var shutterRowHeight: CGFloat = 64.0
    @State private var showCaptureSummaryToast: Bool = false
    @State private var toastHideToken: Int = 0
    @State private var previewReference = PreviewReference()
    @State private var focusMarker: CGPoint?
    @State private var focusSequence = 0
    @State private var aspectTransitionSequence = 0
    @State private var isAspectTransitioning = false

    private let springAnimation = Animation.spring(response: 0.35, dampingFraction: 0.8)

    private var collapsedBottomDeckInset: CGFloat {
        compactHUDHeight + 8.0 + bottomRowHeight + 8.0 + shutterRowHeight + 6.0
    }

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

                    // Zone 2: Viewfinder Container (spans remaining safe-area height; bottom deck overlays cleanly)
                    GeometryReader { proxy in
                        let rect = calculatePreviewRect(
                            containerSize: proxy.size,
                            aspectRatio: state.selectedAspectRatio,
                            bottomOverlayInset: collapsedBottomDeckInset
                        )

                        ZStack(alignment: .topLeading) {
                            Color.black

                            ZStack {
                                CameraPreviewView(session: engine.session, reference: previewReference)
                                    .scaleEffect(state.selectedLens.zoomFactor)
                                    .allowsHitTesting(false)

                                // Deterministic dark dissolve transition mask (no .ultraThinMaterial)
                                Color.black
                                    .opacity(state.isLensTransitioning ? 0.85 : 0.0)
                                    .animation(.easeInOut(duration: 0.15), value: state.isLensTransitioning)
                                    .allowsHitTesting(false)

                                Canvas { context, size in
                                    var grid = Path()
                                    for fraction in [CGFloat(1.0 / 3.0), CGFloat(2.0 / 3.0)] {
                                        grid.move(to: CGPoint(x: size.width * fraction, y: 0))
                                        grid.addLine(to: CGPoint(x: size.width * fraction, y: size.height))
                                        grid.move(to: CGPoint(x: 0, y: size.height * fraction))
                                        grid.addLine(to: CGPoint(x: size.width, y: size.height * fraction))
                                    }
                                    context.stroke(grid, with: .color(.white.opacity(0.35)), lineWidth: 0.5)
                                }
                                .allowsHitTesting(false)

                                ViewfinderLevel()
                                    .allowsHitTesting(false)

                                Color.clear
                                    .contentShape(Rectangle())
                                    .gesture(SpatialTapGesture().onEnded { value in
                                        requestFocus(at: value.location, size: rect.size)
                                    })
                                    .accessibilityElement()
                                    .accessibilityLabel("Viewfinder")
                                    .accessibilityAction(named: "Focus center") {
                                        requestFocus(at: CGPoint(x: rect.width / 2, y: rect.height / 2), size: rect.size)
                                    }

                                if let focusMarker {
                                    RoundedRectangle(cornerRadius: 3)
                                        .stroke(Color.yellow, lineWidth: 1.5)
                                        .frame(width: 56, height: 56)
                                        .position(focusMarker)
                                        .allowsHitTesting(false)
                                }

                                // Viewfinder shutter blink overlay
                                Color.black
                                    .opacity(state.isShutterFlashVisible ? 0.7 : 0.0)
                                    .animation(.easeOut(duration: 0.12), value: state.isShutterFlashVisible)
                                    .allowsHitTesting(false)
                            }
                            .frame(width: rect.width, height: rect.height)
                            .clipped()
                            .offset(x: rect.origin.x, y: rect.origin.y)
                            .animation(springAnimation, value: state.selectedAspectRatio)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .overlay(alignment: .top) {
                        captureStatusOverlay
                            .padding(.top, 8)
                            .padding(.horizontal, 12)
                    }
                    .overlay(alignment: .bottom) {
                        ZStack(alignment: .bottom) {
                            LinearGradient(
                                colors: [Color.clear, Color.black.opacity(0.6)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: 176)
                            .allowsHitTesting(false)

                            bottomControlBar
                                .padding(.horizontal, 12)
                                .padding(.bottom, 6)
                        }
                    }
                }
                .onPreferenceChange(DeckRowHeightsPreferenceKey.self) { heights in
                    if let h = heights[.compactHUD], h.isFinite, h > 0, h != compactHUDHeight {
                        compactHUDHeight = h
                    }
                    if let h = heights[.bottomRow], h.isFinite, h > 0, h != bottomRowHeight {
                        bottomRowHeight = h
                    }
                    if let h = heights[.shutterRow], h.isFinite, h > 0, h != shutterRowHeight {
                        shutterRowHeight = h
                    }
                }
                .onChange(of: state.selectedAspectRatio) { _, _ in clearFocusMarker() }
                .onChange(of: state.selectedLens) { _, _ in clearFocusMarker() }
                .onChange(of: state.pendingLens) { _, _ in clearFocusMarker() }
                .onChange(of: state.captureToastSequence) { _, _ in
                    guard state.lastCaptureSummary != nil else {
                        showCaptureSummaryToast = false
                        return
                    }
                    toastHideToken += 1
                    let currentToken = toastHideToken
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showCaptureSummaryToast = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                        if toastHideToken == currentToken {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showCaptureSummaryToast = false
                            }
                        }
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showingCaptureReview) { CaptureReviewView() }
        .sheet(isPresented: $state.isDebugPanelPresented) {
            DebugPanelView(state: state, engine: engine)
        }
    }

    private func clearFocusMarker() {
        focusSequence += 1
        focusMarker = nil
    }

    private func requestFocus(at point: CGPoint, size: CGSize) {
        clearFocusMarker()
        guard state.isRunning, !state.isInterrupted, !state.isCapturingPhoto,
              !state.isLensTransitioning, state.pendingLens == nil, !isAspectTransitioning,
              let layer = previewReference.view?.previewLayer,
              let layerPoint = previewLayerPoint(
                  for: point, viewportSize: size, layerBounds: layer.bounds,
                  scale: state.selectedLens.zoomFactor
              ) else { return }
        let devicePoint = layer.captureDevicePointConverted(fromLayerPoint: layerPoint)
        let sequence = focusSequence
        engine.focus(at: devicePoint) { accepted in
            guard accepted, sequence == focusSequence else { return }
            focusMarker = point
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if sequence == focusSequence { focusMarker = nil }
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            fpsBadge

            apertureBadge

            Spacer(minLength: 0)

            Menu {
                Picker("RAW Resolution", selection: Binding(
                    get: { state.resolutionPreference },
                    set: { engine.setPhotoResolutionPreference($0) }
                )) {
                    Text("MAX").tag(PhotoResolutionPreference.maxSupported48MP)
                    Text("12 MP").tag(PhotoResolutionPreference.standard12MP)
                }
            } label: {
                Text(state.resolutionPreference == .maxSupported48MP ? "MAX" : "12 MP")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(Color.white.opacity(0.15))
                    .clipShape(Capsule())
            }
            .disabled(!state.isRunning || state.isInterrupted || state.isCapturingPhoto || state.isLensTransitioning || state.pendingLens != nil)
            .accessibilityLabel("RAW resolution")
            .accessibilityValue(state.resolutionPreference == .maxSupported48MP ? "MAX" : "12 megapixels")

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

    // Zone 3: Compact Translucent Bottom Control Deck (Exposure HUD + Side-by-Side Lenses & Aspect Ratio + Shutter)
    private var bottomControlBar: some View {
        VStack(spacing: 8) {
            ExposureControlView(state: state, engine: engine)

            HStack(spacing: 6) {
                LensSelectorView(state: state, engine: engine)

                Spacer(minLength: 6)

                aspectRatioSelector
            }
            .measureDeckRowHeight(.bottomRow)

            shutterRow
                .measureDeckRowHeight(.shutterRow)
        }
    }

    private var shutterRow: some View {
        HStack {
            Spacer()
            Button { showingCaptureReview = true } label: {
                Group {
                    if let thumbnail = latestCapture.thumbnail {
                        Image(uiImage: thumbnail).resizable().scaledToFill()
                    } else {
                        Image(systemName: "photo")
                            .foregroundColor(.white.opacity(0.7))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.white.opacity(0.12))
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .disabled(!latestCapture.hasCapture)
            .accessibilityLabel("Review last capture")
            Spacer()
            Button {
                let feedback = UIImpactFeedbackGenerator(style: .medium)
                feedback.impactOccurred()
                engine.capturePhoto()
            } label: {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(state.isRunning ? 0.95 : 0.45), lineWidth: 3)
                        .frame(width: 64, height: 64)

                    Circle()
                        .fill(state.isCapturingPhoto ? Color.yellow.opacity(0.85) : Color.white)
                        .frame(width: 52, height: 52)
                        .scaleEffect(state.isCapturingPhoto ? 0.88 : 1.0)
                        .animation(.easeInOut(duration: 0.12), value: state.isCapturingPhoto)

                    if state.isCapturingPhoto {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: .black))
                            .scaleEffect(0.85)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(state.isCapturingPhoto || !state.isRunning)
            .accessibilityLabel("Capture Bayer RAW Photo")
            Spacer()
            Color.clear.frame(width: 48, height: 48).allowsHitTesting(false)
            Spacer()
        }
    }

    @ViewBuilder
    private var captureStatusOverlay: some View {
        if let errorText = state.lastCaptureError {
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.yellow)
                        .font(.system(size: 12))

                    Text(errorText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                        .lineLimit(2)

                    Button {
                        state.lastCaptureError = nil
                        state.suggestedFallbackDimensions = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                }

                if state.photoPermissionDenied || state.suggestedFallbackDimensions != nil {
                    HStack(spacing: 8) {
                        if state.photoPermissionDenied {
                            Button {
                                if let url = URL(string: UIApplication.openSettingsURLString),
                                   UIApplication.shared.canOpenURL(url) {
                                    UIApplication.shared.open(url)
                                }
                            } label: {
                                Text("Open Settings")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.black)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Color.yellow)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        if state.suggestedFallbackDimensions != nil {
                            Button {
                                engine.retryLastCaptureAt12MP()
                            } label: {
                                Text("Retry at 12MP")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.black)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Color.white)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.75))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.red.opacity(0.7), lineWidth: 0.9)
            )
        } else if showCaptureSummaryToast, let summary = state.lastCaptureSummary {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
                    .font(.system(size: 12))
                Text(summary)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.68))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.white.opacity(0.18), lineWidth: 0.75)
            )
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.15)) {
                    showCaptureSummaryToast = false
                }
            }
        }
    }

    private var aspectRatioSelector: some View {
        HStack(spacing: 4) {
            ForEach(AspectRatio.allCases) { ratio in
                Button {
                    guard state.selectedAspectRatio != ratio else { return }
                    aspectTransitionSequence += 1
                    let sequence = aspectTransitionSequence
                    isAspectTransitioning = true
                    clearFocusMarker()
                    withAnimation(springAnimation, completionCriteria: .removed) {
                        state.selectedAspectRatio = ratio
                    } completion: {
                        if sequence == aspectTransitionSequence { isAspectTransitioning = false }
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
#endif
