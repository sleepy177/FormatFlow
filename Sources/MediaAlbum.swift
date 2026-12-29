import Photos
import UniformTypeIdentifiers
import Foundation
enum MediaAlbum {
    static func save(_ url: URL) async throws {
        let type = UTType(filenameExtension: url.pathExtension)
        let image = type?.conforms(to: .image) == true
        let video = type?.conforms(to: .movie) == true
        guard image || video else { throw Engine.Failure.unsupported }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Engine.Failure.unsupported }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: image ? .photo : .video, fileURL: url, options: nil)
        }
    }
}
