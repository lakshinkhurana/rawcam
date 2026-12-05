#if canImport(UIKit)
import SwiftUI
import ImageIO
import CoreImage
import UIKit

final class LatestCapture: ObservableObject {
    static let shared = LatestCapture()
    @Published private(set) var thumbnail: UIImage?
    @Published private(set) var hasCapture = false
    private let lock = NSLock()
    private var generation = 0
    private let decodeQueue = DispatchQueue(label: "com.rawcam.review", qos: .userInitiated)
    private let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LatestCapture", isDirectory: true)
    private var file: URL { directory.appendingPathComponent("LastCapture.dng") }
    private let staging = FileManager.default.temporaryDirectory.appendingPathComponent("RawCam-review-staging", isDirectory: true)

    private init() {
        decodeQueue.async {
            let cutoff = Date().addingTimeInterval(-24 * 60 * 60)
            let folders = (try? FileManager.default.contentsOfDirectory(
                at: self.staging, includingPropertiesForKeys: [.creationDateKey]
            )) ?? []
            for folder in folders {
                if let created = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate,
                   created < cutoff {
                    try? FileManager.default.removeItem(at: folder)
                }
            }
        }
        refresh()
    }

    private func valid(_ source: CGImageSource) -> Bool {
        CGImageSourceGetCount(source) > 0 && CGImageSourceGetStatus(source) == .statusComplete &&
            (CGImageSourceGetType(source) as String?) == "com.adobe.raw-image"
    }

    // The capture-processing queue serializes writes; the lock protects snapshot links.
    func store(_ data: Data) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), valid(source) else {
            throw NSError(domain: "RawCam", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid DNG"])
        }
        lock.lock()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            generation += 1
            lock.unlock()
        } catch {
            lock.unlock()
            throw error
        }
        refresh()
    }

    private func snapshot() -> (URL, Int)? {
        lock.lock()
        defer { lock.unlock() }
        let folder = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = folder.appendingPathComponent("LastCapture.dng")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.linkItem(at: file, to: url)
            return (url, generation)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
    }

    private func embedded(_ url: URL, maxSize: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), valid(source),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxSize,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    private func refresh() {
        decodeQueue.async {
            let snapshot = self.snapshot()
            let image = snapshot.flatMap { self.embedded($0.0, maxSize: 160) }
            let validFile = snapshot.flatMap { CGImageSourceCreateWithURL($0.0 as CFURL, nil) }.map(self.valid) ?? false
            if let url = snapshot?.0 { Self.removeSnapshot(url) }
            let version = snapshot?.1 ?? 0
            DispatchQueue.main.async {
                self.lock.lock()
                let current = self.generation == version
                self.lock.unlock()
                if current { self.thumbnail = image; self.hasCapture = validFile }
            }
        }
    }

    func open(_ completion: @escaping (URL?, UIImage?, Bool) -> Void) {
        decodeQueue.async {
            guard let (url, _) = self.snapshot() else {
                DispatchQueue.main.async { completion(nil, nil, false) }
                return
            }
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), self.valid(source) else {
                Self.removeSnapshot(url)
                DispatchQueue.main.async { completion(nil, nil, false) }
                return
            }
            let fallback = self.embedded(url, maxSize: 1200)
            var detailed: UIImage?
            if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
               let raw = CIRAWFilter(imageURL: url) {
                let orientation = (props[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
                raw.orientation = .up
                if (1...8).contains(orientation), let output = raw.outputImage {
                    let image = output.oriented(forExifOrientation: Int32(orientation))
                    let extent = image.extent
                    if extent.width > 0, extent.height > 0, extent.width.isFinite, extent.height.isFinite {
                        let scale = min(1, 2400 / max(extent.width, extent.height))
                        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                        if let cg = CIContext(options: [.cacheIntermediates: false]).createCGImage(scaled, from: scaled.extent) {
                            detailed = UIImage(cgImage: cg)
                        }
                    }
                }
            }
            let image = detailed ?? fallback
            DispatchQueue.main.async { completion(url, image, detailed == nil) }
        }
    }

    static func removeSnapshot(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

struct CaptureReviewView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: URL?
    @State private var image: UIImage?
    @State private var embeddedFallback = false
    @State private var loading = true
    @State private var sharing = false
    @State private var shareInFlight = false
    @State private var closing = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Color.black.ignoresSafeArea()
                if let image { ZoomableImage(image: image) }
                else if loading { ProgressView().tint(.white) }
                else { Text("Preview unavailable").foregroundStyle(.white) }
                if image != nil {
                    Text(embeddedFallback
                         ? "Low-resolution embedded preview — framing may differ from the original RAW"
                         : "RAW preview — framing may differ from the original RAW")
                        .font(.caption).foregroundStyle(.white).padding(8).background(.black.opacity(0.75))
                }
            }
            .navigationTitle("Last capture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { shareInFlight = true; sharing = true } label: { Image(systemName: "square.and.arrow.up") }
                        .disabled(snapshot == nil || shareInFlight)
                        .accessibilityLabel("Share original DNG")
                }
            }
            .onAppear {
                LatestCapture.shared.open { url, preview, fallback in
                    if closing { if let url { LatestCapture.removeSnapshot(url) }; return }
                    snapshot = url; image = preview; embeddedFallback = fallback; loading = false
                }
            }
            .onDisappear {
                closing = true
                if !shareInFlight, let snapshot { LatestCapture.removeSnapshot(snapshot) }
            }
            .sheet(isPresented: $sharing) {
                if let snapshot {
                    ShareSheet(url: snapshot) {
                        sharing = false
                        shareInFlight = false
                        if closing { LatestCapture.removeSnapshot(snapshot) }
                    }
                }
            }
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    let completed: () -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in DispatchQueue.main.async { completed() } }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 6
        scroll.delegate = context.coordinator
        let view = UIImageView(image: image)
        view.contentMode = .scaleAspectFit
        view.frame = scroll.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.addSubview(view)
        context.coordinator.imageView = view
        return scroll
    }
    func updateUIView(_ scroll: UIScrollView, context: Context) { context.coordinator.imageView?.image = image }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    }
}
#endif
