import SwiftUI
import VisionKit
import Vision
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

struct DocumentScanner: UIViewControllerRepresentable {
    var completion: (Result<[UIImage], Error>) -> Void
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentScanner
        init(_ parent: DocumentScanner) { self.parent = parent }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            parent.completion(.success((0..<scan.pageCount).map { scan.imageOfPage(at: $0) }))
        }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.completion(.failure(error))
        }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.completion(.success([]))
        }
    }
}
enum ScanEngine {
    enum Mode: String, CaseIterable { case color, grayscale, photocopy }
    static func filtered(_ image: UIImage, mode: Mode) -> UIImage {
        guard mode != .color, let input = CIImage(image: image) else { return image }
        let filter = CIFilter.colorControls()
        filter.inputImage = input
        filter.saturation = 0
        filter.contrast = mode == .photocopy ? 2.2 : 1.1
        filter.brightness = mode == .photocopy ? 0.12 : 0
        guard let output = filter.outputImage, let cg = CIContext().createCGImage(output, from: input.extent) else { return image }
        return UIImage(cgImage: cg, scale: image.scale, orientation: image.imageOrientation)
    }
    static func pdf(_ pages: [UIImage], mode: Mode) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("pdf")
        let bounds = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: url) { context in
            for page in pages {
                context.beginPage()
                let image = filtered(page, mode: mode)
                let area = bounds.insetBy(dx: 18, dy: 18)
                let scale = min(area.width / image.size.width, area.height / image.size.height)
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height))
            }
        }
        return url
    }
    private static func orientation(_ value: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch value {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
    static func recognize(_ image: UIImage) throws -> String {
        guard let cg = image.cgImage else { throw Engine.Failure.unsupported }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        try VNImageRequestHandler(cgImage: cg, orientation: orientation(image.imageOrientation)).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
