import AVFoundation
import SwiftUI

/// Front camera preview only (the prototype doesn't save video yet).
final class CameraModel: ObservableObject {
    enum State { case off, running, denied, unavailable }
    @Published private(set) var state: State = .off

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "breezy.camera")
    private var configured = false

    @MainActor
    func start() async {
        guard state != .running else { return }
        guard await AVCaptureDevice.requestAccess(for: .video) else { state = .denied; return }
        let ok: Bool = await withCheckedContinuation { c in
            queue.async { [self] in
                if !configured {
                    session.beginConfiguration()
                    session.sessionPreset = .high
                    guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
                          let input = try? AVCaptureDeviceInput(device: dev),
                          session.canAddInput(input) else {
                        session.commitConfiguration()
                        c.resume(returning: false)
                        return
                    }
                    session.addInput(input)
                    session.commitConfiguration()
                    configured = true
                }
                session.startRunning()
                c.resume(returning: true)
            }
        }
        state = ok ? .running : .unavailable
    }

    @MainActor
    func stop() {
        guard state == .running else { return }
        queue.async { [session] in session.stopRunning() }
        state = .off
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspectFill
        v.backgroundColor = .black
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

/// Where the camera cutout is. Island/notch sizes are approximate; the Tune sheet lets us fit them on a real phone.
struct Cutout {
    enum Kind: String, CaseIterable, Identifiable {
        case auto, island, notch, none
        var id: String { rawValue }
        var label: String {
            switch self {
            case .auto: "Auto"
            case .island: "Island"
            case .notch: "Notch"
            case .none: "None"
            }
        }
    }

    let kind: Kind          // never .auto once resolved
    let rect: CGRect        // in screen points

    static func resolve(override: Kind, screen: CGSize, safeTop: CGFloat,
                        islandW: Double, islandH: Double, islandY: Double) -> Cutout {
        var kind = override
        if kind == .auto {
            kind = safeTop >= 51 ? .island : (safeTop >= 40 ? .notch : .none)
        }
        switch kind {
        case .island:
            return Cutout(kind: .island,
                          rect: CGRect(x: (screen.width - islandW) / 2, y: islandY, width: islandW, height: islandH))
        case .notch:
            let w: CGFloat = safeTop <= 44 ? 209 : 162
            let h: CGFloat = safeTop <= 44 ? 30 : 33
            return Cutout(kind: .notch, rect: CGRect(x: (screen.width - w) / 2, y: 0, width: w, height: h))
        default:
            return Cutout(kind: .none, rect: CGRect(x: screen.width / 2 - 6, y: 8, width: 12, height: 12))
        }
    }
}
