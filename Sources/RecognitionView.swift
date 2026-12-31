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
    func accepts(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return types.contains { type.conforms(to: $0) }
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
    @State private var downloaded: URL?
    @State private var downloadTask: Task<Void, Never>?
    @State private var progress = 0.0
    @State private var preview: UIImage?
    @State private var recognizing = false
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
                        if let preview { Image(uiImage: preview).resizable().scaledToFit().frame(maxHeight: 240) }
                        Text("\(pages.count) 页")
                        Button {
                            do { onResult(try Library.store(try ScanEngine.pdf(pages, mode: mode), name: "扫描文稿")); status = "已保存到文件" }
                            catch { status = error.localizedDescription }
                        } label: { Text("生成 PDF").frame(maxWidth: .infinity, minHeight: LayoutMetrics.controlHeight) }.buttonStyle(.glass)
                        Button {
                            let images = pages
                            recognizing = true
                            Task {
                                defer { recognizing = false }
                                do {
                                    recognized = try await Task.detached { try images.map { try ScanEngine.recognize($0) }.joined(separator: "\n\n") }.value
                                    status = recognized.isEmpty ? "没有识别到文字" : ""
                                } catch { status = error.localizedDescription }
                            }
                        } label: { Text(recognizing ? "正在识别…" : "识别文字").frame(maxWidth: .infinity, minHeight: LayoutMetrics.controlHeight) }.buttonStyle(.glass).disabled(recognizing)
                    }
                    if !recognized.isEmpty {
                        Text(recognized).textSelection(.enabled)
                        ShareLink(item: recognized)
                    }
                    linkSection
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
        }.onChange(of: pages) { _, _ in updatePreview() }
        .onChange(of: mode) { _, _ in updatePreview() }
        .onChange(of: photo) { _, item in
            guard item != nil else { return }
            Task {
                if let data = try? await item?.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    pages = [image]; recognized = ""
                } else { status = "无法读取这张照片" }
                photo = nil
            }
        }
    }
    @ViewBuilder private var linkSection: some View {
        Divider()
        Text("链接识别").font(.headline)
        TextField("粘贴分享链接", text: $link, axis: .vertical)
            .textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never)
        PasteButton(payloadType: String.self) { values in
            if let value = values.first { link = value; if downloadTask == nil { download() } }
        }
        Text(LinkResolver.platform(of: link)).foregroundStyle(.secondary)
        Button { download() } label: {
            Text("下载视频").frame(maxWidth: .infinity, minHeight: LayoutMetrics.controlHeight)
        }.buttonStyle(.glassProminent).disabled(downloadTask != nil || link.isEmpty)
        if downloadTask != nil {
            ProgressView(value: min(max(progress, 0), 1)) { Text("正在解析和下载") }
            Button("取消", role: .cancel) { downloadTask?.cancel() }.buttonStyle(.glass)
        }
        if let downloaded {
            ShareLink(item: downloaded)
            if let type = UTType(filenameExtension: downloaded.pathExtension), type.conforms(to: .movie) || type.conforms(to: .image) {
                Button("保存到相册") {
                    Task {
                        do { try await MediaAlbum.save(downloaded); status = "已保存到相册" }
                        catch { status = error.localizedDescription }
                    }
                }.buttonStyle(.glass)
            }
        }
    }
    func updatePreview() {
        preview = pages.first.map { ScanEngine.filtered($0, mode: mode) }
    }
    func download() {
        let text = link
        status = ""; downloaded = nil; progress = 0
        downloadTask = Task {
            defer { downloadTask = nil }
            do {
                let media = try await LinkResolver.resolve(text)
                let file = try await LinkResolver.download(media) { value in
                    Task { @MainActor in progress = value }
                }
                downloaded = file; onResult(file); status = "已保存到文件"
            } catch {
                status = Task.isCancelled ? "已取消" : error.localizedDescription
            }
        }
    }
}
