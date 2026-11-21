#if canImport(UIKit)
import SwiftUI

@main
struct RawCamApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var cameraState = CameraState()
    private let cameraEngine = CameraEngine()

    var body: some Scene {
        WindowGroup {
            ContentView(state: cameraState, engine: cameraEngine)
                .onAppear {
                    cameraEngine.checkPermissionsAndConfigure(state: cameraState)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        cameraEngine.start()
                    case .background, .inactive:
                        cameraEngine.stop()
                    @unknown default:
                        break
                    }
                }
        }
    }
}
#endif
