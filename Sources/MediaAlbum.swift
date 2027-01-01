import Photos
import UniformTypeIdentifiers
import Foundation
import ImageIO
import AVFoundation

enum MediaAlbum {
    struct Denied: LocalizedError {
        var errorDescription: String? { "没有相册权限，请在系统设置中允许添加照片。" }
    }
    struct Incompatible: LocalizedError {
        var errorDescription: String? { "此文件无法直接存入相册，请转换为 JPEG、PNG 或 MP4 后重试。" }
    }
    static func isMedia(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .movie)
    }
    static func save(_ url: URL) async throws {
        guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileNoSuchFile) }
        let image = CGImageSourceCreateWithURL(url as CFURL, nil).map { CGImageSourceGetCount($0) > 0 } ?? false
        if !image {
            let asset = AVURLAsset(url: url)
            guard (try? await asset.loadTracks(withMediaType: .video))?.isEmpty == false else { throw Incompatible() }
        }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Denied() }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: image ? .photo : .video, fileURL: url, options: nil)
            }
        } catch {
            throw NSError(domain: "FormatFlow.MediaAlbum", code: 1, userInfo: [NSLocalizedDescriptionKey: "相册未能保存此文件：\(error.localizedDescription)。可尝试转换为 JPEG、PNG 或 MP4。", NSUnderlyingErrorKey: error])
        }
    }
}
