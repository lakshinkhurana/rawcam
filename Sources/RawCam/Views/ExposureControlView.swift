#if canImport(UIKit)
import SwiftUI
import RawCamCore

public struct ExposureControlView: View {
    @Bindable public var state: CameraState
    public let engine: CameraEngine

    @State private var isExpanded: Bool = false
    @State private var isDraggingShutter: Bool = false
    @State private var shutterDragPosition: Double = 0.0

    public init(state: CameraState, engine: CameraEngine) {
        self.state = state
        self.engine = engine
    }

    private var displayedISO: Float {
        state.exposureMode == .manual ? state.targetISO : state.liveISO
    }

    private var displayedDuration: Double {
        state.exposureMode == .manual ? state.targetDurationSeconds : state.liveDurationSeconds
    }

    private var isoBinding: Binding<Double> {
        Binding<Double>(
            get: {
                ExposureModel.normalizedPosition(forISO: displayedISO, limits: state.exposureLimits)
            },
            set: { newPosition in
                let newISO = ExposureModel.iso(forNormalized: newPosition, limits: state.exposureLimits)
                let durationToApply: Double
                if state.exposureMode == .auto {
                    durationToApply = ExposureModel.clampDurationSeconds(
                        state.liveDurationSeconds,
                        limits: state.exposureLimits
                    )
                } else {
                    durationToApply = ExposureModel.clampDurationSeconds(
                        state.targetDurationSeconds,
                        limits: state.exposureLimits
                    )
                }
                state.exposureMode = .manual
                state.targetISO = newISO
                state.targetDurationSeconds = durationToApply
                engine.setManualExposure(iso: newISO, durationSeconds: durationToApply)
            }
        )
    }

    private var shutterBinding: Binding<Double> {
        Binding<Double>(
            get: {
                if isDraggingShutter {
                    return shutterDragPosition
                }
                return ExposureModel.normalizedPosition(
                    forDuration: displayedDuration,
                    limits: state.exposureLimits
                )
            },
            set: { newPosition in
                shutterDragPosition = newPosition
                let newDuration = ExposureModel.durationSeconds(
                    forNormalized: newPosition,
                    limits: state.exposureLimits
                )
                let isoToApply: Float
                if state.exposureMode == .auto {
                    isoToApply = ExposureModel.clampISO(state.liveISO, limits: state.exposureLimits)
                } else {
                    isoToApply = ExposureModel.clampISO(state.targetISO, limits: state.exposureLimits)
                }
                state.exposureMode = .manual
                state.targetISO = isoToApply
                state.targetDurationSeconds = newDuration
                engine.setManualExposure(iso: isoToApply, durationSeconds: newDuration)
            }
        )
    }

    public var body: some View {
        VStack(spacing: 6) {
            if isExpanded {
                expandedControls
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            compactHUDStrip
        }
    }

    private var compactHUDStrip: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Text(state.exposureMode == .auto ? "AUTO" : "M")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(state.exposureMode == .auto ? .white : .black)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(state.exposureMode == .auto ? Color.white.opacity(0.18) : Color.yellow)
                        .cornerRadius(4)

                    Text(ExposureModel.formatISO(displayedISO))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)

                    Text(ExposureModel.formatShutterSpeed(seconds: displayedDuration))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)

                    // Strictly read-only physical aperture (no simulated aperture control)
                    Text(state.currentAperture)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(.yellow)

                    Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.white.opacity(0.75))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.12))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            if state.exposureMode == .manual {
                Button {
                    isDraggingShutter = false
                    engine.setAutoExposure()
                } label: {
                    Text("AUTO")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.yellow)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.12))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var expandedControls: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text("ISO")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(width: 48, alignment: .leading)

                Slider(value: isoBinding, in: 0.0...1.0)
                    .tint(.yellow)

                Text("\(Int(ExposureModel.clampISO(displayedISO, limits: state.exposureLimits).rounded()))")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                    .frame(width: 46, alignment: .trailing)
            }

            HStack(spacing: 8) {
                Text("SHUTTER")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(width: 48, alignment: .leading)

                Slider(
                    value: shutterBinding,
                    in: 0.0...1.0,
                    onEditingChanged: { editing in
                        if editing {
                            shutterDragPosition = ExposureModel.normalizedPosition(
                                forDuration: displayedDuration,
                                limits: state.exposureLimits
                            )
                            isDraggingShutter = true
                        } else {
                            isDraggingShutter = false
                        }
                    }
                )
                .tint(.yellow)

                Text(ExposureModel.formatShutterSpeed(seconds: displayedDuration))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                    .frame(width: 46, alignment: .trailing)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.08))
        .cornerRadius(12)
    }
}
#endif
