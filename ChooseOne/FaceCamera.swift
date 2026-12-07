import AVFoundation
import CoreImage
import Photos
import SwiftUI

/// Kamerayı açar ve her karedeki yüzlerin yerini bildirir. Yüzlerin kime ait olduğu
/// bilinmez. Seçim anında tek kare bellekte tutulur; kullanıcı fotoğraf tuşuna
/// basmadıkça hiçbir şey kaydedilmez.
final class FaceCamera: NSObject, AVCaptureMetadataOutputObjectsDelegate, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Status { case starting, running, denied, unavailable }

    let session = AVCaptureSession()
    private let output = AVCaptureMetadataOutput()
    private let video = AVCaptureVideoDataOutput()
    private var front = true                                             // yalnızca queue
    private var pending: (rect: CGRect, reply: CheckedContinuation<UIImage?, Never>)?   // yalnızca queue
    private let queue = DispatchQueue(label: "camera")
    weak var previewLayer: AVCaptureVideoPreviewLayer?
    var onFaces: (@MainActor ([(id: Int, rect: CGRect)]) -> Void)?
    var onStatus: (@MainActor (Status) -> Void)?

    func start(position: AVCaptureDevice.Position) async {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            await report(.denied)
            return
        }
        guard !Task.isCancelled else { return }
        let ok = await withCheckedContinuation { c in
            queue.async { c.resume(returning: self.configure(position)) }
        }
        await report(ok ? .running : .unavailable)
    }

    /// Önizlemeyi son karede durdurur. Fotoğraf dosyası oluşmaz; ekranda kalan kare
    /// önizleme yeniden açılınca kaybolur.
    @MainActor func freeze(_ on: Bool) { previewLayer?.connection?.isEnabled = !on }

    func stop() {
        queue.async {
            self.finish(nil)
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    @MainActor private func report(_ s: Status) { onStatus?(s) }

    private func configure(_ position: AVCaptureDevice.Position) -> Bool {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        finish(nil)
        front = position == .front
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        guard session.canAddInput(input) else { session.commitConfiguration(); return false }
        session.addInput(input)
        if session.outputs.isEmpty, session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
        }
        if !session.outputs.contains(video), session.canAddOutput(video) {
            video.alwaysDiscardsLateVideoFrames = true
            video.setSampleBufferDelegate(self, queue: queue)
            session.addOutput(video)
        }
        // Kare, yüz koordinatlarıyla aynı ham yönde gelsin.
        if let c = video.connection(with: .video) {
            if c.isVideoRotationAngleSupported(0) { c.videoRotationAngle = 0 }
            if c.isVideoMirroringSupported {
                c.automaticallyAdjustsVideoMirroring = false
                c.isVideoMirrored = false
            }
        }
        let supported = output.availableMetadataObjectTypes.contains(.face)
        if supported { output.metadataObjectTypes = [.face] }
        session.commitConfiguration()
        guard supported else { return false }
        if !session.isRunning { session.startRunning() }
        return true
    }

    // MARK: Tek kare

    @MainActor var viewSize: CGSize { previewLayer?.bounds.size ?? .zero }

    /// Ekranda görünen alanın tamamını sıradaki kareden alır.
    @MainActor func capture() async -> UIImage? {
        guard let layer = previewLayer else { return nil }
        let r = layer.metadataOutputRectConverted(fromLayerRect: layer.bounds)
        return await withCheckedContinuation { c in
            queue.async {
                self.finish(nil)
                guard self.session.isRunning else { c.resume(returning: nil); return }
                self.pending = (r, c)
            }
        }
    }

    private func finish(_ image: UIImage?) {
        pending?.reply.resume(returning: image)
        pending = nil
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let p = pending else { return }
        guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { finish(nil); return }
        finish(Self.cut(CIImage(cvPixelBuffer: pixels), p.rect, mirrored: front))
    }

    /// `rect`: ham karede 0–1 arası, sol üst köşeden. Sonuç dik ve ekranda görüldüğü gibi.
    static func cut(_ image: CIImage, _ rect: CGRect, mirrored: Bool) -> UIImage? {
        let e = image.extent
        let px = CGRect(x: e.minX + rect.minX * e.width, y: e.maxY - rect.maxY * e.height,
                        width: rect.width * e.width, height: rect.height * e.height).intersection(e).integral
        guard px.width > 8, px.height > 8 else { return nil }
        let up = image.cropped(to: px).oriented(mirrored ? .leftMirrored : .right)
        return CIContext().createCGImage(up, from: up.extent).map { UIImage(cgImage: $0) }
    }

    enum SaveResult { case saved, denied, failed }

    static func save(_ image: UIImage) async -> SaveResult {
        let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard auth == .authorized || auth == .limited else { return .denied }
        guard let data = image.jpegData(compressionQuality: 0.95) else { return .failed }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }
            return .saved
        } catch { return .failed }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let layer = previewLayer else { return }
        let faces = objects.compactMap { o -> (id: Int, rect: CGRect)? in
            guard let f = layer.transformedMetadataObject(for: o) as? AVMetadataFaceObject else { return nil }
            return (f.faceID, f.bounds)
        }
        MainActor.assumeIsolated { onFaces?(faces) }
    }
}

struct CameraPreview: UIViewRepresentable {
    let camera: FaceCamera

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.layer.backgroundColor = UIColor(Theme.face).cgColor
        v.preview.videoGravity = .resizeAspectFill
        v.preview.session = camera.session
        camera.previewLayer = v.preview
        return v
    }
    func updateUIView(_ v: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
