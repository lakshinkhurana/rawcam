#if canImport(UIKit)
import SwiftUI
import RawCamCore

public struct ExposureControlView: View {
    @Bindable public var state: CameraState
    public let engine: CameraEngine

    @State private var isExpanded: Bool = false
    @State private var isDraggingISO: Bool = false
    @State private var isoDragPosition: Double = 0.0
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

    private func applyManualExposureUpdate(iso: Float?, durationSeconds: Double?) {
        let targetISO = ExposureModel.clampISO(
            iso ?? (state.exposureMode == .auto ? state.liveISO : state.targetISO),
            limits: state.exposureLimits
        )
        let targetDuration = ExposureModel.clampDurationSeconds(
            durationSeconds ?? (state.exposureMode == .auto ? state.liveDurationSeconds : state.targetDurationSeconds),
            limits: state.exposureLimits
        )
        state.exposureMode = .manual
        state.targetISO = targetISO
        state.targetDurationSeconds = targetDuration
        engine.setManualExposure(iso: targetISO, durationSeconds: targetDuration)
    }

    private var isoBinding: Binding<Double> {
        Binding<Double>(
            get: {
                if isDraggingISO {
                    return isoDragPosition
                }
                return ExposureModel.normalizedPosition(forISO: displayedISO, limits: state.exposureLimits)
            },
            set: { newPosition in
                isoDragPosition = newPosition
                let newISO = ExposureModel.iso(forNormalized: newPosition, limits: state.exposureLimits)
                applyManualExposureUpdate(iso: newISO, durationSeconds: nil)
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
                applyManualExposureUpdate(iso: nil, durationSeconds: newDuration)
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
                .measureDeckRowHeight(.compactHUD)
        }
    }

    private var compactHUDStrip: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Text(state.exposureMode == .auto ? "AUTO" : "M")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(state.exposureMode == .auto ? .white : .black)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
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
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.55))
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)

            if state.exposureMode == .manual {
                Button {
                    isDraggingISO = false
                    isDraggingShutter = false
                    engine.setAutoExposure()
                } label: {
                    Text("AUTO")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.yellow)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var expandedControls: some View {
        VStack(spacing: 6) {
            exposureSliderRow(
                title: "ISO",
                value: isoBinding,
                readout: "\(Int(ExposureModel.clampISO(displayedISO, limits: state.exposureLimits).rounded()))",
                currentNormalized: {
                    ExposureModel.normalizedPosition(forISO: displayedISO, limits: state.exposureLimits)
                },
                isDragging: $isDraggingISO,
                dragPosition: $isoDragPosition
            )

            exposureSliderRow(
                title: "SHUTTER",
                value: shutterBinding,
                readout: ExposureModel.formatShutterSpeed(seconds: displayedDuration),
                currentNormalized: {
                    ExposureModel.normalizedPosition(forDuration: displayedDuration, limits: state.exposureLimits)
                },
                isDragging: $isDraggingShutter,
                dragPosition: $shutterDragPosition
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.65))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
        )
        .onDisappear {
            isDraggingISO = false
            isDraggingShutter = false
        }
    }

    private func exposureSliderRow(
        title: String,
        value: Binding<Double>,
        readout: String,
        currentNormalized: @escaping () -> Double,
        isDragging: Binding<Bool>,
        dragPosition: Binding<Double>
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(.white.opacity(0.7))
                .frame(width: 48, alignment: .leading)

            Slider(
                value: value,
                in: 0.0...1.0,
                onEditingChanged: { editing in
                    if editing {
                        dragPosition.wrappedValue = currentNormalized()
                        isDragging.wrappedValue = true
                    } else {
                        isDragging.wrappedValue = false
                    }
                }
            )
            .tint(.yellow)

            Text(readout)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(.white)
                .frame(width: 46, alignment: .trailing)
        }
    }
}
#endif
