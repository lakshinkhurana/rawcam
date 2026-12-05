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
    @State private var draggingWhiteBalance = false
    @State private var whiteBalanceTarget: Double = 5000
    @State private var draggingFocus = false
    @State private var focusTarget: Double = 0.5
    @State private var whiteBalanceToken: ManualControlToken?
    @State private var focusToken: ManualControlToken?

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

            manualRow(
                title: "WB", mode: state.whiteBalanceMode,
                autoSupported: state.whiteBalanceAutoSupported,
                manualSupported: state.whiteBalanceManualSupported,
                value: Double(state.whiteBalanceTemperature), range: 2500...8000,
                readout: "\(Int(state.whiteBalanceTemperature.rounded())) K",
                dragging: $draggingWhiteBalance, target: $whiteBalanceTarget,
                token: $whiteBalanceToken, pending: state.whiteBalancePending,
                accessibilityName: "White balance temperature",
                setAuto: { engine.setWhiteBalance(temperature: nil) },
                startManual: { engine.setWhiteBalance(temperature: nil, manual: true) },
                setManual: { engine.setWhiteBalance(temperature: Float($0), token: $1) }
            )
            manualRow(
                title: "FOCUS", mode: state.focusMode,
                autoSupported: state.focusAutoSupported,
                manualSupported: state.focusManualSupported,
                value: Double(state.focusPosition), range: 0...1,
                readout: String(format: "%.2f", state.focusPosition),
                dragging: $draggingFocus, target: $focusTarget,
                token: $focusToken, pending: state.focusPending,
                accessibilityName: "Focus, near to far",
                setAuto: { engine.setFocus(position: nil) },
                startManual: { engine.setFocus(position: nil, manual: true) },
                setManual: { engine.setFocus(position: Float($0), token: $1) }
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
            draggingWhiteBalance = false
            draggingFocus = false
        }
    }

    private func manualRow(
        title: String, mode: String, autoSupported: Bool, manualSupported: Bool,
        value: Double, range: ClosedRange<Double>, readout: String,
        dragging: Binding<Bool>, target: Binding<Double>,
        token: Binding<ManualControlToken?>, pending: Bool,
        accessibilityName: String, setAuto: @escaping () -> Void,
        startManual: @escaping () -> Void, setManual: @escaping (Double, ManualControlToken) -> Void
    ) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                Text(title).frame(width: 48, alignment: .leading)
                Button("Auto", action: setAuto).disabled(!autoSupported || pending)
                Button("Manual", action: startManual)
                    .disabled(!manualSupported || pending)
                Text(pending ? "Applying…" : mode).foregroundColor(.yellow)
                Spacer(minLength: 0)
                Text(!manualSupported && !autoSupported ? "Unavailable" : mode == "Manual" ? readout : "")
            }
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundColor(.white)
            if manualSupported && mode == "Manual" && !pending {
                HStack(spacing: 4) {
                    if title == "FOCUS" { Text("Near") }
                    Slider(value: Binding(
                        get: { dragging.wrappedValue ? target.wrappedValue : min(max(value, range.lowerBound), range.upperBound) },
                        set: { newValue in
                            target.wrappedValue = newValue
                            if !dragging.wrappedValue {
                                setManual(newValue, engine.manualControlToken())
                            }
                        }
                    ), in: range, onEditingChanged: { editing in
                        if editing {
                            token.wrappedValue = engine.manualControlToken()
                            target.wrappedValue = min(max(value, range.lowerBound), range.upperBound)
                            dragging.wrappedValue = true
                        } else if dragging.wrappedValue {
                            dragging.wrappedValue = false
                            if let interaction = token.wrappedValue { setManual(target.wrappedValue, interaction) }
                            token.wrappedValue = nil
                        }
                    })
                    .tint(.yellow)
                    if title == "FOCUS" { Text("Far") }
                }
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.white.opacity(0.7))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityName)
                .accessibilityValue(readout)
                .accessibilityAdjustableAction { direction in
                    let step = (range.upperBound - range.lowerBound) / 20
                    let adjusted: Double
                    switch direction {
                    case .increment: adjusted = value + step
                    case .decrement: adjusted = value - step
                    @unknown default: return
                    }
                    setManual(min(max(adjusted, range.lowerBound), range.upperBound), engine.manualControlToken())
                }
            }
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
