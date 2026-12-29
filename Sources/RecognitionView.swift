import SwiftUI
import UIKit
import VisionKit
import PhotosUI
import Photos
import UniformTypeIdentifiers

enum FileCategory: String, CaseIterable {
    case image = "图片", video = "视频", audio = "音频", document = "文档", spreadsheet = "表格", presentation = "演示文稿", ebook = "电子书"
    var icon: String {
        switch self {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .document: return "doc.text"
        case .spreadsheet: return "tablecells"
        case .presentation: return "rectangle.on.rectangle"
        case .ebook: return "book"
        }
    }
    var types: [UTType] {
        switch self {
        case .image: return [.image]
        case .video: return [.movie]
        case .audio: return [.audio]
        case .document: return [.pdf, .plainText] + ["docx","odt","md"].compactMap { UTType(filenameExtension: $0) }
        case .spreadsheet: return ["csv","tsv","xlsx","ods"].compactMap { UTType(filenameExtension: $0) }
        case .presentation: return ["pptx","odp"].compactMap { UTType(filenameExtension: $0) }
        case .ebook: return ["epub"].compactMap { UTType(filenameExtension: $0) }
        }
    }
}
struct RecognitionView: View {
    var onResult: (URL) -> Void
    @State private var scanning = false
    @State private var pages: [UIImage] = []
    @State private var mode: ScanEngine.Mode = .photocopy
    @State private var photo: PhotosPickerItem?
    @State private var recognized = ""
    @State private var link = ""
    @State private var status = ""
    @State private var downloading = false
    @State private var downloaded: URL?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: LayoutMetrics.sectionGap) {
                    Button {
                        if VNDocumentCameraViewController.isSupported { scanning = true }
                        else { status = "当前设备不支持文稿扫描" }
                    } label: { Label("扫描文稿", systemImage: "doc.viewfinder").frame(maxWidth: .infinity).padding() }.buttonStyle(.glassProminent)
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label("导入照片", systemImage: "photo").frame(maxWidth: .infinity).padding()
                    }.buttonStyle(.glass)
                    if !pages.isEmpty {
                        Picker("扫描效果", selection: $mode) {
                            Text("彩色").tag(ScanEngine.Mode.color)
                            Text("灰度").tag(ScanEngine.Mode.grayscale)
                            Text("复印件").tag(ScanEngine.Mode.photocopy)
                        }.pickerStyle(.segmented)
                        Image(uiImage: ScanEngine.filtered(pages[0], mode: mode)).resizable().scaledToFit().frame(maxHeight: 240)
                        Text("\(pages.count) 页")
                        Button {
                            do { onResult(try ScanEngine.pdf(pages, mode: mode)); status = "已保存到文件" }
                            catch { status = error.localizedDescription }
                        } label: { Text("生成 PDF").frame(maxWidth: .infinity, minHeight: LayoutMetrics.controlHeight) }.buttonStyle(.glass)
                        Button {
                            do { recognized = try pages.map { try ScanEngine.recognize($0) }.joined(separator: "\n\n") }
                            catch { status = error.localizedDescription }
                        } label: { Text("识别文字").frame(maxWidth: .infinity, minHeight: LayoutMetrics.controlHeight) }.buttonStyle(.glass)
                    }
                    if !recognized.isEmpty {
                        Text(recognized).textSelection(.enabled)
                        ShareLink(item: recognized)
                    }
                    Divider()
                    Text("链接识别").font(.headline)
                    TextField("粘贴分享链接", text: $link, axis: .vertical).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    PasteButton(payloadType: String.self) { values in if let value = values.first { link = value } }
                    Text(platform).foregroundStyle(.secondary)
                    if let downloaded {
                        ShareLink(item: downloaded)
                        Button("保存到相册") {
                            Task {
                                do { try await MediaAlbum.save(downloaded); status = "已保存到相册" }
                                catch { status = error.localizedDescription }
                            }
                        }.buttonStyle(.glass)
                    }
                    Button("保存可下载媒体") { download() }.buttonStyle(.glass).disabled(downloading || link.isEmpty)
                    if downloading { ProgressView() }
                    Text(status).foregroundStyle(.secondary)
                }.padding(LayoutMetrics.pageInset).frame(maxWidth: LayoutMetrics.contentWidth).frame(maxWidth: .infinity)
            }
            .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("识别")
        }.sheet(isPresented: $scanning) {
            DocumentScanner { result in
                scanning = false
                switch result {
                case .success(let images): if !images.isEmpty { pages = images; recognized = "" }
                case .failure(let error): status = error.localizedDescription
                }
            }
        }.onChange(of: photo) { _, item in
            Task {
                if let data = try? await item?.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    pages = [image]; recognized = ""
                }
            }
        }
    }
    var platform: String {
        let s = link.lowercased()
        if s.contains("douyin.com") { return "抖音" }
        if s.contains("xiaohongshu.com") || s.contains("xhslink.com") { return "小红书" }
        if s.contains("bilibili.com") || s.contains("b23.tv") { return "哔哩哔哩" }
        return "支持直接媒体链接"
    }
    func download() {
        downloading = true
        Task {
            defer { downloading = false }
            do {
                let detector = try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
                guard let url = detector.firstMatch(in: link, range: NSRange(link.startIndex..., in: link))?.url, url.scheme == "https" else { throw Engine.Failure.unsupported }
                let (temp, response) = try await URLSession.shared.download(from: url)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), http.url?.scheme == "https",
                      let mime = http.mimeType, ["image/","video/","audio/"].contains(where: { mime.hasPrefix($0) }),
                      let ext = UTType(mimeType: mime)?.preferredFilenameExtension else {
                    status = "此分享页未提供直接媒体下载，平台专用解析尚未接入。"; return
                }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let dest = folder.appendingPathComponent("媒体").appendingPathExtension(ext)
                try FileManager.default.moveItem(at: temp, to: dest)
                downloaded = dest; onResult(dest); status = "已保存到文件"
            } catch { status = error.localizedDescription }
        }
    }
}
