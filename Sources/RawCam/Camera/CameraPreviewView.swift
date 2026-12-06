#if canImport(UIKit)
import SwiftUI
import AVFoundation

final class PreviewUIView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.frame = bounds
        CATransaction.commit()
        enforcePortraitRotation()
    }

    func enforcePortraitRotation() {
        if let connection = previewLayer.connection,
           connection.isVideoRotationAngleSupported(90),
           connection.videoRotationAngle != 90 {
            connection.videoRotationAngle = 90
        }
    }
}

@MainActor final class PreviewReference {
    weak var view: PreviewUIView?
}

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    let reference: PreviewReference

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        reference.view = view
        view.isUserInteractionEnabled = false
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.enforcePortraitRotation()
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        uiView.enforcePortraitRotation()
    }
}
#endif
