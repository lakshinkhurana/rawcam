#if canImport(UIKit)
import SwiftUI
import QuartzCore
import RawCamCore

public struct LensSelectorView: View {
    @Bindable public var state: CameraState
    public let engine: CameraEngine

    public init(state: CameraState, engine: CameraEngine) {
        self.state = state
        self.engine = engine
    }

    public var body: some View {
        HStack(spacing: 8) {
            ForEach(state.availableLenses) { option in
                let isSelected = state.selectedLens == option
                let isPending = state.pendingLens == option

                Button {
                    let tapTime = CACurrentMediaTime()
                    engine.switchLens(to: option, tapTimestamp: tapTime)
                } label: {
                    Text(option.displayName)
                        .font(.system(size: 13, weight: isSelected || isPending ? .bold : .medium))
                        .foregroundColor(
                            isSelected ? .black : (isPending ? .yellow : .white.opacity(0.85))
                        )
                        .frame(width: 36, height: 36)
                        .background(
                            Circle()
                                .fill(
                                    isSelected
                                        ? Color.yellow
                                        : (isPending ? Color.yellow.opacity(0.35) : Color.white.opacity(0.12))
                                )
                        )
                        .overlay(
                            Circle()
                                .stroke(isPending ? Color.yellow : Color.clear, lineWidth: 1.5)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.5))
        .clipShape(Capsule())
    }
}
#endif
