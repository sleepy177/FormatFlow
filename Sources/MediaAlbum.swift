import Photos
import UniformTypeIdentifiers
import Foundation
enum MediaAlbum {
    struct Denied: LocalizedError {
        var errorDescription: String? { "没有相册权限，请在系统设置中允许添加照片。" }
    }
    static func save(_ url: URL) async throws {
        let type = UTType(filenameExtension: url.pathExtension)
        let image = type?.conforms(to: .image) == true
        let video = type?.conforms(to: .movie) == true
        guard image || video else { throw Engine.Failure.unsupported }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Denied() }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: image ? .photo : .video, fileURL: url, options: nil)
        }
    }
}
